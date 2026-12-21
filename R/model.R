read_eu_crops <- function(workbook, lookup) {
  profile_names <- unique(lookup$source_name)
  crops <- agrifutures::read_crops_table(workbook, rows = length(profile_names) + 1L, lan = "cat")
  rows <- match(profile_names, crops$Nom_sencer)
  if (anyNA(rows) || anyDuplicated(crops$Nom_sencer)) {
    stop("La taula de perfils fusionats ha de contenir una fila per a cada cultiu configurat.")
  }
  crops[rows, ]
}

crop_output_layout <- function(lookup) {
  groups <- split(seq_len(nrow(lookup)), factor(lookup$raster_name, levels = unique(lookup$raster_name)))
  combined <- which(lengths(groups) > 1L)
  representatives <- vapply(groups[combined], `[`, integer(1L), 1L)
  list(groups = groups, combined = combined, nbr = c(paste0("class_", lookup$code), lookup$crop[representatives]))
}

crop_geofile_path <- function(directory, crop, scenario, model) {
  file.path("results/geofiles", directory, paste0(crop, "_", scenario, "_", model, ".tif"))
}

crop_suitability_colors <- function(include_tie = FALSE) {
  colors <- data.frame(value = 1:4, red = c(139, 81, 0, 128),
                       green = c(0, 184, 255, 128), blue = c(0, 106, 255, 128), alpha = 255)
  colors[seq_len(3L + include_tie), ]
}

model_row_blocks <- function(raster) {
  rows_per_block <- max(1L, 100000L %/% terra::ncol(raster))
  starts <- seq.int(1L, terra::nrow(raster), by = rows_per_block)
  data.frame(row = starts, nrows = pmin(rows_per_block, terra::nrow(raster) - starts + 1L))
}

climate_classification_levels <- function(language) {
  list(
    winter_type = agrifutures::get_winter_types(language),
    summer_type = agrifutures::get_summer_types(language),
    humid_regime = agrifutures::get_humid_regimes(language)
  )
}

classify_crop_cells <- function(crop, winter, summer, humidity) {
  keys <- agrifutures::get_suitabilities("cat")
  classes <- agrifutures::get_crop_suitability(
    paste("winter", winter), paste("summer", summer), paste("humid", humidity), crop, keys
  )
  match(classes, unname(keys[c("not suitable", "suitable", "suitable with irrigation")]))
}

