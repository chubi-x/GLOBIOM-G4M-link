pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()

name <- paste0("output_globiom4g4mm_", PROJECT, "_", DATE_LABEL, ".gdx")
src <- file.path(run_root(), "postproc", name)
dest_dir <- file.path(CD, WD_G4M, "Data", "GLOBIOM", paste0(PROJECT, "_", DATE_LABEL))
dir.create(dest_dir, recursive = TRUE, showWarnings = FALSE)
copy_file(src, file.path(dest_dir, name))

source_link()
gdx_to_csv_for_g4m()

for (src in list.files(dest_dir, pattern = "\\.csv$", full.names = TRUE)) {
  copy_file(src, file.path(run_root(), "g4m-input", basename(src)))
}
