# Shared setup for Accelerator stage scripts.
# wkube.py passes the dispatch values. custom.R supplies the rest.

prepare_local_workspace <- function(src_root, work_root = "/tmp/work") {
  if (!startsWith(src_root, "/mnt/wdrv")) return(src_root)
  if (dir.exists(work_root) && file.exists(file.path(work_root, ".workspace_ready"))) {
    return(work_root)
  }
  unlink(work_root, recursive = TRUE, force = TRUE)
  dir.create(work_root, recursive = TRUE, showWarnings = FALSE)
  rc <- system2("cp", c("-as", paste0(sub("/+$", "", src_root), "/."), work_root))
  if (rc != 0) stop(paste("Failed to build local workspace from", src_root))
  # Clear mutable/transient paths so jobs never write through symlinks into /mnt/wdrv/jobstore
  mutable_dirs <- c(
    "GLOBIOM/Model/gdx",
    "GLOBIOM/Model/output",
    "DownScale/gdx",
    "G4M/Data/GLOBIOM",
    "G4M/out",
    "Biodiversity_Link/Output",
    "Biodiversity_Link/temp_scen_cache",
    "Biodiversity_Link/transfer",
    "R/environment",
    "log",
    "output"
  )
  for (d in mutable_dirs) {
    p <- file.path(work_root, d)
    unlink(p, recursive = TRUE, force = TRUE)
    dir.create(p, recursive = TRUE, showWarnings = FALSE)
  }
  # GAMS put/execute_unload never create folders. On the shared drive these exist
  # already, but the wipe above removes them: GAMS then writes the g4m CSVs and IAMC
  # templates to gamsN.put/gamsN.gdx instead and still reports Normal completion.
  output_subdirs <- c(
    "GLOBIOM/Model/output/g4m",
    "GLOBIOM/Model/output/iamc"
  )
  for (d in output_subdirs) {
    dir.create(file.path(work_root, d), recursive = TRUE, showWarnings = FALSE)
  }
  unlink(file.path(work_root, "DownScale", "downscaling_pars.RData"), force = TRUE)
  unlink(file.path(work_root, "DownScale", ".Rprofile"), force = TRUE)
  # Unlink pre-existing runtime state symlinks that downstream save()/saveRDS() calls overwrite
  unlink(c(
    file.path(work_root, "G4M", "Data", "Default", "config.RData"),
    file.path(work_root, "G4M", "Data", "Default", "scenario_map.RData"),
    file.path(work_root, "Biodiversity_Link", "Input", "config.RData")
  ), force = TRUE)
  scen_map_files <- list.files(
    file.path(work_root, "Biodiversity_Link", "Input"),
    pattern = "^scenario_mapping_.*\\.csv$",
    full.names = TRUE
  )
  if (length(scen_map_files)) unlink(scen_map_files, force = TRUE)
  # Remove pre-existing GAMS output/tmp symlinks in GLOBIOM/Model so GAMS never writes through a symlink
  lst_files <- list.files(
    file.path(work_root, "GLOBIOM", "Model"),
    pattern = "_tmp\\.|\\.lst$|\\.lxi$|\\.log|\\.gsp$|\\.ref$",
    full.names = TRUE
  )
  if (length(lst_files)) unlink(lst_files, force = TRUE)
  # Case-compatibility aliases inside /tmp/work/Biodiversity_Link for Windows-authored scripts
  biodiv_dir <- file.path(work_root, "Biodiversity_Link")
  case_aliases <- c(
    G4M_DS_to_simu_link_final_limpopo.R = "G4M_DS_to_simu_link_final_limpopo.r",
    G4m_mapping.RData = "g4m_mapping.RData",
    G4M_mapping.RData = "g4m_mapping.RData",
    input = "Input"
  )
  for (alias in names(case_aliases)) {
    target <- unname(case_aliases[[alias]])
    alias_path <- file.path(biodiv_dir, alias)
    target_path <- file.path(biodiv_dir, target)
    lnk <- Sys.readlink(alias_path)
    if ((file.exists(target_path) || dir.exists(target_path)) &&
        !file.exists(alias_path) && !dir.exists(alias_path) && (is.na(lnk) || !nzchar(lnk))) {
      file.symlink(target, alias_path)
    }
  }
  file.create(file.path(work_root, ".workspace_ready"))
  work_root
}

