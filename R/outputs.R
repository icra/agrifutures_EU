projection_id <- function(job) {
  paste(job$experiment, job$period, sep = "-")
}

write_climate_classification_legend <- function() {
  catalan <- climate_classification_levels("cat")
  english <- climate_classification_levels("en")
  legend <- do.call(rbind, lapply(names(catalan), function(variable) {
    labels <- catalan[[variable]]
    data.frame(variable, code = seq_along(labels), key = names(labels),
               label_ca = unname(labels), label_en = unname(english[[variable]][names(labels)]))
  }))
  dir.create(climate_classification_dir, recursive = TRUE, showWarnings = FALSE)
  path <- file.path(climate_classification_dir, "legend.csv")
  utils::write.csv(legend, path, row.names = FALSE, fileEncoding = "UTF-8")
  path
}

prepare_cmip_projection <- function(reference_paths, files, grid, job) {
  paths <- unlist(files, use.names = FALSE)
  use_normals <- function(experiment, period) {
    location <- file.path("data/climate/model_normals", job$model, experiment, period)
    paths_in_period <- paths[dirname(paths) == location]
    variables <- tools::file_path_sans_ext(basename(paths_in_period))
    if (anyDuplicated(variables) || !setequal(variables, climate_variables)) {
      stop("Sèrie climàtica incompleta per a ", location)
    }
    setNames(paths_in_period, variables)
  }
  prepare_projection(
    setNames(reference_paths, tools::file_path_sans_ext(basename(reference_paths))),
    use_normals("historical", "reference"), use_normals(job$experiment, job$period),
    grid, job$model, projection_id(job)
  )
}

write_summary_tables <- function(summaries) {
  by_model <- do.call(rbind, summaries)
  by_model <- by_model[order(by_model$crop, by_model$scenario, by_model$model), ]
  identifiers <- c("crop", "scenario", "model")
  metrics <- setdiff(names(by_model), identifiers)
  groups <- split(by_model, list(by_model$crop, by_model$scenario), drop = TRUE)
  ensemble <- do.call(rbind, lapply(groups, function(group) {
    intervals <- lapply(group[metrics], function(value) {
      if (all(is.na(value))) return(rep(NA_real_, 3L))
      as.numeric(stats::quantile(value, c(0.25, 0.5, 0.75), na.rm = TRUE))
    })
    data.frame(
      crop = group$crop[1], scenario = group$scenario[1], models = nrow(group),
      as.list(unlist(lapply(names(intervals), function(name) {
        setNames(as.list(intervals[[name]]), paste0(name, c("_p25", "_median", "_p75")))
      }))),
      stringsAsFactors = FALSE
    )
  }))
  paths <- file.path("results", c("by_model.csv", "ensemble.csv"))
  dir.create("results", showWarnings = FALSE)
  utils::write.csv(by_model, paths[1], row.names = FALSE)
  utils::write.csv(ensemble, paths[2], row.names = FALSE)
  paths
}
