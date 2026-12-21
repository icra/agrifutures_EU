ensemble_geofiles_dir <- "results/average_geofiles"

write_ensemble_raster_legend <- function(climate_legend) {
  climate <- utils::read.csv(climate_legend, fileEncoding = "UTF-8")
  crop <- data.frame(
    variable = "crop_suitability", code = 1:3,
    key = c("no_viable", "viable_seca", "viable_amb_reg"),
    label_ca = c("No viable", "Viable en secà", "Viable amb reg"),
    label_en = c("Not suitable", "Suitable rainfed", "Suitable with irrigation")
  )
  legend <- rbind(crop, climate)
  ties <- data.frame(variable = unique(legend$variable), code = NA_integer_, key = "empat",
                     label_ca = "Empat", label_en = "Tie")
  ties$code <- vapply(ties$variable, function(variable) {
    max(legend$code[legend$variable == variable]) + 1L
  }, integer(1L))
  dir.create(ensemble_geofiles_dir, recursive = TRUE, showWarnings = FALSE)
  path <- file.path(ensemble_geofiles_dir, "legend.csv")
  utils::write.csv(rbind(legend, ties), path, row.names = FALSE, fileEncoding = "UTF-8")
  path
}

ensemble_class_block <- function(values, codes, tie_code, viable_columns) {
  n_models <- rowSums(!is.na(values))
  available <- n_models > 0L
  modal <- rep(NA_integer_, nrow(values))
  agreement <- matrix(NA_real_, nrow = nrow(values),
                      ncol = 2L + length(codes) + as.integer(length(viable_columns) > 0L))
  if (!any(available)) return(list(modal, agreement))

  votes <- values[available, , drop = FALSE]
  if (any(!is.na(votes) & !votes %in% codes)) stop("Codi de classificació fora de la llegenda.")
  counts <- do.call(cbind, lapply(codes, function(code) rowSums(votes == code, na.rm = TRUE)))
  winners <- max.col(counts, ties.method = "first")
  max_votes <- counts[cbind(seq_along(winners), winners)]
  tied <- rowSums(counts == max_votes) > 1L
  modal[available] <- ifelse(tied, tie_code, codes[winners])
  totals <- n_models[available]
  percentages <- 100 * counts / totals
  if (length(viable_columns)) {
    percentages <- cbind(percentages, rowSums(percentages[, viable_columns, drop = FALSE]))
  }
  agreement[available, ] <- cbind(100 * max_votes / totals, totals, percentages)
  list(modal, agreement)
}

ensemble_nbr_block <- function(values, models) {
  nbr <- values[, models, drop = FALSE]
  suitability <- values[, length(models) + models, drop = FALSE]
  valid <- is.finite(nbr)
  nbr[!valid] <- NA_real_
  irrigated <- nbr
  irrigated[is.na(suitability) | suitability != 3L] <- NA_real_
  n_models <- rowSums(valid)
  result <- cbind(rowMeans(nbr, na.rm = TRUE), n_models,
                  rowMeans(irrigated, na.rm = TRUE), rowSums(!is.na(irrigated)))
  result[n_models == 0L, ] <- NA_real_
  list(result)
}

write_raster_blocks <- function(files, paths, bands, datatypes, summarize, palette = NULL, naflags = NA_real_) {
  input <- terra::rast(files)
  if (terra::nlyr(input) != length(files)) stop("Cal una banda per ràster d'entrada.")
  template <- input[[1L]]
  blocks <- model_row_blocks(template)
  directories <- dirname(paths)
  for (directory in unique(directories)) dir.create(directory, recursive = TRUE, showWarnings = FALSE)
  temporary <- vapply(directories, function(directory) tempfile(tmpdir = directory, fileext = ".tif"), "")
  writers <- lapply(bands, function(layer_names) {
    raster <- terra::rast(template, nlyrs = length(layer_names))
    names(raster) <- layer_names
    raster
  })
  if (!is.null(palette)) terra::coltab(writers[[1L]]) <- palette
  naflags <- rep_len(naflags, length(paths))
  writing <- logical(length(paths))
  on.exit({
    for (i in which(writing)) try(terra::writeStop(writers[[i]]), silent = TRUE)
    unlink(temporary)
  }, add = TRUE)
  for (i in seq_along(writers)) {
    options <- list(datatype = datatypes[i], gdal = c("COMPRESS=DEFLATE", "TILED=YES", "BIGTIFF=IF_SAFER"))
    if (!is.na(naflags[i])) options$NAflag <- naflags[i]
    terra::writeStart(writers[[i]], temporary[i], wopt = options)
    writing[i] <- TRUE
  }
  terra::readStart(input)
  on.exit(terra::readStop(input), add = TRUE)
  for (i in seq_len(nrow(blocks))) {
    row <- blocks$row[i]
    nrows <- blocks$nrows[i]
    values <- terra::readValues(input, row = row, nrows = nrows, mat = TRUE)
    result <- summarize(values)
    for (j in seq_along(writers)) terra::writeValues(writers[[j]], result[[j]], row, nrows)
  }
  for (i in seq_along(writers)) {
    terra::writeStop(writers[[i]])
    writing[i] <- FALSE
  }
  for (i in seq_along(paths)) {
    if (!file.rename(temporary[i], paths[i])) stop("No es pot desar ", paths[i])
  }
  paths
}

