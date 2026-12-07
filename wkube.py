from pathlib import Path

from accli import WKubeTask

ROOT = Path(__file__).resolve().parent
PIPELINE_ROOT = "/mnt/wdrv/jobstore/20261203/399c03b7-2da2-4de5-8d4a-634453e12d8f"
# Reuse completed GLOBIOM + Initial postproc outputs under /mnt/wdrv/link-runs/<id>.
# Set to "" for a fresh full run starting from globiom.
REUSE_ROOT_JOB_ID = "22824"

# Dispatch values. custom.R is not parsed. Jobs receive these in the environment.
SCENARIOS = (24, 25, 26)
N_REGIONS = 59
RESTART_FILE = "a4_20260901.g00"
G4M_EXE = "g4m_global_SSP2_FAOFRA2015_UKBEIS2021_v11_1_NI_YWprotIpol.exe"

GAMS_STACK = "GAMS52_5__R4_6"
WINE_STACK = "WINE64__CONSOLE"

# The filtered model tree is over the 1 GB job-folder limit, so the solve reads
# the project-space copy. The image build runs before /mnt/wdrv exists, so the
# job folder keeps only the license and the R package install.
GAMS_EXCLUDE = "*"
GAMS_INCLUDE = "init.R,GLOBIOM/gamslice.txt,GLOBIOM/Model/cplex.opt"
# The Wine image does not run init.R. That script installs R packages with apt.
WINE_EXCLUDE = "*"
WINE_INCLUDE = "GLOBIOM/gamslice.txt"

SCENARIO_LIST = ",".join(str(nsim) for nsim in SCENARIOS)
DOWN_IDS = range(len(SCENARIOS) * N_REGIONS)


def run_r(script: str) -> str:
    lines = ["set -eu"]
    if REUSE_ROOT_JOB_ID:
        lines.append(f'export ROOT_JOB_ID="{REUSE_ROOT_JOB_ID}"')
    lines.extend(
        [
            f'export PIPELINE_ROOT="{PIPELINE_ROOT}"',
            f'cd "{PIPELINE_ROOT}"',
            f"Rscript R/accelerator/{script}",
        ]
    )
    return "\n".join(lines)


def base_conf() -> dict:
    return {
        "SCENARIOS": SCENARIO_LIST,
        "N_REGIONS": str(N_REGIONS),
        "RESTART_FILE": RESTART_FILE,
        "G4M_EXE": G4M_EXE,
    }


def gams_task(
    name: str, script: str, conf: dict, ram_gib: int, disk_gib: int, hours: int
) -> WKubeTask:
    return WKubeTask(
        name=name,
        job_folder=str(ROOT),
        exclude=GAMS_EXCLUDE,
        include=GAMS_INCLUDE,
        base_stack=GAMS_STACK,
        command=run_r(script),
        required_cores=1,
        required_ram=ram_gib * 1024**3,
        required_storage_local=disk_gib * 1024**3,
        required_storage_workflow=1 * 1024**3,
        timeout=hours * 60 * 60,
        build_timeout=24 * 60 * 60,
        conf=conf,
    )


def wine_task(name: str, slot: str) -> WKubeTask:
    lines = ["set -eu"]
    if REUSE_ROOT_JOB_ID:
        lines.append(f'export ROOT_JOB_ID="{REUSE_ROOT_JOB_ID}"')
    lines.extend(
        [
            'if [ -z "$ROOT_JOB_ID" ]; then echo "ROOT_JOB_ID is not set" >&2; exit 1; fi',
            f'test -f "{PIPELINE_ROOT}/G4M/{G4M_EXE}"',
            f'bash "/mnt/wdrv/link-runs/$ROOT_JOB_ID/g4m-cmd/{slot}/wine.sh"',
        ]
    )
    command = "\n".join(lines)
    return WKubeTask(
        name=name,
        job_folder=str(ROOT),
        exclude=WINE_EXCLUDE,
        include=WINE_INCLUDE,
        base_stack=WINE_STACK,
        command=command,
        required_cores=1,
        required_ram=8 * 1024**3,
        required_storage_local=8 * 1024**3,
        required_storage_workflow=1 * 1024**3,
        timeout=12 * 60 * 60,
        build_timeout=24 * 60 * 60,
        conf=base_conf(),
    )


