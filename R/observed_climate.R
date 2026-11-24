observed_annual_files <- function() {
  years <- sort(union(reference_years, present_years))
  variables <- c(tmin = "Tmin", tmax = "Tmax", tmit = "Tavg", ppt = "Prcp", tminabs = "Tmin")
  jobs <- expand.grid(year = years, variable = names(variables), stringsAsFactors = FALSE)
  product <- ifelse(jobs$variable == "tminabs", "DailyDataRasters", "MonthlyDataRasters")
  aggregate <- ifelse(jobs$variable == "tminabs", "",
                      ifelse(jobs$variable == "ppt", "MonthlySum", "MonthlyAvg"))
  climate_variable <- unname(variables[jobs$variable])
  name <- sprintf("Downscaled%s%d%s_cogeo.tif", climate_variable, jobs$year, aggregate)
  jobs$key <- paste(product, tolower(climate_variable), name, sep = "/")
  jobs$path <- file.path("data/climate/raw/boku", jobs$key)
  jobs
}

observed_normal_jobs <- function() {
  periods <- list(reference = reference_years, present = present_years)
  unlist(lapply(names(periods), function(period) {
    lapply(climate_variables, function(variable) {
      list(period = period, years = periods[[period]], variable = variable)
    })
  }), recursive = FALSE)
}

observed_normal_files <- function(job, raw, annual_minima) {
  if (job$variable == "tminabs") {
    names <- sprintf("tminabs_%d.tif", job$years)
    return(annual_minima[match(names, basename(annual_minima))])
  }
  available <- raw[raw$variable == job$variable, ]
  available$path[match(job$years, available$year)]
}

boku_window <- function(raster) {
  if (!terra::is.lonlat(raster)) stop("S'esperava un ràster BOKU en coordenades geogràfiques.")
  bounds <- terra::intersect(terra::ext(raster), terra::ext(-18, 38, 33, 74))
  terra::window(raster) <- bounds
  raster
}
observed_minima_paths <- function(year) {
  stem <- file.path("data/climate/monthly/boku", sprintf("tminabs_%d", year))
  c(raster = paste0(stem, ".tif"), provenance = paste0(stem, ".csv"))
}

observed_daily_minima <- function(path, year) {
  configure_terra_worker()
  daily <- terra::rast(path)
  dates <- seq(as.Date(sprintf("%d-01-01", year)), as.Date(sprintf("%d-12-31", year)), by = "day")
  if (terra::nlyr(daily) != length(dates)) stop("Nombre de dies inesperat: ", path)
  # The archive stores one band per day in order. Use a virtual window to avoid a full daily copy.
  daily <- boku_window(daily)
  month <- as.integer(format(dates, "%m"))
  minimum <- terra::tapp(daily, month, "min") / 100
  names(minimum) <- sprintf("m%02d", 1:12)
  write_geotiff(minimum, observed_minima_paths(year)[["raster"]])
}

prepare_boku_normal <- function(paths, grid, period, variable) {
  configure_terra_worker()
  sources <- lapply(unname(paths), terra::rast)
  if (!length(sources) || any(vapply(sources, terra::nlyr, numeric(1)) != 12)) {
    stop("Cal un GeoTIFF de 12 mesos per cada any de ", period, " / ", variable)
  }
  monthly <- boku_window(do.call(c, sources))
  normal <- terra::tapp(monthly, rep(1:12, length(paths)), "mean")
  # BOKU stores both temperature and precipitation in hundredths. Annual extremes are already decoded.
  if (variable != "tminabs") normal <- normal / 100
  template <- terra::rast(grid)
  aligned <- terra::project(normal, template, method = "bilinear")
  names(aligned) <- sprintf("m%02d", 1:12)
  write_geotiff(terra::mask(aligned, template), file.path("data/climate", period, paste0(variable, ".tif")))
}
observed_paths_for_period <- function(paths, period) {
  result <- unlist(paths, use.names = FALSE)
  result <- result[basename(dirname(result)) == period]
  variables <- tools::file_path_sans_ext(basename(result))
  if (anyDuplicated(variables) || !setequal(variables, climate_variables)) {
    stop("Climatologia observada incompleta: ", period)
  }
  setNames(result[match(climate_variables, variables)], climate_variables)
}