write_ensemble_class <- function(files, stem, categories) {
  classes <- categories[categories$key != "empat", ]
  tie_code <- categories$code[categories$key == "empat"]
  paths <- paste0(stem, c("_modal.tif", "_agreement.tif"))
  viable_columns <- which(classes$key %in% c("viable_seca", "viable_amb_reg"))
  percentages <- paste0("pct_", classes$key)
  if (length(viable_columns)) percentages <- c(percentages, "pct_viable")
  bands <- list("modal", c("pct_modal", "n_models", percentages))
  suitability <- length(viable_columns) > 0L
  summarize <- function(values) {
    ensemble_class_block(values, classes$code, tie_code, viable_columns)
  }
  write_raster_blocks(
    files, paths, bands, c("INT1U", "FLT4S"), summarize,
    palette = if (suitability) crop_suitability_colors(include_tie = TRUE),
    naflags = if (suitability) c(255, -9999) else NA_real_
  )
}

write_ensemble_geofiles <- function(projection_files, scenario, models, lookup, legend_path) {
  configure_terra_worker()
  files <- unlist(projection_files, use.names = FALSE)
  legend <- utils::read.csv(legend_path, fileEncoding = "UTF-8")
  source_files <- function(directory, name) {
    expected <- file.path(directory, paste0(name, "_", scenario, "_", models, ".tif"))
    missing <- setdiff(expected, files)
    if (length(missing)) stop("Falten ràsters per a l'ensemble ", paste(missing, collapse = ", "))
    expected
  }
  layout <- crop_output_layout(lookup)
  crop_names <- names(layout$groups)
  suitability_files <- setNames(lapply(crop_names, function(name) {
    source_files("results/geofiles/crop_suitability", name)
  }), crop_names)
  suitability_paths <- lapply(crop_names, function(name) {
    stem <- file.path(ensemble_geofiles_dir, "crop_suitability", paste(name, scenario, sep = "_"))
    write_ensemble_class(suitability_files[[name]], stem, legend[legend$variable == "crop_suitability", ])
  })
  nbr_crops <- c(lookup$raster_name, crop_names[layout$combined])
  nbr_paths <- lapply(seq_along(layout$nbr), function(i) {
    nbr <- source_files("results/geofiles/crop_nbr", layout$nbr[i])
    path <- file.path(ensemble_geofiles_dir, "crop_nbr", paste0(layout$nbr[i], "_", scenario, ".tif"))
    write_raster_blocks(
      c(nbr, suitability_files[[nbr_crops[i]]]), path,
      list(c("nbr_mean", "n_models", "nbr_mean_class_3", "n_models_class_3")), "FLT4S",
      function(values) ensemble_nbr_block(values, seq_along(models))
    )
  })
  variables <- setdiff(unique(legend$variable), "crop_suitability")
  climate_paths <- lapply(variables, function(variable) {
    stem <- file.path(ensemble_geofiles_dir, "climate_classifications", paste(variable, scenario, sep = "_"))
    write_ensemble_class(source_files(climate_classification_dir, variable), stem,
                         legend[legend$variable == variable, ])
  })
  unlist(c(suitability_paths, nbr_paths, climate_paths), use.names = FALSE)
}
