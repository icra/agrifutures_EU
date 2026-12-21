# Run from the project root. This script prepares the inputs for a later targets run.
if (!file.exists("_targets.R")) stop("Executa aquest script des de l'arrel d'agrifutures_EU.")
source("R/config.R")
source("R/inputs.R")
source("R/hpc.R")
read_project_environment()
source("R/climate.R")
source("R/observed_climate.R")
for (script in c("common", "geography", "soil", "observed", "cmip6")) {
  source(file.path("inst", paste0("download_", script, ".R")))
}

groups <- list(
  area = download_boundary, crops = download_crops, soil = download_soil,
  observed = download_observed, cmip6 = download_cmip6
)
selection <- commandArgs(trailingOnly = TRUE)
if (length(selection) == 2L && selection[1L] == "cmip6" && endsWith(selection[2L], ".nc")) {
  message("Fitxer disponible a ", download_cmip6(selection[2L]))
} else {
  if (!length(selection) || identical(selection, "all")) selection <- names(groups)
  if (length(setdiff(selection, names(groups)))) {
    stop("Grups disponibles: ", paste(names(groups), collapse = ", "))
  }
  for (group in unique(selection)) {
    files <- groups[[group]]()
    message(group, ": ", length(files), " fitxers disponibles a data/")
  }
}
