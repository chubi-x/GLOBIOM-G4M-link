pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()
stage_globiom_gdx()
stage_landcover()
source_link()

mode <- Sys.getenv("G4M_MODE")
if (!mode %in% c("baseline", "scenarios")) stop("G4M_MODE must be baseline or scenarios")

scenarios <- dispatch_scenarios()
gdx <- file.path(
  CD, WD_GLOBIOM, "Model", "gdx",
  sprintf("output_%s.%06d.gdx", cluster_id(), scenarios[1])
)
scen_map <- rgdx.set(gdx, "SCEN_MAP") %>% na.omit()
dims <- colnames(scen_map)
colnames(scen_map)[c(
  which(str_detect(dims, regex("ScenLoop", ignore_case = TRUE))),
  which(str_detect(dims, regex("SCEN1", ignore_case = TRUE))),
  which(str_detect(dims, regex("SCEN2", ignore_case = TRUE))),
  which(str_detect(dims, regex("SCEN3", ignore_case = TRUE)))
)] <- c("ScenLoop", "SCEN1", "SCEN2", "SCEN3")
scen_map <- scen_map %>%
  dplyr::filter(as.integer(as.character(ScenLoop)) %in% scenarios) %>%
  dplyr::mutate(
    SCEN1 = toupper(SCEN1),
    SCEN2 = gsub('"', "", toupper(SCEN2)),
    SCEN3 = toupper(SCEN3)
  )
base <- scen_map %>%
  dplyr::filter(SCEN1 == toupper(BASE_SCEN1), SCEN2 == toupper(BASE_SCEN2), SCEN3 == toupper(BASE_SCEN3))
if (nrow(base) == 0) {
  stop("No scenario matches BASE_SCEN1, BASE_SCEN2, and BASE_SCEN3")
}
baseline_nsim <- unique(as.integer(as.character(base$ScenLoop)))
if (length(baseline_nsim) != 1) stop("Baseline names match more than one scenario")

lab <- paste0(PROJECT, "_", DATE_LABEL)
sb_str <- paste0(toupper(BASE_SCEN1), "_", toupper(BASE_SCEN3), "_", toupper(BASE_SCEN2))

write_wine <- function(slot, nsim, s_str, co2p) {
  dest <- file.path(run_root(), "g4m-cmd", slot, "wine.sh")
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
  out_dest <- if (mode == "baseline") "$RUN_ROOT/g4m-baseline" else "$RUN_ROOT/g4m-out"
  lines <- c(
    "#!/bin/sh",
    "set -eu",
    paste0('PIPELINE_ROOT="', pipeline_root, '"'),
    'RUN_ROOT="/mnt/wdrv/link-runs/$ROOT_JOB_ID"',
    "rm -rf /tmp/g4m-work && mkdir -p /tmp/g4m-work",
    'cp -as "$PIPELINE_ROOT/G4M/." /tmp/g4m-work',
    "rm -rf /tmp/g4m-work/out && mkdir -p /tmp/g4m-work/out",
    'for f in "$PIPELINE_ROOT/G4M/Data/Default/"*; do',
    '  [ -f "$f" ] && ln -sf "$f" "/tmp/g4m-work/$(basename "$f")"',
    "done",
    "for kind in LandRent SupplyWood Wood_price; do",
    paste0('  reg_f="$PIPELINE_ROOT/G4M/Data/Default/GLOBIOM2G4M_output_${kind}_beis_08022022_2000_2020_REGION', N_REGIONS, '.csv"'),
    '  [ -f "$reg_f" ] && ln -sf "$reg_f" "/tmp/g4m-work/GLOBIOM2G4M_output_${kind}_beis_08022022_2000_2020.csv"',
    "done",
    'if [ -d "$RUN_ROOT/g4m-input" ]; then',
    '  for f in "$RUN_ROOT/g4m-input/"*; do',
    '    [ -f "$f" ] && ln -sf "$f" "/tmp/g4m-work/$(basename "$f")"',
    "  done",
    "fi"
  )
  if (mode == "scenarios") {
    lines <- c(
      lines,
      'if [ -d "$RUN_ROOT/g4m-baseline" ]; then',
      '  for f in "$RUN_ROOT/g4m-baseline/"*; do',
      '    [ -f "$f" ] && ln -sf "$f" "/tmp/g4m-work/$(basename "$f")"',
      "  done",
      "fi"
    )
  }
  lines <- c(
    lines,
    "cd /tmp/g4m-work",
    paste0('wine "./', G4M_EXE, '" "', lab, '" "', sb_str, '" "', s_str, '" "', co2p, '"'),
    "ls -la /tmp/g4m-work/out",
    paste0('mkdir -p "', out_dest, '"'),
    paste0('find /tmp/g4m-work/out -maxdepth 1 -type f -exec cp -f {} "', out_dest, '/" \\;')
  )
  writeLines(lines, dest)
  Sys.chmod(dest, "755")
}

if (mode == "baseline") {
  s_str <- paste0(base$SCEN1[1], "_", base$SCEN3[1], "_", base$SCEN2[1])
  write_wine("baseline", baseline_nsim, s_str, 0)
} else {
  for (nsim in scenarios) {
    row <- scen_map %>% dplyr::filter(as.integer(as.character(ScenLoop)) == nsim)
    if (nrow(row) != 1) stop(paste("Expected 1 SCEN_MAP row for nsim", nsim, "got", nrow(row)))
    s_str <- paste0(row$SCEN1[1], "_", row$SCEN3[1], "_", row$SCEN2[1])
    write_wine(as.character(nsim), nsim, s_str, CO2_PRICE)
  }
}
