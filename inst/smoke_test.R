# Run from the project root, after inst/setup.R. Uses a temporary workspace.
source("R/hpc.R")
read_project_environment()
for (file in list.files("R", pattern = "[.]R$", full.names = TRUE)) source(file)
crops <- read_eu_crops(crop_workbook, crop_lookup)
stopifnot(identical(crops$Nom_sencer, c("Blat", "Blat de moro", "Ordi", "Colza")))

run_smoke_test <- function() {
  original <- setwd(tempdir())
  on.exit(setwd(original), add = TRUE)
  grid <- terra::rast(nrows = 2, ncols = 2, xmin = 3500000, xmax = 3520000,
                      ymin = 2000000, ymax = 2020000, crs = "EPSG:3035")
  grid <- terra::setValues(grid, c(1, 1, 1, NA))
  grid_file <- write_geotiff(grid, "grid.tif", "INT1U")

  # Tiny aligned categorical crop raster at 10 m, in the top-left of the analysis grid.
  tiny <- terra::rast(xmin = 3500000, xmax = 3510010, ymin = 2019980, ymax = 2020000,
                      resolution = 10, crs = "EPSG:3035")
  values <- integer(terra::ncell(tiny))
  values[c(1, 2, 3, 4, 1001, 1002, 1003, 2002)] <- c(211, 212, 213, 232, 216, 211, 216, 212)
  tiny <- terra::setValues(tiny, values)
  raw <- write_geotiff(tiny, "raw_crop.tif", "INT2U")
  area <- prepare_crop_areas(raw, grid_file, crop_lookup)
  area_raster <- terra::rast(area)
  stopifnot(identical(names(area_raster), paste0("class_", crop_lookup$code)), all(terra::units(area_raster) == "ha"))
  value <- terra::values(area_raster, mat = TRUE)
  stopifnot(abs(value[1, "class_211"] - 0.02) < 1e-8, all(is.na(value[4, ])))

  # The varying layers should average to 1.325 g/cm3 bulk density and 20% stones.
  soil_inputs <- basename(soil_paths())
  layer_values <- c(112.5, 142.5, rep(132.5, 3), 100, 250, rep(200, 3))
  geo_grid <- terra::project(grid, "EPSG:4326")
  write_geotiff(terra::setValues(geo_grid, 100), soil_inputs[1L])
  for (i in seq_along(layer_values)) {
    write_geotiff(terra::setValues(grid, layer_values[i]), soil_inputs[i + 1L])
  }
  soil <- prepare_soil(rev(soil_inputs), grid_file)
  soil_values <- terra::values(terra::rast(soil), mat = TRUE)
  stopifnot(identical(colnames(soil_values), c("depth_cm", "porosity", "stones_pct")),
            abs(soil_values[1, "depth_cm"] - 100) < 1e-6,
            abs(soil_values[1, "porosity"] - 0.5) < 1e-6,
            abs(soil_values[1, "stones_pct"] - 20) < 1e-6)

  fake_boku <- function(values, filename) {
    raster <- terra::rast(geo_grid, nlyrs = length(values))
    values <- matrix(rep(values, each = terra::ncell(raster)), ncol = length(values))
    write_geotiff(terra::setValues(raster, values), filename, "INT2S")
  }
  daily_tmin <- fake_boku(c(-400, rep(300, 365)), "tmin_2000.tif")
  extrema <- terra::rast(observed_daily_minima(daily_tmin, 2000L))
  stopifnot(terra::values(extrema)[1, 1] == -4, terra::values(extrema)[1, 2] == 3)
  boku_monthly <- c(fake_boku(rep(300, 12), "boku_2000.tif"),
                    fake_boku(rep(500, 12), "boku_2001.tif"))
  boku_normal <- prepare_boku_normal(boku_monthly, grid_file, "reference", "tmin")
  stopifnot(abs(terra::values(terra::rast(boku_normal))[1, 1] - 4) < 1e-6)
  tminabs_normal <- prepare_boku_normal(terra::sources(extrema)[1], grid_file, "reference", "tminabs")
  stopifnot(abs(terra::values(terra::rast(tminabs_normal))[1, 1] + 4) < 1e-6)

  fake_cmip_precip <- function(calendar, days) {
    lon <- ncdf4::ncdim_def("lon", "degrees_east", c(1.25, 1.5))
    lat <- ncdf4::ncdim_def("lat", "degrees_north", c(45, 45.25))
    time <- ncdf4::ncdim_def("time", "days since 2044-01-01", days, calendar = calendar)
    pr <- ncdf4::ncvar_def("pr", "kg m-2 s-1", list(lon, lat, time), prec = "double")
    path <- tempfile(fileext = ".nc")
    nc <- ncdf4::nc_create(path, pr)
    on.exit(ncdf4::nc_close(nc), add = TRUE)
    ncdf4::ncvar_put(nc, pr, array(1 / 86400, dim = c(2, 2, length(days))))
    path
  }
  no_leap <- fake_cmip_precip("365_day", 0:364)
  gregorian <- fake_cmip_precip("proleptic_gregorian", 0:365)
  missing_day <- fake_cmip_precip("365_day", (0:364)[-63L])
  monthly_no_leap <- annual_monthly_climate(no_leap, "pr", 2044L)
  monthly_gregorian <- annual_monthly_climate(gregorian, "pr", 2044L)
  stopifnot(identical(names(monthly_no_leap), paste0("ppt_", 204401:204412)),
            abs(terra::values(monthly_no_leap)[1, "ppt_204402"] - 28) < 1e-6,
            abs(terra::values(monthly_gregorian)[1, "ppt_204402"] - 29) < 1e-6)
  error <- tryCatch(annual_monthly_climate(missing_day, "pr", 2044L), error = conditionMessage)
  stopifnot(is.character(error), grepl("364 de 365 dies", error, fixed = TRUE))

  january_to_december <- c(3, 4, 6, 8, 12, 16, 18, 18, 15, 11, 7, 4)
  climate <- list(tmin = january_to_december, tmax = january_to_december + 13,
                  tminabs = january_to_december - 6, ppt = rep(48, 12), tmit = january_to_december + 7)
  monthly <- function(values) {
    raster <- terra::rast(grid, nlyrs = 12)
    raster <- terra::setValues(raster, matrix(rep(values, each = terra::ncell(grid)), ncol = 12))
    names(raster) <- sprintf("m%02d", 1:12)
    raster
  }
  normal <- c(monthly(climate$tmin), monthly(climate$tmin + 5))
  names(normal) <- paste0("tmin_", rep(c(2000, 2020), each = 12), sprintf("%02d", 1:12))
  stopifnot(terra::values(monthly_normal(normal, "tmin", 2000L))[1, 1] == 3,
            terra::values(monthly_normal(normal, "tmin", 2020L))[1, 1] == 8)

  # Match the column centers of NASA's global and NCSS inputs without interpolating values.
  cmip_grid <- terra::rast(xmin = -18, xmax = 38.25, ymin = 33, ymax = 74,
                           resolution = 0.25, crs = "OGC:CRS84")
  cmip_year <- function(year, delta) {
    raster <- terra::rast(cmip_grid, nlyrs = 12)
    x <- terra::xFromCol(raster, rep(seq_len(terra::ncol(raster)), terra::nrow(raster)))
    raster <- terra::setValues(raster, matrix(x + delta, nrow = terra::ncell(raster), ncol = 12))
    names(raster) <- sprintf("tmin_%d%02d", year, 1:12)
    raster
  }
  global <- terra::crop(cmip_year(2041, 0), terra::ext(-18, 38, 33, 74))
  ncss <- terra::shift(cmip_year(2042, 2), dx = -0.125)
  cmip_inputs <- c(write_geotiff(global, "cmip_global.tif"), write_geotiff(ncss, "cmip_ncss.tif"))
  cmip_normal <- monthly_normal(cmip_monthly_stack(cmip_inputs), "tmin", 2041:2042)
  stopifnot(terra::compareGeom(cmip_normal, global),
            all(terra::values(cmip_normal)[, 1L] == terra::values(global)[, 1L] + 1))

  make_climate <- function(climatology, period) {
    vapply(names(climatology), function(variable) {
      write_geotiff(monthly(climatology[[variable]]), file.path(period, paste0(variable, ".tif")))
    }, "")
  }
  past_climate <- make_climate(climate, "present")
  model_climate <- make_climate(climate, "model")
  future_climate <- climate
  future_climate[c("tmin", "tmax", "tminabs", "tmit")] <-
    lapply(climate[c("tmin", "tmax", "tminabs", "tmit")], `+`, 2)
  future_climate$ppt <- climate$ppt / 2
  future_climate <- make_climate(future_climate, "future")
  r <- prepare_projection(past_climate, model_climate, future_climate, grid_file, "test", "ssp245-2050")
  stopifnot(terra::values(terra::rast(r[["ppt"]]))[1, 1] == 24,
            terra::values(terra::rast(r[["tmin"]]))[1, 1] == 5)
  past <- calculate_crop_results(past_climate, grid_file, soil, area, crops, crop_lookup, "present", "observed")
  future <- calculate_crop_results(r, grid_file, soil, area, crops, crop_lookup, "ssp245-2050", "test")
  crop_names <- c("wheat", "maize", "barley", "rapeseed")
  suitability <- crop_geofile_path("crop_suitability", crop_names, "present", "observed")
  wheat_nbr <- crop_geofile_path("crop_nbr", c("class_211", "class_212", "blat"), "present", "observed")
  water <- terra::values(terra::rast(wheat_nbr))
  wheat <- terra::rast(suitability[1L])
  stopifnot(
    setequal(past[dirname(past) == dirname(suitability[1L])], suitability),
    all(wheat_nbr %in% past),
    identical(names(wheat), "crop_suitability"),
    all(!is.na(terra::values(wheat)[1:2, 1L])),
    all(is.na(terra::values(wheat)[3:4, 1L])),
    is.na(water[2, 1]), all(water[1:2, 2] == water[1:2, 3]),
    terra::has.colors(wheat)
  )
  legend_path <- write_climate_classification_legend()
  legend <- utils::read.csv(legend_path, fileEncoding = "UTF-8")
  classifications <- c("winter_type", "summer_type", "humid_regime")
  occupied <- rowSums(value, na.rm = TRUE) > 0
  for (paths in list(past, future)) {
    classes <- terra::rast(tail(paths, length(classifications)))
    codes <- terra::values(classes)
    stopifnot(terra::compareGeom(classes, grid), identical(names(classes), classifications),
              all(terra::datatype(classes) == "INT1U"), all(is.na(codes[!occupied, ])))
    for (variable in classifications) {
      stopifnot(all(codes[occupied, variable] %in% legend$code[legend$variable == variable]))
    }
  }
  results <- summarise_crop_results(area, past, future, crop_lookup, "ssp245-2050", "test")
  stopifnot(
    nrow(results) == 4L,
    setequal(results$crop, c("blat", "blat_de_moro", "ordi", "colza")),
    all(results$area_ha > 0),
    abs(results$area_ha[results$crop == "blat"] - 0.04) < 1e-8
  )
  stopifnot(all(file.exists(write_summary_tables(list(results)))))

  write_crop_layer <- function(template, cells, values, path, datatype) {
    result <- rep(NA_real_, terra::ncell(template))
    result[cells] <- values
    write_geotiff(terra::setValues(template, result), path, datatype)
  }
  # Force a 2 -> 3 transition and verify the hectare and volume accounting.
  force_wheat_transition <- function(period, member, suitability_class, water) {
    write_crop_layer(grid, 1, suitability_class, crop_geofile_path("crop_suitability", "wheat", period, member), "INT1U")
    paths <- crop_geofile_path("crop_nbr", c("class_211", "class_212"), period, member)
    for (path in paths) write_crop_layer(grid, 1, water, path, "FLT4S")
  }
  force_wheat_transition("present", "observed", 2, 400)
  force_wheat_transition("ssp245-2050", "test", 3, 600)
  result <- summarise_crop_results(area, rev(past), rev(future), crop_lookup, "ssp245-2050", "test")
  wheat <- result[result$crop == "blat", ]
  stopifnot(abs(wheat$new_irrigation_ha - 0.03) < 1e-8, abs(wheat$new_irrigation_nbr_m3 - 18) < 1e-5)
  test_ensemble_geofiles(grid, legend_path)
  message("Proves de graella, cultius, sòl, clima, viabilitat, NBR, resums i ràsters d'ensemble superades.")
}