load_run_config <- function() {
  suppressPackageStartupMessages(library(stringr))
  # The model tree is on the project space. /code holds the image build and the license.
  root <- Sys.getenv("PIPELINE_ROOT", "")
  if (!nzchar(root)) root <- "/code"
  CD <<- prepare_local_workspace(root)
  source(file.path(CD, "R/configuration/custom.R"), local = FALSE)

  restart <- Sys.getenv("RESTART_FILE")
  exe <- Sys.getenv("G4M_EXE")
  n_regions <- Sys.getenv("N_REGIONS")
  if (!nzchar(restart)) stop("RESTART_FILE is not set")
  if (!nzchar(exe)) stop("G4M_EXE is not set")
  if (!nzchar(n_regions)) stop("N_REGIONS is not set")
  if (GAMS_VERSION != "52.5") stop("GAMS_VERSION in custom.R must be 52.5")

  GLOBIOM_RESTART_FILE <<- restart
  G4M_EXE <<- exe
  SCENARIOS <<- dispatch_scenarios()
  SCENARIOS_FOR_DOWNSCALING <<- SCENARIOS
  SCENARIOS_FOR_G4M <<- SCENARIOS
  SCENARIOS_FOR_BIODIVERSITY <<- SCENARIOS
  N_REGIONS <<- as.integer(n_regions)
  setwd(CD)
  use_project_gams_license()
  invisible(NULL)
}

# Postproc and later GAMS stages call `gams` without license=, so GAMS falls
# back to the expired time-limited gamslice.txt shipped in the image. GLOBIOM
# already works with an explicit license= flag. Put a `gams` wrapper first on
# PATH that appends the project license to every call made via system().
# Only writes under /tmp (HOME is /nonexistent on Accelerator).
use_project_gams_license <- function() {
  license <- "/code/GLOBIOM/gamslice.txt"
  if (!file.exists(license)) {
    stop("License file is missing: /code/GLOBIOM/gamslice.txt")
  }

  bin <- "/tmp/accelerator-gams-bin"
  if (exists(".gams_real", envir = .GlobalEnv)) {
    real <- get(".gams_real", envir = .GlobalEnv)
  } else {
    real <- unname(Sys.which("gams"))
    if (!nzchar(real)) {
      gp <- Sys.getenv("GAMS_PATH")
      if (nzchar(gp) && file.exists(file.path(gp, "gams"))) real <- file.path(gp, "gams")
    }
    if (!nzchar(real)) stop("Could not find the gams executable to wrap")
    real <- normalizePath(real)
    if (startsWith(real, bin)) stop("gams wrapper would wrap itself")
    assign(".gams_real", real, envir = .GlobalEnv)
  }

  dir.create(bin, recursive = TRUE, showWarnings = FALSE)
  wrapper <- file.path(bin, "gams")
  # Put license= right after the input file: GAMS can drop a trailing
  # key=value after space-separated --name value pairs.
  writeLines(c(
    "#!/bin/sh",
    paste0('echo "gams wrapper: adding license=', license, '" >&2'),
    'if [ "$#" -eq 0 ]; then',
    paste0('  exec "', real, '" license=', license),
    'fi',
    'first="$1"',
    'shift',
    'has_o=0',
    'has_scr=0',
    'for arg in "$@"; do',
    '  case "$arg" in',
    '    o=*|O=*|output=*|OUTPUT=*) has_o=1 ;;',
    '    scrdir=*|SCRDIR=*) has_scr=1 ;;',
    '  esac',
    'done',
    'extra=""',
    'if [ "$has_o" -eq 0 ]; then',
    '  base=$(basename "$first" .gms)',
    '  extra="$extra o=/tmp/${base}.lst"',
    'fi',
    'if [ "$has_scr" -eq 0 ]; then',
    '  scr="/tmp/gams-scr-$$"',
    '  mkdir -p "$scr"',
    '  extra="$extra scrdir=$scr"',
    'fi',
    paste0('exec "', real, '" "$first" license=', license, ' $extra "$@"')
  ), wrapper)
  Sys.chmod(wrapper, "755")
  # Keep the wrapper first on PATH even if a later step (gdxrrw igdx) prepends
  # the GAMS system directory again.
  parts <- strsplit(Sys.getenv("PATH"), ":", fixed = TRUE)[[1]]
  parts <- parts[parts != bin & nzchar(parts)]
  Sys.setenv(PATH = paste(c(bin, parts), collapse = ":"))
  message("gams wrapper active: ", wrapper, " -> ", real, " license=", license,
          " | which gams: ", Sys.which("gams"))
  invisible(wrapper)
}

