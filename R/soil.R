prepare_soil <- function(files, grid) {
  expected <- soil_paths()
  # File targets can reload paths without the names assigned by soil_paths().
  if (is.null(names(files))) {
    names(files) <- names(expected)[match(basename(files), basename(expected))]
  }
  files <- files[names(expected)]
  if (anyNA(files)) {
    stop("Falten els ràsters de sòl següents ", paste(basename(expected[is.na(files)]), collapse = ", "))
  }

  configure_terra_worker()
  template <- terra::rast(grid)
  depth_source <- terra::rast(files[["depth"]])
  # Trim the global 250 m source before projecting it onto the EU grid.
  depth_source <- terra::crop(depth_source, terra::ext(-18, 38, 33, 74))
  depth <- terra::mask(terra::project(depth_source, template, method = "average"), template)
  depth[depth <= 0 | depth > 200] <- NA
  limits <- c(0, 5, 15, 30, 60, 100)
  weighted <- function(property, scale) {
    samples <- terra::rast(unname(files[startsWith(names(files), paste0(property, "_"))]))
    samples <- terra::project(samples, template, method = "average") / scale
    numerator <- terra::init(template, 0)
    denominator <- terra::init(template, 0)
    for (i in seq_len(length(limits) - 1L)) {
      width <- terra::clamp(depth - limits[i], 0, diff(limits)[i])
      value <- samples[[i]]
      numerator <- numerator + terra::ifel(width == 0, 0, value * width)
      denominator <- denominator + width
    }
    terra::mask(numerator / denominator, template)
  }
  porosity <- 1 - weighted("bdod", 100) / 2.65
  porosity[porosity < 0 | porosity > 1] <- NA
  soil <- c(depth, porosity, weighted("cfvo", 10))
  names(soil) <- c("depth_cm", "porosity", "stones_pct")
  write_geotiff(soil, "data/soil/soil_properties.tif")
}