calculate_crop_block <- function(area, soil, climate, occupied, latitude, crops, layout, class_levels) {
  nbr_columns <- length(layout$groups) + seq_along(layout$nbr)
  class_columns <- length(layout$groups) + length(layout$nbr) + seq_along(class_levels)
  result <- matrix(NA_real_, nrow = nrow(area), ncol = max(class_columns))
  if (!length(occupied)) return(result)
  # AgriFutures' climate classification uses matrix row operations that require at least two rows.
  model_rows <- rep_len(seq_along(occupied), max(2L, length(occupied)))
  clim <- lapply(climate, function(values) {
    values <- as.data.frame(values[model_rows, , drop = FALSE])
    names(values) <- sprintf("m%02d", 1:12)
    tidytable::as_tidytable(values)
  })
  soil <- soil[model_rows, , drop = FALSE]
  summer_names <- class_levels$summer_type
  winter <- agrifutures::calc_winter_type(
    agrifutures::calc_winter_type_temps(clim$tmin, clim$tmax, clim$tminabs),
    class_levels$winter_type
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
    humid_regimes = class_levels$humid_regime
  )
  # The classifier drops unused factor levels in each block. Match labels to the full legend.
  classes <- lapply(list(winter_type = winter$winter_type, summer_type = summer$summer_type,
                         humid_regime = humid$humid_regime), function(values) {
    as.character(values[seq_along(occupied)])
  })
  result[occupied, class_columns] <- do.call(cbind, Map(match, classes, class_levels))
  pef <- agrifutures::calc_effective_ppt(clim$ppt)
  valid <- complete.cases(classes)

  for (i in seq_along(layout$groups)) {
    strata <- layout$groups[[i]]
    occupied_strata <- area[occupied, strata, drop = FALSE] > 0
    selected <- which(valid & rowSums(occupied_strata, na.rm = TRUE) > 0L)
    if (!length(selected)) next
    result[occupied[selected], i] <- classify_crop_cells(
      crops[i, ], classes$winter_type[selected], classes$summer_type[selected], classes$humid_regime[selected]
    )
    nbr <- agrifutures::calc_nbr(
      crops[i, ], etp[selected, , drop = FALSE], pef[selected, , drop = FALSE],
      clim$ppt[selected, , drop = FALSE], soil[selected, "depth_cm"],
      dif_theta = soil[selected, "porosity"], stony_rate = soil[selected, "stones_pct"],
      p_taw = grep("^soil p \\(", names(crops), value = TRUE)
    )
    for (j in seq_along(strata)) {
      cells <- which(occupied_strata[selected, j])
      result[occupied[selected[cells]], nbr_columns[strata[j]]] <- nbr[cells]
    }
    combined <- match(i, layout$combined)
    if (!is.na(combined)) result[occupied[selected], nbr_columns[ncol(area) + combined]] <- nbr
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
  class_levels <- climate_classification_levels("cat")

  layout <- crop_output_layout(lookup)
  suitability_names <- names(layout$groups)
  class_names <- paste0(names(class_levels), "_", scenario, "_", model, ".tif")
  paths <- c(
    crop_geofile_path("crop_suitability", suitability_names, scenario, model),
    crop_geofile_path("crop_nbr", layout$nbr, scenario, model),
    file.path(climate_classification_dir, class_names)
  )
  bands <- c(rep("crop_suitability", length(suitability_names)), rep("layer", length(layout$nbr)), names(class_levels))
  datatypes <- ifelse(bands == "layer", "FLT4S", "INT1U")
  for (directory in unique(dirname(paths))) dir.create(directory, recursive = TRUE, showWarnings = FALSE)
  temporary <- vapply(dirname(paths), function(directory) tempfile(tmpdir = directory, fileext = ".tif"), "")
  writers <- lapply(bands, function(band) {
    raster <- terra::rast(template)
    names(raster) <- band
    if (band == "crop_suitability") terra::coltab(raster) <- crop_suitability_colors()
    raster
  })
  open_writers <- logical(length(writers))
  on.exit({
    for (i in which(open_writers)) try(terra::writeStop(writers[[i]]), silent = TRUE)
    unlink(temporary)
  }, add = TRUE, after = FALSE)
  for (i in seq_along(writers)) {
    options <- list(datatype = datatypes[i], gdal = c("COMPRESS=DEFLATE", "TILED=YES"))
    if (bands[i] == "crop_suitability") options$NAflag <- 255
    terra::writeStart(writers[[i]], temporary[i], overwrite = TRUE, wopt = options)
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
    result <- calculate_crop_block(area_values, soil_values, climate_values, relevant, latitude, crops, layout,
                                   class_levels)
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
  stratum_files <- function(files, period, member) {
    paths <- cbind(
      crop_geofile_path("crop_suitability", lookup$raster_name, period, member),
      crop_geofile_path("crop_nbr", paste0("class_", lookup$code), period, member)
    )
    if (!all(paths %in% files)) stop("Falten ràsters per als totals de ", period, " ", member)
    paths
  }
  present <- stratum_files(present_files, "present", "observed")
  future <- stratum_files(future_files, scenario, model)
  rows <- lapply(seq_len(nrow(lookup)), function(i) {
    area <- crop_area[[paste0("class_", lookup$code[i])]]
    summarise_crop_stratum(area, present[i, ], future[i, ], lookup$crop[i], scenario, model)
  })
  totals <- aggregate(. ~ crop + model + scenario, do.call(rbind, rows), sum)
  totals$unassessed_ha <- totals$area_ha - totals$area_assessed_ha
  totals$nbr_change_hm3 <- (totals$future_nbr_m3 - totals$baseline_nbr_m3) / 1e6
  totals$nbr_change_retained_m3_ha <- with(
    totals, ifelse(retained_irrigation_ha > 0, retained_irrigation_nbr_change_m3 / retained_irrigation_ha, NA_real_)
  )
  totals
}
