pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()
stage_globiom_gdx(copy = TRUE)
source_link()

run_initial_postproc(cluster_id(), mergeGDX = TRUE)

landcover <- file.path(
  CD, WD_DOWNSCALING, "input",
  paste0("output_landcover_", PROJECT, "_", DATE_LABEL, ".gdx")
)
g4m_gdx <- file.path(
  CD, PATH_FOR_G4M,
  paste0("output_globiom4g4mm_", PROJECT, "_", DATE_LABEL, ".gdx")
)
copy_file(landcover, file.path(run_root(), "postproc", basename(landcover)))
copy_file(g4m_gdx, file.path(run_root(), "postproc", basename(g4m_gdx)))

# Keep the g4m CSVs and IAMC templates 8_merge_output writes; /tmp/work dies with the pod.
for (sub in c("g4m", "iamc")) {
  for (src in list.files(file.path(CD, WD_GLOBIOM, "Model", "output", sub), full.names = TRUE)) {
    if (!dir.exists(src)) copy_file(src, file.path(run_root(), "postproc", sub, basename(src)))
  }
}
