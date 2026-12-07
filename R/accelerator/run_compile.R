pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()
use_link_packages()

# The repo's merge_files.so is a Windows PE32+ DLL; rebuild it for Linux in /tmp.
merge_src_dir <- file.path(CD, WD_G4M, "tableMergeForLinker")
if (!dir.exists(merge_src_dir)) stop(paste("Missing", merge_src_dir))
merge_build_dir <- "/tmp/tableMergeForLinker"
so <- "/tmp/merge_files.so"
unlink(merge_build_dir, recursive = TRUE, force = TRUE)
unlink(so, force = TRUE)
# -L dereferences symlinks (sources in /tmp/work may be symlinks) into regular files.
cp_status <- system2("cp", c("-rL", merge_src_dir, merge_build_dir))
if (cp_status != 0) stop(paste("cp -rL", merge_src_dir, merge_build_dir, "failed with exit code", cp_status))
stale_bins <- list.files(merge_build_dir, pattern = "\\.(o|so)$", recursive = TRUE, full.names = TRUE)
unlink(stale_bins, force = TRUE)
# Sources include "intToStr.h" but file is "IntToStr.h"; Linux is case-sensitive.
gui_dir <- file.path(merge_build_dir, "g4m_GUI_elements")
if (file.exists(file.path(gui_dir, "IntToStr.h")) && !file.exists(file.path(gui_dir, "intToStr.h"))) {
  if (!file.symlink("IntToStr.h", file.path(gui_dir, "intToStr.h"))) stop(paste("Failed to symlink intToStr.h in", gui_dir))
}
merge_cpp <- file.path(merge_build_dir, "tableMerge_EPA_csv_linker.cpp")
if (!file.exists(merge_cpp)) stop(paste("Missing", merge_cpp))
# Upstream C++ indexes co2_price[j] over tableType index j={0,1}; single-scenario runs have Ns=1.
cpp_txt <- readLines(merge_cpp, warn = FALSE)
writeLines(gsub("co2_price[j]", "co2_price[0]", cpp_txt, fixed = TRUE), merge_cpp)
old_wd <- setwd(merge_build_dir)
shlib_status <- system2(file.path(R.home("bin"), "R"), c("CMD", "SHLIB", "-o", so, merge_cpp))
setwd(old_wd)
if (shlib_status != 0) stop(paste("R CMD SHLIB failed with exit code", shlib_status))
if (!file.exists(so)) stop(paste("R CMD SHLIB did not produce", so))
dyn.load(so)

# get_mapping() (used by the split script) comes from source_link() and needs
# cluster_nr_globiom, which stage_globiom_gdx() sets.
stage_globiom_gdx()
source_link()

g4m_out_src <- file.path(run_root(), "g4m-out")
g4m_out_files <- list.files(g4m_out_src, full.names = TRUE)
if (length(g4m_out_files) == 0) stop(paste("No G4M outputs in", g4m_out_src))
g4m_out_dest <- file.path(CD, WD_G4M, "out", paste0(PROJECT, "_", DATE_LABEL))
dir.create(g4m_out_dest, recursive = TRUE, showWarnings = FALSE)
for (src in g4m_out_files) link_file(src, file.path(g4m_out_dest, basename(src)))

# Split script reads area_harvest_map_*.csv from out/<PROJECT>_<DATE_LABEL>, so run it after linking.
split_r <- file.path(CD, WD_G4M, "Natreg_plantd_split", "G4M_out_split_planted_vs_natregen_v2.R")
if (!file.exists(split_r)) stop(paste("Missing", split_r))

# The split script is run unmodified; this child env shims its Windows-only paths
# and missing packages. Relative paths resolve from file.path(CD, WD_G4M), where
# the script setwd()s before reading.
split_env <- new.env(parent = .GlobalEnv)
split_env$library <- function(package, ..., character.only = FALSE) {
  pkg <- if (character.only) package else deparse(substitute(package))
  if (pkg == "openxlsx") return(invisible(FALSE))
  do.call(base::library, c(list(pkg, character.only = TRUE), list(...)))
}
# Only feeds the unused G4M_globiom_map.
split_env$read.xlsx <- function(...) NULL
build_map_G4M_id <- function() {
  grid <- data.table::fread("Data/Default/oecd_ssp2_decc2016_pbl_r31_r37_r59_16032022.csv",
                            select = c("x", "y", "simuid", "country", "landarea"))
  grid <- as.data.frame(grid)
  grid <- grid[!duplicated(grid[, c("x", "y")]), , drop = FALSE]
  idx <- utils::read.csv("Natreg_plantd_split/country_index_to_orderedIndex.csv")
  idx$country <- idx$country_index + 1
  iso <- utils::read.csv("Natreg_plantd_split/country_orderedIndex_to_ISO3.csv")[, c("country_orderedIndex", "iso")]
  cmap <- merge(idx[, c("country", "country_orderedIndex")], iso, by = "country_orderedIndex")
  grid$iso <- cmap$iso[match(grid$country, cmap$country)]
  shares_codes <- unique(utils::read.csv("Natreg_plantd_split/G4M_naturalFor_shares.csv")$code)
  grid$code <- ifelse(grid$country %in% shares_codes, as.integer(grid$country), NA_integer_)
  grid$cell_area_fm_kha <- as.numeric(grid$landarea)
  grid$g4m_05_id <- as.integer(grid$simuid)
  data.frame(x = grid$x, y = grid$y, code = grid$code, iso = grid$iso,
             cell_area_fm_kha = grid$cell_area_fm_kha, g4m_05_id = grid$g4m_05_id)
}
split_env$read.csv <- function(file, ...) {
  if (grepl("country_index_to_orderedIndex\\.csv$", file)) {
    return(utils::read.csv("Natreg_plantd_split/country_index_to_orderedIndex.csv", ...))
  }
  if (grepl("country_orderedIndex_to_ISO3\\.csv$", file)) {
    # Drop the G4M_country text column so the script's pivot_longer sees only numeric/iso columns.
    iso <- utils::read.csv("Natreg_plantd_split/country_orderedIndex_to_ISO3.csv", ...)
    return(iso[, c("country_orderedIndex", "iso")])
  }
  if (grepl("glc_glfm\\.csv$", file)) {
    if (file.exists(file)) return(utils::read.csv(file, ...))
    return(build_map_G4M_id())
  }
  utils::read.csv(file, ...)
}
source(split_r, local = split_env)

# Publish newly written split files (regular files, not the linked inputs) for later stages.
split_files <- list.files(g4m_out_dest, pattern = "area_harvest_map.*split.*\\.csv$", full.names = TRUE)
split_files <- split_files[!nzchar(Sys.readlink(split_files))]
for (f in split_files) copy_file(f, file.path(run_root(), "g4m-out", basename(f)))
message("Published ", length(split_files), " split file(s) to ", g4m_out_src)

compile_g4m_data(baseline = FALSE)

out_dir <- file.path(CD, WD_GLOBIOM, "Model", "output", "g4m", paste0(PROJECT, "_", DATE_LABEL))
result <- file.path(out_dir, G4M_FEEDBACK_FILE)
if (!file.exists(result)) stop(paste("Missing", result))
raw <- read.csv(result, header = TRUE)
clean <- na.omit(raw)
names(clean) <- gsub("^X", "", names(clean))
file.rename(result, file.path(out_dir, sub("\\.csv$", "_raw.csv", G4M_FEEDBACK_FILE)))
write.csv(clean, result, row.names = FALSE)
copy_file(result, file.path(run_root(), "g4m-feedback", basename(result)))