use_link_packages <- function() {
  suppressPackageStartupMessages({
    library(fs)
    library(tidyverse)
    library(data.table)
  })
}

dispatch_scenarios <- function() {
  scen <- Sys.getenv("SCENARIOS")
  if (!nzchar(scen)) stop("SCENARIOS is not set")
  as.integer(strsplit(scen, ",", fixed = TRUE)[[1]])
}

run_root <- function() {
  job_id <- Sys.getenv("ROOT_JOB_ID")
  if (!nzchar(job_id)) stop("ROOT_JOB_ID is not set")
  file.path("/mnt/wdrv/link-runs", job_id)
}

# Stable id used in the file names the existing readers already open.
cluster_id <- function() {
  DATE_LABEL
}

copy_file <- function(src, dest) {
  if (!file.exists(src)) stop(paste("Missing file", src))
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
  if (nzchar(Sys.readlink(dest))) unlink(dest)
  ok <- file.copy(src, dest, overwrite = TRUE)
  if (!isTRUE(ok)) stop(paste("Copy failed:", src, "->", dest))
}

link_file <- function(src, dest) {
  if (!file.exists(src)) stop(paste("Missing file", src))
  dir.create(dirname(dest), recursive = TRUE, showWarnings = FALSE)
  if (file.exists(dest) || nzchar(Sys.readlink(dest))) unlink(dest)
  ok <- file.symlink(src, dest)
  if (!isTRUE(ok)) copy_file(src, dest)
}

# copy = TRUE puts real files on local disk instead of symlinks into the
# /mnt/wdrv FUSE mount. Stages that run gdxmerge on these files need it:
# gdxmerge segfaulted (rc 139) reading the large GDXs through the mount.
stage_globiom_gdx <- function(copy = FALSE) {
  dest_dir <- file.path(CD, WD_GLOBIOM, "Model", "gdx")
  dir.create(dest_dir, recursive = TRUE, showWarnings = FALSE)
  for (nsim in dispatch_scenarios()) {
    src <- file.path(run_root(), "globiom", nsim, "output.gdx")
    dest <- file.path(dest_dir, sprintf("output_%s.%06d.gdx", cluster_id(), nsim))
    if (copy) copy_file(src, dest) else link_file(src, dest)
  }
  cluster_nr_globiom <<- cluster_id()
}

stage_landcover <- function() {
  name <- paste0("output_landcover_", PROJECT, "_", DATE_LABEL, ".gdx")
  src <- file.path(run_root(), "postproc", name)
  dest <- file.path(CD, WD_DOWNSCALING, "input", name)
  link_file(src, dest)
}

source_link <- function() {
  library(gdxrrw)
  gams <- Sys.getenv("GAMS_PATH")
  if (!nzchar(gams)) stop("GAMS_PATH is not set")
  igdx(gams)
  source(file.path(CD, "R/helper_functions.R"))
  source(file.path(CD, "R/post_processing.R"))
  source(file.path(CD, "R/transfer.R"))
  raw_get_mapping <- get_mapping
  get_mapping <<- function() {
    m <- raw_get_mapping()
    m <- m %>% dplyr::filter(!is.na(ScenLoop) & ScenLoop %in% SCENARIOS)
    if (nrow(m) > 0) m$ScenNr <- 0:(nrow(m) - 1)
    m
  }
  # igdx() and the sourced helpers can reorder PATH; put the license wrapper back.
  use_project_gams_license()
}
