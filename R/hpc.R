read_project_environment <- function() {
  if (file.exists(".Renviron") && !readRenviron(".Renviron")) {
    stop("No s'ha pogut llegir el fitxer .Renviron del projecte.")
  }
}

pipeline_controller <- function() {
  workers <- suppressWarnings(as.integer(Sys.getenv("AGRIFUTURES_WORKERS", "1")))
  if (is.na(workers) || workers < 1L) stop("AGRIFUTURES_WORKERS ha de ser un enter positiu.")
  if (workers == 1L) return(NULL)
  if (!requireNamespace("crew", quietly = TRUE)) stop("Cal instal·lar crew per executar en paral·lel.")
  crew::crew_controller_local(workers = workers, seconds_idle = 120)
}

configure_terra_worker <- function() {
  memory <- suppressWarnings(as.numeric(Sys.getenv("AGRIFUTURES_TERRA_GB", "0.75")))
  if (is.na(memory) || memory < 0.1) stop("AGRIFUTURES_TERRA_GB ha de ser com a mínim 0,1.")
  terra::terraOptions(memmax = memory, progress = 0)
}
