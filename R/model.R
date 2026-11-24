read_eu_crops <- function(workbook, lookup) {
  crops <- agrifutures::read_crops_table(workbook, rows = 153, lan = "cat")
  rows <- match(lookup$agrifutures_id, crops$id_cultiu)
  if (anyNA(rows) || !identical(as.character(crops$Nom_sencer[rows]), lookup$source_name)) {
    stop("Les files de la taula AgriFutures no coincideixen amb els cultius configurats.")
  }
  crops[rows, ]
}

model_row_blocks <- function(raster) {
  rows_per_block <- max(1L, 100000L %/% terra::ncol(raster))
  starts <- seq.int(1L, terra::nrow(raster), by = rows_per_block)
  data.frame(row = starts, nrows = pmin(rows_per_block, terra::nrow(raster) - starts + 1L))
}

calculate_crop_block <- function(area, soil, climate, occupied, latitude, crops, lookup) {
  result <- matrix(NA_real_, nrow = nrow(area), ncol = 2L * nrow(lookup))
  if (!length(occupied)) return(result)
  # AgriFutures' climate classification uses matrix row operations that require at least two rows.
  model_rows <- rep_len(seq_along(occupied), max(2L, length(occupied)))
  clim <- lapply(climate, function(values) {
    values <- as.data.frame(values[model_rows, , drop = FALSE])
    names(values) <- sprintf("m%02d", 1:12)
    tidytable::as_tidytable(values)
  })
  soil <- soil[model_rows, , drop = FALSE]
  summer_names <- agrifutures::get_summer_types("cat")
  winter <- agrifutures::calc_winter_type(
    agrifutures::calc_winter_type_temps(clim$tmin, clim$tmax, clim$tminabs),
    agrifutures::get_winter_types("cat")
  )
  summer <- agrifutures::calc_summer_type(
    agrifutures::calc_summer_type_temps(clim$tmin, clim$tmax, clim$tminabs), summer_names
  )
  etp <- agrifutures::calc_etp0(clim$tmax, clim$tmin)
  etp_year <- agrifutures::get_total_year(etp)
  max_taw <- agrifutures::calc_max_taw(
    prof_sol = soil[, "depth_cm"], dif_theta = soil[, "porosity"],
    pedreg_sol = soil[, "stones_pct"], crad_25000 = rep(NA_real_, nrow(soil))
  )
  soil_water <- agrifutures::calc_soil_water(clim$ppt, etp, max_taw)
  humid <- agrifutures::calc_humid_regimes(
    latitude = latitude[model_rows], tmax = clim$tmax, prec = clim$ppt, summer_type = summer,
    summer_names = summer_names, etp = etp, etp_year = etp_year,
    month_humidity = agrifutures::calc_month_humidity(clim$ppt, etp, soil_water),
    humid_idx = agrifutures::calc_humidity_index(clim$ppt, etp_year),
    rainwash = agrifutures::calc_rainwash_index(clim$ppt, etp),
    humid_regimes = agrifutures::get_humid_regimes("cat")
  )
  pef <- agrifutures::calc_effective_ppt(clim$ppt)
  keys <- agrifutures::get_suitabilities("cat")
  labels <- unname(keys[c("not suitable", "suitable", "suitable with irrigation")])
  valid <- complete.cases(winter$winter_type, summer$summer_type, humid$humid_regime)[seq_along(occupied)]

  for (i in seq_len(nrow(lookup))) {
    selected <- which(valid & area[occupied, i] > 0)
    if (!length(selected)) next
    suitability <- agrifutures::get_crop_suitability(
      paste("winter", as.character(winter$winter_type[selected])),
      paste("summer", as.character(summer$summer_type[selected])),
      paste("humid", as.character(humid$humid_regime[selected])), crops[i, ], keys
    )
    nbr <- agrifutures::calc_nbr(
      crops[i, ], etp[selected, , drop = FALSE], pef[selected, , drop = FALSE],
      clim$ppt[selected, , drop = FALSE], soil[selected, "depth_cm"],
      dif_theta = soil[selected, "porosity"], stony_rate = soil[selected, "stones_pct"],
      p_taw = grep("^soil p \\(", names(crops), value = TRUE)
    )
    result[occupied[selected], 2L * i - 1L] <- match(suitability, labels)
    result[occupied[selected], 2L * i] <- nbr
  }
  result
}