def globiom_task(nsim: int) -> WKubeTask:
    conf = base_conf()
    conf["NSIM"] = str(nsim)
    return gams_task(
        name=f"GLOBIOM nsim {nsim}",
        script="run_globiom.R",
        conf=conf,
        ram_gib=24,
        disk_gib=12,
        hours=12,
    )


# name is popped before the holder check. No other arguments, so this stays a holder.
globiom = WKubeTask(name="GLOBIOM-G4M")
for nsim in SCENARIOS:
    globiom.add_child(globiom_task(nsim))

postproc = gams_task("Initial postproc", "run_postproc.R", base_conf(), 32, 32, 6)
globiom.add_callback(postproc)

downscaling = WKubeTask(name="Downscaling")
for scen_nr in DOWN_IDS:
    conf = base_conf()
    conf["SCEN_NR"] = str(scen_nr)
    downscaling.add_child(
        gams_task(
            name=f"Downscale {scen_nr}",
            script="run_downscale.R",
            conf=conf,
            ram_gib=8,
            disk_gib=8,
            hours=6,
        )
    )
postproc.add_callback(downscaling)

merge = gams_task("Merge downscaling", "run_merge.R", base_conf(), 32, 32, 6)
downscaling.add_callback(merge)

csv = gams_task("G4M CSV", "run_csv.R", base_conf(), 16, 12, 4)
merge.add_callback(csv)

baseline_prep = gams_task(
    "G4M baseline prep",
    "run_g4m_prep.R",
    {**base_conf(), "G4M_MODE": "baseline"},
    8,
    8,
    2,
)
csv.add_callback(baseline_prep)

baseline_wine = wine_task("G4M baseline", "baseline")
baseline_prep.add_callback(baseline_wine)

scenario_prep = gams_task(
    "G4M scenario prep",
    "run_g4m_prep.R",
    {**base_conf(), "G4M_MODE": "scenarios"},
    8,
    8,
    2,
)
baseline_wine.add_callback(scenario_prep)

g4m_scenarios = WKubeTask(name="G4M scenarios")
for nsim in SCENARIOS:
    g4m_scenarios.add_child(wine_task(f"G4M nsim {nsim}", str(nsim)))
scenario_prep.add_callback(g4m_scenarios)

compile_g4m = gams_task("Compile G4M", "run_compile.R", base_conf(), 16, 12, 4)
g4m_scenarios.add_callback(compile_g4m)

final = gams_task("Final postproc", "run_final.R", base_conf(), 32, 32, 6)
compile_g4m.add_callback(final)

biodiversity = WKubeTask(name="Biodiversity")
for scen_nr in DOWN_IDS:
    conf = base_conf()
    conf["SCEN_NR"] = str(scen_nr)
    biodiversity.add_child(
        gams_task(
            name=f"Biodiversity {scen_nr}",
            script="run_biodiversity.R",
            conf=conf,
            ram_gib=16,
            disk_gib=12,
            hours=6,
        )
    )
final.add_callback(biodiversity)

ncdf = WKubeTask(name="NetCDF")
for nsim in SCENARIOS:
    conf = base_conf()
    conf["NSIM"] = str(nsim)
    ncdf.add_child(
        gams_task(
            name=f"NetCDF nsim {nsim}",
            script="run_ncdf.R",
            conf=conf,
            ram_gib=16,
            disk_gib=16,
            hours=6,
        )
    )
biodiversity.add_callback(ncdf)

# Same holder. Dispatch either name.
pipeline = globiom