test_ensemble_geofiles <- function(grid, climate_legend) {
  votes <- rbind(c(1, 2, 2, 3, 3), c(3, 3, 2, 2, 3), rep(1, 5), rep(NA, 5))
  nbr <- rbind(c(10, 20, 30, 40, 50), c(100, NA, 40, NA, NA), c(NA, 10, NA, 20, 30), rep(NA, 5))
  durum_nbr <- nbr
  durum_nbr[2, ] <- c(NA, 80, 40, 60, 120)
  combined_nbr <- nbr
  combined_nbr[is.na(combined_nbr)] <- durum_nbr[is.na(combined_nbr)]
  scenario <- "ssp585-2100"
  lookup <- crop_lookup[crop_lookup$crop == "blat", ]
  classifications <- c("winter_type", "summer_type", "humid_regime")
  files <- lapply(seq_along(cmip_models), function(i) {
    model <- cmip_models[i]
    paths <- c(
      crop_geofile_path("crop_suitability", "wheat", scenario, model),
      crop_geofile_path("crop_nbr", c("class_211", "class_212", "blat"), scenario, model),
      file.path(climate_classification_dir, paste0(classifications, "_", scenario, "_", model, ".tif"))
    )
    values <- list(votes[, i], nbr[, i], durum_nbr[, i], combined_nbr[, i], votes[, i], votes[, i], votes[, i])
    vapply(seq_along(paths), function(j) write_geotiff(terra::setValues(grid, values[[j]]), paths[j]), "")
  })
  legend_path <- write_ensemble_raster_legend(climate_legend)
  paths <- write_ensemble_geofiles(lapply(rev(files), rev), scenario, cmip_models, lookup, legend_path)
  stopifnot(length(paths) == 11L, all(file.exists(paths)), all(startsWith(paths, "results/average_geofiles/")))
  modal <- terra::rast(paths[1L])
  agreement <- terra::values(terra::rast(paths[2L]))
  stopifnot(terra::compareGeom(modal, grid), terra::datatype(modal) == "INT1U",
            all(terra::values(modal)[1:3, 1L] == c(4, 3, 1)), is.na(terra::values(modal)[4, 1L]),
            all(agreement[1, ] == c(40, 5, 20, 40, 40, 80)),
            all(agreement[2, ] == c(60, 5, 0, 40, 60, 100)),
            all(is.na(agreement[4, ])), terra::has.colors(modal))
  water <- terra::values(terra::rast(paths[3L]))
  stopifnot(all(water[1, ] == c(30, 5, 45, 2)), all(water[2, ] == c(70, 2, 100, 1)),
            water[3, "nbr_mean"] == 20, water[3, "n_models_class_3"] == 0,
            is.na(water[3, "nbr_mean_class_3"]), all(is.na(water[4, ])))
  wheat_water <- terra::values(terra::rast(paths[basename(paths) == paste0("blat_", scenario, ".tif")]))
  stopifnot(
    identical(basename(paths[1:2]), paste0("wheat_", scenario, c("_modal.tif", "_agreement.tif"))),
    all(wheat_water[2L, ] == c(80, 5, 100, 3)), all(is.na(wheat_water[4L, ]))
  )
  legend <- utils::read.csv(legend_path, fileEncoding = "UTF-8")
  climate_outputs <- tail(paths, 2L * length(classifications))
  for (i in seq_along(classifications)) {
    classes <- legend[legend$variable == classifications[i], ]
    modal <- terra::values(terra::rast(climate_outputs[2L * i - 1L]))[, 1L]
    agreement <- terra::values(terra::rast(climate_outputs[2L * i]))
    stopifnot(all(modal[1:3] == c(classes$code[classes$key == "empat"], 3, 1)), is.na(modal[4]),
              identical(colnames(agreement), c("pct_modal", "n_models", paste0("pct_", classes$key[classes$key != "empat"]))),
              sum(agreement[1, -(1:2)]) == 100, all(is.na(agreement[4, ])))
  }
}

run_smoke_test()