calculate_crop_results <- function(climate_files, grid, soil_file, crop_area_file, crops, lookup, scenario, model) {
  configure_terra_worker()
  variables <- setNames(climate_files, tools::file_path_sans_ext(basename(climate_files)))
  if (anyDuplicated(names(variables)) || !setequal(names(variables), climate_variables)) {
    stop("Falten els ràsters mensuals requerits pel model.")
  }
  template <- terra::rast(grid)
  area <- terra::rast(crop_area_file)[[paste0("class_", lookup$code)]]
  soil_columns <- c("depth_cm", "porosity", "stones_pct")
  soil <- terra::rast(soil_file)[[soil_columns]]
  climate <- terra::rast(unname(variables[climate_variables]))
  if (terra::nlyr(climate) != 12L * length(climate_variables)) stop("Calen 12 capes per variable climàtica.")
  input <- c(template, area, soil, climate)
  area_columns <- 1L + seq_len(terra::nlyr(area))
  soil_indexes <- tail(area_columns, 1L) + seq_along(soil_columns)
  climate_indexes <- split(tail(soil_indexes, 1L) + seq_len(terra::nlyr(climate)),
                           rep(climate_variables, each = 12L))
  blocks <- model_row_blocks(template)

  sink_dirs <- file.path("results/geofiles", c("crop_suitability", "crop_nbr"))
  for (directory in sink_dirs) dir.create(directory, recursive = TRUE, showWarnings = FALSE)
  names <- paste0("class_", lookup$code, "_", scenario, "_", model, ".tif")
  paths <- as.vector(outer(sink_dirs, names, file.path))
  temporary <- vapply(dirname(paths), function(directory) tempfile(tmpdir = directory, fileext = ".tif"), "")
  writers <- lapply(paths, function(path) terra::rast(template))
  open_writers <- logical(length(writers))
  on.exit({
    for (i in which(open_writers)) try(terra::writeStop(writers[[i]]), silent = TRUE)
    unlink(temporary)
  }, add = TRUE, after = FALSE)
  for (i in seq_along(writers)) {
    datatype <- if (i %% 2L) "INT1U" else "FLT4S"
    terra::writeStart(writers[[i]], temporary[i], overwrite = TRUE, datatype = datatype,
                      gdal = c("COMPRESS=DEFLATE", "TILED=YES"))
    open_writers[i] <- TRUE
  }
  terra::readStart(input)
  on.exit(terra::readStop(input), add = TRUE)
  has_complete <- FALSE
  for (b in seq_len(nrow(blocks))) {
    row <- blocks$row[b]
    nrows <- blocks$nrows[b]
    values <- terra::readValues(input, row = row, nrows = nrows, mat = TRUE)
    area_values <- values[, area_columns, drop = FALSE]
    relevant <- which(!is.na(values[, 1]) & rowSums(area_values, na.rm = TRUE) > 0)
    relevant <- relevant[complete.cases(values[relevant, c(soil_indexes, unlist(climate_indexes)), drop = FALSE])]
    latitude <- numeric()
    if (length(relevant)) {
      cells <- (row - 1) * terra::ncol(template) + relevant
      centres <- terra::vect(terra::xyFromCell(template, cells), crs = terra::crs(template))
      latitude <- terra::crds(terra::project(centres, "EPSG:4326"))[, 2]
      has_complete <- TRUE
    }
    soil_values <- values[relevant, soil_indexes, drop = FALSE]
    colnames(soil_values) <- soil_columns
    climate_values <- lapply(climate_indexes, function(index) values[relevant, index, drop = FALSE])
    result <- calculate_crop_block(area_values, soil_values, climate_values, relevant, latitude, crops, lookup)
    for (i in seq_along(writers)) terra::writeValues(writers[[i]], result[, i], row, nrows)
  }
  if (!has_complete) stop("Cap cel·la conreada disposa de clima i sòl complets.")
  for (i in seq_along(writers)) {
    terra::writeStop(writers[[i]])
    open_writers[i] <- FALSE
    if (!file.rename(temporary[i], paths[i])) stop("No es pot desar ", paths[i])
  }
  paths
}

