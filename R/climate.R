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
  calendar_attr <- ncdf4::ncatt_get(nc, "time", "calendar")
  calendar <- if (calendar_attr$hasatt) calendar_attr$value else "standard"
  no_leap <- calendar %in% c("365_day", "noleap")
  if (!no_leap && !calendar %in% c("standard", "gregorian", "proleptic_gregorian")) {
    stop("Calendari CMIP6 no admès (", calendar, ") a ", path)
  }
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
  if (no_leap) expected <- expected[format(expected, "%m-%d") != "02-29"]
  if (length(dates) != length(expected) || any(dates != expected)) {
    stop("Falten dates diàries en el període demanat: ", path,
         " (", length(dates), " de ", length(expected), " dies amb el calendari ", calendar, ").")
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

cmip_monthly_stack <- function(files) {
  bounds <- terra::ext(-18, 38, 33, 74)
  sources <- lapply(unname(files), function(path) {
    raster <- terra::rast(path)
    limits <- as.vector(terra::ext(raster))
    if (!terra::is.lonlat(raster) || any(abs(terra::res(raster) - 0.25) > 1e-6)) {
      stop("S'esperava una malla geogràfica CMIP6 de 0,25 graus a ", path)
    }
    # NASA's NCSS subset across Greenwich labels the original columns 0.125° too far west.
    if (all(abs(limits[1:2] - c(-18.125, 38.125)) < 1e-6)) {
      raster <- terra::shift(raster, dx = 0.125)
      limits <- as.vector(terra::ext(raster))
    }
    if (any(abs(limits * 4 - round(limits * 4)) > 1e-6)) {
      stop("El ràster no està alineat amb la malla CMIP6 a ", path)
    }
    # Keep two source cells beyond the study bounds for bilinear projection.
    if (limits[1] > -17.5 || limits[2] < 37.5 || limits[3] > 33.5 || limits[4] < 73.5) {
      stop("El ràster CMIP6 no cobreix el domini europeu amb marge a ", path)
    }
    if (all(limits == as.vector(bounds))) return(raster)
    terra::crop(raster, bounds, extend = TRUE)
  })
  do.call(c, sources)
}

monthly_normal <- function(raster, variable, years) {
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
  raster <- cmip_monthly_stack(monthly_files)
  setNames(vapply(climate_variables, function(variable) {
    monthly <- monthly_normal(raster, variable, years)
    path <- file.path("data/climate/model_normals", model, experiment, period, paste0(variable, ".tif"))
    write_geotiff(monthly, path)
  }, ""), climate_variables)
}

prepare_projection <- function(reference_paths, model_reference_paths, future_paths, grid, model, scenario) {
  configure_terra_worker()
  template <- terra::rast(grid)
  scratch <- terra::terraOptions(print = FALSE)$tempdir
  layers <- seq_len(12L)
  geotiff_options <- c("COMPRESS=DEFLATE", "TILED=YES", "BIGTIFF=IF_SAFER")
  setNames(vapply(climate_variables, function(variable) {
    reference <- terra::rast(reference_paths[[variable]])
    past <- terra::rast(model_reference_paths[[variable]])
    future <- terra::rast(future_paths[[variable]])
    if (any(vapply(list(reference, past, future), terra::nlyr, numeric(1L)) != length(layers))) {
      stop("Calen 12 capes mensuals per a ", model, " / ", variable)
    }
    if (!terra::compareGeom(past, future, stopOnError = FALSE)) {
      stop("Les malles CMIP6 històrica i futura no coincideixen: ", model, " / ", variable)
    }
    path <- file.path("data/climate/projections", scenario, model, paste0(variable, ".tif"))
    dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
    output <- tempfile(paste0(variable, "-"), tmpdir = dirname(path), fileext = ".tif")
    intermediates <- tempfile(c("cmip-change-", "cmip-ratio-"), tmpdir = scratch, fileext = ".tif")
    on.exit(unlink(c(output, intermediates)), add = TRUE)

    change <- terra::project(future - past, template, method = "bilinear",
                             filename = intermediates[1L], gdal = geotiff_options)
    precipitation <- variable == "ppt"
    inputs <- c(reference, change)
    if (precipitation) {
      # Ratios are unstable in dry months. Apply an additive delta where the model baseline is <1 mm.
      ratio <- terra::ifel(past >= 1, future / past, NA)
      ratio <- terra::project(ratio, template, method = "bilinear",
                              filename = intermediates[2L], gdal = geotiff_options)
      inputs <- c(inputs, ratio)
    }
    project_block <- function(values) {
      baseline <- values[, layers, drop = FALSE]
      projected <- baseline + values[, 12L + layers, drop = FALSE]
      if (precipitation) {
        factor <- values[, 24L + layers, drop = FALSE]
        available <- !is.na(factor)
        projected[available] <- baseline[available] * factor[available]
        projected <- pmax(projected, 0)
      }
      projected[is.na(values[, ncol(values)]), ] <- NA_real_
      projected
    }
    # Apply the change and mask in one pass into a staged GeoTIFF.
    terra::app(c(inputs, template), project_block, filename = output, wopt = list(
      names = sprintf("m%02d", layers), datatype = "FLT4S", gdal = geotiff_options
    ))
    if (!file.rename(output, path)) stop("No es pot desar ", path)
    path
  }, ""), climate_variables)
}
