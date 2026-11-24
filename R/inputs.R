boundary_path <- function() "data/area_estudi/CNTR_RG_01M_2024_4326.geojson"

crop_paths <- function() {
  file.path("data/crops/raw", c("EU_CropMap_22_v1_stratum_EU27-HR.tif", "EuroCropMap2022.qml", "copyright.txt"))
}

soil_paths <- function() {
  properties <- c("bdod", "cfvo")
  layers <- c("0-5cm", "5-15cm", "15-30cm", "30-60cm", "60-100cm")
  files <- expand.grid(layer = layers, property = properties, stringsAsFactors = FALSE)
  names <- sprintf("%s_%s", files$property, files$layer)
  c(
    depth = "data/soil/raw/BDRICM_M_250m_ll.tif",
    setNames(file.path("data/soil/raw", sprintf("%s_mean_%d.tif", names, soil_resolution)), names)
  )
}

cmip_jobs <- function() {
  experiments <- list(
    list(experiment = "historical", period = "reference", years = reference_years)
  )
  for (scenario in cmip_scenarios) {
    for (period in names(future_years)) {
      experiments[[length(experiments) + 1L]] <- list(
        experiment = scenario, period = period, years = future_years[[period]]
      )
    }
  }
  unlist(lapply(cmip_models, function(model) lapply(experiments, function(job) c(list(model = model), job))),
         recursive = FALSE)
}

cmip_model_metadata <- function(model) {
  members <- c("ACCESS-CM2" = "r1i1p1f1", CanESM5 = "r1i1p1f1", "GFDL-ESM4" = "r1i1p1f1",
               MIROC6 = "r1i1p1f1", "MRI-ESM2-0" = "r1i1p1f1")
  grids <- c("ACCESS-CM2" = "gn", CanESM5 = "gn", "GFDL-ESM4" = "gr1", MIROC6 = "gn", "MRI-ESM2-0" = "gn")
  list(member = unname(members[model]), grid = unname(grids[model]))
}

cmip_annual_files <- function(job) {
  metadata <- cmip_model_metadata(job$model)
  files <- expand.grid(year = job$years, variable = c("tasmin", "tasmax", "tas", "pr"),
                       stringsAsFactors = FALSE)
  files$name <- sprintf("%s_day_%s_%s_%s_%s_%d_v2.0.nc", files$variable, job$model, job$experiment,
                        metadata$member, metadata$grid, files$year)
  files$key <- paste(job$model, job$experiment, metadata$member, files$variable, files$name, sep = "/")
  files$path <- file.path("data/climate/raw/nasa", files$name)
  files
}
