pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()
stage_globiom_gdx()
stage_landcover()

gdx_dir <- file.path(CD, WD_DOWNSCALING, "gdx")
dir.create(gdx_dir, recursive = TRUE, showWarnings = FALSE)
shared <- file.path(run_root(), "downscale", "gdx")
names <- list.files(shared, pattern = "\\.RData$", full.names = TRUE)
if (length(names) == 0) stop(paste("No downscaling outputs in", shared))
for (src in names) copy_file(src, file.path(gdx_dir, basename(src)))

out_dir <- file.path(CD, WD_G4M, "Data", "GLOBIOM", paste0(PROJECT, "_", DATE_LABEL))
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

source_link()
cluster_nr_downscaling <<- cluster_id()
merge_and_transfer(cluster_id())

for (src in list.files(out_dir, full.names = TRUE)) {
  copy_file(src, file.path(run_root(), "g4m-input", basename(src)))
}
