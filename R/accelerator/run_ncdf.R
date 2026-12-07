pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()
stage_globiom_gdx()
stage_landcover()
source_link()

nsim <- as.integer(Sys.getenv("NSIM"))
mapping <- get_mapping()
config <- list(PROJECT, DATE_LABEL, mapping, cluster_id(), COMPUTE_BII, COMPUTE_cSAR, BTC2)
dir.create(file.path(CD, WD_BIODIVERSITY, "Input"), recursive = TRUE, showWarnings = FALSE)
saveRDS(config, file.path(CD, WD_BIODIVERSITY, "Input", "config.RData"))

transfer_dir <- file.path(CD, WD_BIODIVERSITY, "transfer")
dir.create(transfer_dir, recursive = TRUE, showWarnings = FALSE)
rdata_pattern <- paste0("^output_", PROJECT, "_", DATE_LABEL, "_", cluster_id(), "\\..*\\.RData$")
for (f in list.files(file.path(run_root(), "downscale", "gdx"), pattern = rdata_pattern, full.names = TRUE)) {
  link_file(f, file.path(transfer_dir, basename(f)))
}
for (f in list.files(file.path(run_root(), "g4m-out"), pattern = "^area_harvest_map_.*\\.csv$", full.names = TRUE)) {
  link_file(f, file.path(transfer_dir, basename(f)))
}

# ncdf4 may be missing from the image; install to a writable lib and expose it to the child Rscript.
r_lib <- "/tmp/r-lib"
if (!requireNamespace("ncdf4", quietly = TRUE)) {
  dir.create(r_lib, recursive = TRUE, showWarnings = FALSE)
  install.packages("ncdf4", lib = r_lib, repos = "https://cloud.r-project.org")
  if (!requireNamespace("ncdf4", lib.loc = r_lib, quietly = TRUE)) stop("ncdf4 install failed")
}
child_libs <- paste(unique(c(r_lib, .libPaths())), collapse = ":")

setwd(file.path(CD, WD_BIODIVERSITY))
rc <- system2("Rscript", c("BTC2_ncdf/master_BTC2_merge_script.R", as.character(nsim)),
              env = paste0("R_LIBS_USER=", child_libs))
if (rc != 0) stop(paste("netcdf script failed with return code", rc))

out_dir <- file.path(CD, WD_BIODIVERSITY, "Output")
if (dir.exists(out_dir)) {
  for (rel in list.files(out_dir, recursive = TRUE, full.names = FALSE)) {
    src <- file.path(out_dir, rel)
    if (file_test("-f", src)) {
      copy_file(src, file.path(run_root(), "ncdf", nsim, rel))
    }
  }
}
