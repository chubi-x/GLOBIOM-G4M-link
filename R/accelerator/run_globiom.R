pipeline_root <- Sys.getenv("PIPELINE_ROOT", "/code")
source(file.path(pipeline_root, "R/accelerator/common.R"))
load_run_config()

nsim <- Sys.getenv("NSIM")
if (!nzchar(nsim)) stop("NSIM is not set")
last_year <- Sys.getenv("LAST_YEAR", "2010")

license <- "/code/GLOBIOM/gamslice.txt"
if (!file.exists(license)) stop("License file is missing: /code/GLOBIOM/gamslice.txt")

setwd(file.path(CD, WD_GLOBIOM, "Model"))
dir.create("gdx", showWarnings = FALSE)
restart <- sub("\\.g00$", "", GLOBIOM_RESTART_FILE)
args <- gsub("//nsim=%1", "", GLOBIOM_GAMS_ARGS)
args <- gsub("//nsim=[^ ]*", "", args)
args <- gsub("//last_year=[^ ]*", "", args)
lst <- file.path("/tmp", sub("\\.gms$", ".lst", GLOBIOM_SCEN_FILE))
out <- "/tmp/output.gdx"
cmd <- paste(
  "gams", GLOBIOM_SCEN_FILE,
  args,
  "lo=3",
  paste0("o=", lst),
  paste0("gdx=", out),
  paste0("license=", license),
  "errMsg=1 PC=2 PS=0 PW=32767 checkErrorLevel=1",
  paste0("//extra_parameters=license=", license),
  paste0("-r t/", restart),
  paste0("//nsim=", nsim),
  paste0("//last_year=", last_year)
)
cat("gams command:", cmd, "\n")
rc <- system(cmd)
if (rc != 0) stop(paste("gams failed with return code", rc))

if (!file.exists(out)) stop("gams did not write /tmp/output.gdx")
if (file.exists(lst)) {
  inc <- grep("7_output", readLines(lst, warn = FALSE), value = TRUE)
  cat("7_output lines in", lst, ":", length(inc), "\n")
  if (length(inc)) cat(head(inc, 5), sep = "\n")
}
syms <- system2("gdxdump", c(out, "symbols"), stdout = TRUE)
need <- c("OUTPUT", "OUTPUT_AG", "OUTPUT_AG_ITEM", "LANDCOVER_COMPARE_SCEN", "LUC_COMPARE_SCEN0", "QSubCalo_Compare2")
found <- vapply(need, function(s) any(grepl(paste0("^\\s*[0-9]+\\s+", s, "\\s"), syms, ignore.case = TRUE)), logical(1))
if (!all(found)) stop(paste("output.gdx is missing reporting symbols from 7_output.gms:", paste(need[!found], collapse = ", ")))
dest <- file.path(run_root(), "globiom", nsim, "output.gdx")
copy_file(out, dest)
