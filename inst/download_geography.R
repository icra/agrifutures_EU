download_boundary <- function() {
  path <- boundary_path()
  base <- "https://gisco-services.ec.europa.eu/distribution/v2/countries/geojson"
  download_file(paste(base, basename(path), sep = "/"), path)
}

download_crops <- function() {
  base <- "https://jeodpp.jrc.ec.europa.eu/ftp/jrc-opendata/EUCROPMAP/2022"
  paths <- crop_paths()
  vapply(paths, function(path) download_file(paste(base, basename(path), sep = "/"), path), "")
}
