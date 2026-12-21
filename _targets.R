library(targets)

tar_source(list.files("R", pattern = "[.]R$", full.names = TRUE))

# agrifitures is a private package, contact the repository owner to get access to it
tar_option_set(
  packages = c("agrifutures", "terra", "ncdf4"),
  imports = "agrifutures",
  error = "stop",
  controller = pipeline_controller()
)



list(
  tar_target(boundary, boundary_path(), format = "file"),
  tar_target(template_raster, make_eu_grid(boundary, analysis_resolution), format = "file"),
  tar_target(crop_files, crop_paths(), format = "file"),
  tar_target(crop_area, prepare_crop_areas(crop_files, template_raster, crop_lookup), format = "file"),
  tar_target(soil_raw, soil_paths(), format = "file"),
  tar_target(soil, prepare_soil(soil_raw, template_raster), format = "file"),

  tar_target(observed_inputs, observed_annual_files()),
  tar_target(observed_year, as.list(sort(union(reference_years, present_years))), iteration = "list"),
  tar_target(observed_minima, unname(observed_minima_paths(observed_year)),
             pattern = map(observed_year), format = "file"),
  tar_target(observed_normal_job, observed_normal_jobs(), iteration = "list"),
  tar_target(observed_normal_raw, observed_normal_files(observed_normal_job, observed_inputs, observed_minima),
             pattern = map(observed_normal_job), format = "file", iteration = "list"),
  tar_target(observed_normal, prepare_boku_normal(
    observed_normal_raw, template_raster, observed_normal_job$period, observed_normal_job$variable),
    pattern = map(observed_normal_job, observed_normal_raw), format = "file"),
  tar_target(reference, observed_paths_for_period(observed_normal, "reference"), format = "file"),
  tar_target(present, observed_paths_for_period(observed_normal, "present"), format = "file"),

  tar_target(cmip_job, cmip_jobs(), iteration = "list"),
  tar_target(cmip_raw, cmip_annual_files(cmip_job)$path,
             pattern = map(cmip_job), format = "file", iteration = "list"),
  tar_target(cmip_monthly, prepare_cmip_job(cmip_job, cmip_raw),
             pattern = map(cmip_job, cmip_raw), format = "file", iteration = "list"),
  tar_target(
    cmip_normals,
    prepare_model_normal(cmip_monthly, cmip_job$years, cmip_job$model, cmip_job$experiment, cmip_job$period),
    pattern = map(cmip_job, cmip_monthly), format = "file", iteration = "list"
  ),
  tar_target(projection_job, Filter(function(job) job$experiment != "historical", cmip_jobs()), iteration = "list"),
  tar_target(
    projected,
    prepare_cmip_projection(reference, cmip_normals, template_raster, projection_job),
    pattern = map(projection_job), format = "file", iteration = "list"
  ),

  tar_target(crops_table_file, crop_workbook, format = "file"),
  tar_target(crops_table, read_eu_crops(crops_table_file, crop_lookup)),
  tar_target(climate_classification_legend, write_climate_classification_legend(), format = "file"),
  tar_target(
    present_results,
    calculate_crop_results(present, template_raster, soil, crop_area, crops_table, crop_lookup, "present", "observed"),
    format = "file"
  ),
  tar_target(
    projection_results,
    calculate_crop_results(
      projected, template_raster, soil, crop_area, crops_table, crop_lookup,
      projection_id(projection_job), projection_job$model
    ),
    pattern = map(projected, projection_job), format = "file", iteration = "list"
  ),
  tar_target(ensemble_scenario, as.list(unique(vapply(projection_job, projection_id, ""))), iteration = "list"),
  tar_target(ensemble_raster_legend, write_ensemble_raster_legend(climate_classification_legend), format = "file"),
  tar_target(
    ensemble_geofiles,
    write_ensemble_geofiles(projection_results, ensemble_scenario, cmip_models, crop_lookup, ensemble_raster_legend),
    pattern = map(ensemble_scenario), format = "file", iteration = "list"
  ),
  tar_target(
    summary_by_run,
    summarise_crop_results(
      crop_area, present_results, projection_results, crop_lookup, projection_id(projection_job), projection_job$model
    ),
    pattern = map(projection_results, projection_job), iteration = "list"
  ),
  tar_target(summary_tables, write_summary_tables(summary_by_run), format = "file")
)
