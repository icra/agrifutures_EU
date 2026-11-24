download_soil <- function() {
  paths <- soil_paths()
  base <- sprintf("https://files.isric.org/soilgrids/latest/data_aggregated/%dm", soil_resolution)
  for (name in setdiff(names(paths), "depth")) {
    path <- paths[[name]]
    property <- sub("_.*$", "", name)
    download_file(paste(base, property, basename(path), sep = "/"), path)
  }
  download_file(
    "https://files.isric.org/soilgrids/former/2017-03-10/data/BDRICM_M_250m_ll.tif",
    paths[["depth"]]
  )
  paths
}
