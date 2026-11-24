write_geotiff <- function(raster, path, datatype = "FLT4S") {
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  temporary <- tempfile(tmpdir = dirname(path), fileext = ".tif")
  on.exit(unlink(temporary), add = TRUE)
  terra::writeRaster(raster, temporary, overwrite = TRUE, datatype = datatype,
                     gdal = c("COMPRESS=DEFLATE", "TILED=YES"))
  if (!file.rename(temporary, path)) stop("No es pot desar ", path)
  path
}

annual_monthly_climate <- function(path, raw_variable, years) {
  nc <- ncdf4::nc_open(path)
  on.exit(ncdf4::nc_close(nc), add = TRUE)
  unit <- nc$var[[raw_variable]]$units
  field <- terra::rast(path, subds = raw_variable)
  if (terra::xmin(field) >= 180 && terra::xmax(field) > 180) {
    field <- terra::shift(field, dx = -360)
  } else if (terra::xmin(field) >= 0 && terra::xmax(field) > 180) {
    field <- terra::rotate(field)
  }
  field <- terra::crop(field, terra::ext(-18, 38, 33, 74), snap = "out")
  dates <- terra::time(field)
  if (!inherits(dates, c("Date", "POSIXt")) || anyNA(dates) || anyDuplicated(dates)) {
    stop("L'eix temporal no conté dates diàries úniques: ", path)
  }
  years_found <- as.integer(format(dates, "%Y"))
  bands <- which(years_found %in% years)
  dates <- as.Date(dates[bands], tz = "UTC")
  expected <- seq(as.Date(sprintf("%d-01-01", min(years))), as.Date(sprintf("%d-12-31", max(years))), by = "day")
  expected <- expected[as.integer(format(expected, "%Y")) %in% years]
  if (length(dates) != length(expected) || any(dates != expected)) {
    stop("Falten dates diàries en el període demanat: ", path,
         " (", length(dates), " de ", length(expected), " dies).")
  }
  field <- field[[bands]]
  month_index <- as.integer(format(dates, "%Y%m"))
  if (raw_variable == "pr") {
    if (!unit %in% c("kg m-2 s-1", "kg m^-2 s^-1", "kg/m2/s")) stop("Unitat de precipitació NASA: ", unit)
    monthly <- terra::tapp(field, month_index, "sum") * 86400
    groups <- "ppt"
  } else {
    if (!unit %in% c("K", "degC", "degree_Celsius", "degrees_Celsius", "degree_C", "Celsius", "celsius")) {
      stop("Unitat de temperatura desconeguda: ", unit)
    }
    monthly <- terra::tapp(field, month_index, "mean")
    offset <- if (unit == "K") 273.15 else 0
    monthly <- monthly - offset
    groups <- switch(raw_variable, tasmin = "tmin", tasmax = "tmax", tas = "tmit")
    if (groups == "tmin") {
      monthly <- c(monthly, terra::tapp(field, month_index, "min") - offset)
      groups <- c(groups, "tminabs")
    }
  }
  names(monthly) <- unlist(lapply(groups, function(id) paste(id, unique(month_index), sep = "_")))
  monthly
}

monthly_normal <- function(files, variable, years) {
  raster <- terra::rast(unname(files))
  pattern <- paste0("^", variable, "_[0-9]{6}$")
  layer_names <- names(raster)
  selected <- which(grepl(pattern, layer_names))
  months <- as.integer(sub(".*_", "", layer_names[selected]))
  in_period <- (months %/% 100L) %in% years
  selected <- selected[in_period]
  months <- months[in_period]
  expected <- as.vector(outer(1:12, years * 100L, "+"))
  if (length(months) != length(expected) || any(sort(months) != sort(expected))) {
    stop("Falten mesos, o hi ha mesos duplicats, per a ", variable)
  }
  result <- terra::tapp(raster[[selected]], months %% 100L, "mean")
  names(result) <- sprintf("m%02d", 1:12)
  result
}

prepare_model_normal <- function(monthly_files, years, model, experiment, period) {
  setNames(vapply(climate_variables, function(variable) {
    monthly <- monthly_normal(monthly_files, variable, years)
    path <- file.path("data/climate/model_normals", model, experiment, period, paste0(variable, ".tif"))
    write_geotiff(monthly, path)
  }, ""), climate_variables)
}

prepare_projection <- function(reference_paths, model_reference_paths, future_paths, grid, model, scenario) {
  configure_terra_worker()
  template <- terra::rast(grid)
  setNames(vapply(climate_variables, function(variable) {
    reference <- terra::rast(reference_paths[[variable]])
    past <- terra::rast(model_reference_paths[[variable]])
    future <- terra::rast(future_paths[[variable]])
    if (!terra::compareGeom(past, future, stopOnError = FALSE)) {
      stop("Les malles CMIP6 històrica i futura no coincideixen: ", model, " / ", variable)
    }
    change <- terra::project(future - past, template, method = "bilinear")
    if (variable == "ppt") {
      # Ratios are unstable in dry months. Apply an additive delta where the model baseline is <1 mm.
      ratio <- terra::ifel(past >= 1, future / past, NA)
      ratio <- terra::project(ratio, template, method = "bilinear")
      projected <- terra::ifel(is.na(ratio), reference + change, reference * ratio)
      projected <- terra::ifel(projected < 0, 0, projected)
    } else {
      projected <- reference + change
    }
    names(projected) <- sprintf("m%02d", 1:12)
    write_geotiff(terra::mask(projected, template), file.path(
      "data/climate/projections", scenario, model, paste0(variable, ".tif")
    ))
  }, ""), climate_variables)
}
