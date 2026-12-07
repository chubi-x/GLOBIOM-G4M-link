pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()
stage_globiom_gdx(copy = TRUE)
source_link()

feedback <- file.path(run_root(), "g4m-feedback", G4M_FEEDBACK_FILE)
dest_dir <- file.path(CD, WD_GLOBIOM, "Model", "output", "g4m", paste0(PROJECT, "_", DATE_LABEL))
dir.create(dest_dir, recursive = TRUE, showWarnings = FALSE)
copy_file(feedback, file.path(dest_dir, G4M_FEEDBACK_FILE))

merge_gdx(PROJECT, file.path(CD, WD_GLOBIOM, "Model", "gdx"), cluster_id(), 1000000)

# Patch merge GMS in the local work copy: BTC2Message loop must index Obj_Compare by BTCSCEN.
merge_gms <- file.path(CD, WD_GLOBIOM, "Model", GLOBIOM_POSTPROC_FILE)
txt <- readLines(merge_gms, warn = FALSE)
txt <- gsub(
  "$(BTC2MessageVariables(SSP_VAR,SSP_UNIT) AND Obj_Compare(SCEN1,SCEN2,SCEN3,ScenYear))",
  "$(BTC2MessageVariables(SSP_VAR,SSP_UNIT) AND Obj_Compare(SCEN1,SCEN2,BTCSCEN,ScenYear))",
  txt, fixed = TRUE
)
if (!any(grepl("Obj_Compare(SCEN1,SCEN2,BTCSCEN,ScenYear)", txt, fixed = TRUE))) {
  stop("Failed to patch Obj_Compare BTCSCEN in ", merge_gms)
}
# Drop symlink first so we write a local copy, never the jobstore target.
if (nzchar(Sys.readlink(merge_gms))) unlink(merge_gms)
writeLines(txt, merge_gms)
message("Patched Obj_Compare BTCSCEN in ", merge_gms)

run_final_postproc(cluster_id(), FALSE)

out_dir <- file.path(CD, "output", paste0(PROJECT, "_", DATE_LABEL))
if (dir.exists(out_dir)) {
  for (src in list.files(out_dir, full.names = TRUE)) {
    copy_file(src, file.path(run_root(), "final", basename(src)))
  }
}
