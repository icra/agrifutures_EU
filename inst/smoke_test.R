# Run from the project root, after inst/setup.R. Uses a temporary workspace.
for (file in list.files("R", pattern = "[.]R$", full.names = TRUE)) source(file)
read_project_environment()
crops <- read_eu_crops("data/cultius_Climes_Kc.xlsx", crop_lookup)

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
  values[c(1, 2, 3, 4, 1001, 1002, 1003)] <- c(211, 212, 213, 232, 216, 211, 216)
  tiny <- terra::setValues(tiny, values)
  raw <- write_geotiff(tiny, "raw_crop.tif", "INT2U")
  area <- prepare_crop_areas(raw, grid_file, crop_lookup)
  area_raster <- terra::rast(area)
  stopifnot(identical(names(area_raster), paste0("class_", crop_lookup$code)), all(terra::units(area_raster) == "ha"))
  value <- terra::values(area_raster, mat = TRUE)
  stopifnot(abs(value[1, "class_211"] - 0.02) < 1e-8, all(is.na(value[4, ])))

  # Soil fixture with bulk density 1.325 g/cm3 and 20% stones.
  properties <- c(bdod = 132.5, cfvo = 200)
  layers <- c("0-5cm", "5-15cm", "15-30cm", "30-60cm", "60-100cm")
  layers_to_write <- unlist(lapply(names(properties), function(property) {
    setNames(rep(properties[[property]], length(layers)), paste(property, layers, sep = "_"))
  }))
  geo_grid <- terra::project(grid, "EPSG:4326")
  depth <- write_geotiff(terra::setValues(geo_grid, 100), "depth.tif")
  soil_tiles <- vapply(names(layers_to_write), function(layer) {
    write_geotiff(terra::setValues(grid, layers_to_write[[layer]]), paste0(layer, ".tif"))
  }, "")
  soil <- prepare_soil(c(depth = depth, soil_tiles), grid_file)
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
  normal_file <- write_geotiff(normal, "monthly_normals.tif")
  stopifnot(terra::values(monthly_normal(normal_file, "tmin", 2000L))[1, 1] == 3,
            terra::values(monthly_normal(normal_file, "tmin", 2020L))[1, 1] == 8)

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
  results <- summarise_crop_results(area, past, future, crop_lookup, "ssp245-2050", "test")
  stopifnot(
    nrow(results) == 4L,
    setequal(results$crop, c("blat", "blat_de_moro", "ordi", "colza")),
    all(results$area_ha > 0),
    abs(results$area_ha[results$crop == "blat"] - 0.03) < 1e-8
  )
  stopifnot(all(file.exists(write_summary_tables(list(results)))))

  write_crop_layer <- function(template, cells, values, path, datatype) {
    result <- rep(NA_real_, terra::ncell(template))
    result[cells] <- values
    write_geotiff(terra::setValues(template, result), path, datatype)
  }
  # Force a 2 -> 3 transition and verify the hectare and volume accounting.
  past[1:2] <- c(write_crop_layer(grid, 1, 2, "past_suit.tif", "INT1U"),
                 write_crop_layer(grid, 1, 400, "past_nbr.tif", "FLT4S"))
  future[1:2] <- c(write_crop_layer(grid, 1, 3, "future_suit.tif", "INT1U"),
                   write_crop_layer(grid, 1, 600, "future_nbr.tif", "FLT4S"))
  result <- summarise_crop_results(area, past, future, crop_lookup, "ssp245-2050", "test")
  wheat <- result[result$crop == "blat", ]
  stopifnot(wheat$new_irrigation_ha >= 0.0199999, wheat$new_irrigation_nbr_m3 >= 11.999)
  message("Proves de graella, cultius, sòl, clima, viabilitat, NBR i resums superades.")
}

run_smoke_test()
