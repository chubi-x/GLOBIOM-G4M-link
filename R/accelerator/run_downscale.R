pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()

scen_nr <- Sys.getenv("SCEN_NR")
if (!nzchar(scen_nr)) stop("SCEN_NR is not set")
scen_nr <- as.integer(scen_nr)

stage_globiom_gdx()
stage_landcover()
source_link()

mapping <- get_mapping()
expected_rows <- length(SCENARIOS) * N_REGIONS
if (nrow(mapping) != expected_rows) {
  stop(paste("Downscaling map has", nrow(mapping), "rows; expected", expected_rows))
}
if (!(scen_nr %in% mapping$ScenNr)) {
  stop(paste("SCEN_NR", scen_nr, "is not in the downscaling map"))
}
region_count <- length(unique(mapping$RegionName))
if (region_count != N_REGIONS) {
  stop(paste("N_REGIONS is", N_REGIONS, "but the land-cover map has", region_count, "regions"))
}
if (DOWNSCALING_TYPE != "downscalr") {
  stop("This graph runs downscalr. Set DOWNSCALING_TYPE in custom.R to downscalr.")
}

pars <- list(
  ISIMIP,
  TRUE,
  PROJECT,
  DATE_LABEL,
  mapping,
  REGION_RESOLUTION,
  THERE_ARE_BTC_Scenarios,
  if (exists("SCENARIOS_BTC")) SCENARIOS_BTC else NULL,
  AFFORESTATION_PRIORITY,
  if (exists("SCENARIOS_natreg_affor")) SCENARIOS_natreg_affor else NULL
)
setwd(file.path(CD, WD_DOWNSCALING))
saveRDS(pars, "downscaling_pars.RData")
if (!dir.exists("gdx")) dir.create("gdx")

rc <- system2("Rscript", c(DOWNSCALR_SCRIPT, as.character(scen_nr)))
if (rc != 0) stop(paste("downscaling failed with return code", rc))

written <- file.path("gdx", paste0("output_", PROJECT, "_", DATE_LABEL, ".RData"))
shared_name <- sprintf(
  "output_%s_%s_%s.%06d.RData",
  PROJECT, DATE_LABEL, cluster_id(), scen_nr
)
copy_file(written, file.path(run_root(), "downscale", scen_nr, "output.RData"))
copy_file(written, file.path(run_root(), "downscale", "gdx", shared_name))