summarise_crop_stratum <- function(area, present, future, crop, scenario, model) {
  rasters <- c(area, terra::rast(c(present, future)))
  terra::readStart(rasters)
  on.exit(terra::readStop(rasters), add = TRUE)
  blocks <- model_row_blocks(rasters)
  totals <- NULL
  for (b in seq_len(nrow(blocks))) {
    v <- terra::readValues(rasters, row = blocks$row[b], nrows = blocks$nrows[b], mat = TRUE)
    area <- v[, 1]
    past_class <- v[, 2]
    past_nbr <- v[, 3]
    future_class <- v[, 4]
    future_nbr <- v[, 5]
    complete <- !is.na(area) & area > 0 & complete.cases(past_class, future_class, past_nbr, future_nbr)
    new_irrig <- complete & past_class == 2L & future_class == 3L
    current_irrig <- complete & past_class == 3L
    retained <- current_irrig & future_class == 3L
    need_change <- retained & is.finite(past_nbr) & is.finite(future_nbr)
    metrics <- c(
      area_ha = sum(area, na.rm = TRUE),
      area_assessed_ha = sum(area[complete]),
      rainfed_viable_ha = sum(area[complete & future_class == 2L]),
      irrigation_viable_ha = sum(area[complete & future_class == 3L]),
      unsuitable_ha = sum(area[complete & future_class == 1L]),
      retained_viable_ha = sum(area[complete & past_class %in% 2:3 & future_class %in% 2:3]),
      new_irrigation_ha = sum(area[new_irrig]),
      baseline_unsuitable_ha = sum(area[complete & past_class == 1L]),
      retained_irrigation_ha = sum(area[need_change]),
      retained_irrigation_nbr_change_m3 = sum(area[need_change] * (future_nbr[need_change] - past_nbr[need_change])),
      new_irrigation_nbr_m3 = sum(area[new_irrig] * future_nbr[new_irrig]),
      baseline_nbr_m3 = sum(area[current_irrig] * past_nbr[current_irrig]),
      future_nbr_m3 = sum(area[complete & future_class == 3L] * future_nbr[complete & future_class == 3L])
    )
    totals <- if (is.null(totals)) metrics else totals + metrics
  }
  data.frame(crop, model, scenario, as.list(totals))
}

summarise_crop_results <- function(crop_area_file, present_files, future_files, lookup, scenario, model) {
  crop_area <- terra::rast(crop_area_file)
  rows <- lapply(seq_len(nrow(lookup)), function(i) {
    selected <- c(2L * i - 1L, 2L * i)
    area <- crop_area[[paste0("class_", lookup$code[i])]]
    summarise_crop_stratum(area, present_files[selected], future_files[selected], lookup$crop[i], scenario, model)
  })
  totals <- aggregate(. ~ crop + model + scenario, do.call(rbind, rows), sum)
  totals$unassessed_ha <- totals$area_ha - totals$area_assessed_ha
  totals$nbr_change_hm3 <- (totals$future_nbr_m3 - totals$baseline_nbr_m3) / 1e6
  totals$nbr_change_retained_m3_ha <- with(
    totals, ifelse(retained_irrigation_ha > 0, retained_irrigation_nbr_change_m3 / retained_irrigation_ha, NA_real_)
  )
  totals
}
