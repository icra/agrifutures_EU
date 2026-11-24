# Use one allocated node. Targets workers are local processes on that node.
source("R/hpc.R")
read_project_environment()
args <- commandArgs(trailingOnly = TRUE)
if (length(args) > 1L || (length(args) && !args %in% c("reference", "all"))) {
  stop("Ús: Rscript --vanilla inst/run_hpc.R [reference|all]")
}
if (!nzchar(Sys.getenv("AGRIFUTURES_WORKERS"))) {
  cpus <- suppressWarnings(as.integer(Sys.getenv("SLURM_CPUS_PER_TASK", "1")))
  if (is.na(cpus) || cpus < 1L) cpus <- 1L
  Sys.setenv(AGRIFUTURES_WORKERS = min(50L, max(1L, cpus - 1L)))
}
Sys.setenv(OMP_NUM_THREADS = "1", OPENBLAS_NUM_THREADS = "1", GDAL_NUM_THREADS = "1", GDAL_CACHEMAX = "128")
if (identical(args, "reference")) {
  targets::tar_make(names = c(reference, present))
} else {
  targets::tar_make()
}
