pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()
stage_globiom_gdx()
stage_landcover()
source_link()

scen_nr <- as.integer(Sys.getenv("SCEN_NR"))
mapping <- get_mapping()
config <- list(PROJECT, DATE_LABEL, mapping, cluster_id(), COMPUTE_BII, COMPUTE_cSAR, BTC2)
dir.create(file.path(CD, WD_BIODIVERSITY, "Input"), recursive = TRUE, showWarnings = FALSE)
saveRDS(config, file.path(CD, WD_BIODIVERSITY, "Input", "config.RData"))

shared_name <- sprintf(
  "output_%s_%s_%s.%06d.RData",
  PROJECT, DATE_LABEL, cluster_id(), scen_nr
)
src <- file.path(run_root(), "downscale", "gdx", shared_name)
dest_dir <- file.path(CD, WD_BIODIVERSITY, "transfer")
dir.create(dest_dir, recursive = TRUE, showWarnings = FALSE)
copy_file(src, file.path(dest_dir, shared_name))
g4m_out_src <- file.path(run_root(), "g4m-out")
for (f in list.files(g4m_out_src, pattern = "^area_harvest_map_.*\\.csv$", full.names = TRUE)) {
  link_file(f, file.path(dest_dir, basename(f)))
}

bio_r <- file.path(CD, WD_BIODIVERSITY, "get_biodiversity.R")
bio_txt <- readLines(bio_r, warn = FALSE)
bio_txt <- gsub(
  'across(c(contains("restored"),"forest_new_ha"))',
  'across(c(contains("restored"),dplyr::any_of("forest_new_ha")))',
  bio_txt,
  fixed = TRUE
)
bio_txt <- gsub(
  'across(c(contains("restored"),"OthNatLnd"))',
  'across(c(contains("restored"),dplyr::any_of("OthNatLnd")))',
  bio_txt,
  fixed = TRUE
)
bio_txt <- gsub(
  'mutate(forest_managed=used*(coalesce(forest_new_ha,0)+coalesce(forest_old_ha,0)),',
  'mutate(forest_old_ha = if ("forest_old_ha" %in% names(dplyr::pick(dplyr::everything()))) forest_old_ha else 0, forest_new_ha = if ("forest_new_ha" %in% names(dplyr::pick(dplyr::everything()))) forest_new_ha else 0) %>%\n    mutate(forest_managed=used*(coalesce(forest_new_ha,0)+coalesce(forest_old_ha,0)),',
  bio_txt,
  fixed = TRUE
)
bio_txt <- gsub(
  'mutate(forest_managed=used*(forest_old_ha),forest_unmanaged=(1-used)*(forest_old_ha)) %>%',
  'mutate(forest_old_ha = if ("forest_old_ha" %in% names(dplyr::pick(dplyr::everything()))) forest_old_ha else 0) %>%\n    mutate(forest_managed=used*(forest_old_ha),forest_unmanaged=(1-used)*(forest_old_ha)) %>%',
  bio_txt,
  fixed = TRUE
)
bio_txt <- gsub(
  'mutate(forest_managed=used*(forest_new_ha+forest_old_ha),forest_unmanaged=(1-used)*(forest_new_ha+forest_old_ha)) %>%',
  'mutate(forest_old_ha = if ("forest_old_ha" %in% names(dplyr::pick(dplyr::everything()))) forest_old_ha else 0, forest_new_ha = if ("forest_new_ha" %in% names(dplyr::pick(dplyr::everything()))) forest_new_ha else 0) %>%\n    mutate(forest_managed=used*(forest_new_ha+forest_old_ha),forest_unmanaged=(1-used)*(forest_new_ha+forest_old_ha)) %>%',
  bio_txt,
  fixed = TRUE
)
bio_lnk <- Sys.readlink(bio_r)
if (!is.na(bio_lnk) && nzchar(bio_lnk)) unlink(bio_r)
writeLines(bio_txt, bio_r)

setwd(file.path(CD, WD_BIODIVERSITY))
rc <- system2("Rscript", c("get_biodiversity.R", as.character(scen_nr)))
if (rc != 0) stop(paste("biodiversity script failed with return code", rc))

out_dir <- file.path(CD, WD_BIODIVERSITY, "Output")
if (dir.exists(out_dir)) {
  for (rel in list.files(out_dir, recursive = TRUE, full.names = FALSE)) {
    src <- file.path(out_dir, rel)
    if (file_test("-f", src)) {
      copy_file(src, file.path(run_root(), "biodiversity", scen_nr, rel))
    }
  }
}
