prepare_cmip_job <- function(job, raw) {
  files <- cmip_annual_files(job)
  if (!identical(unname(raw), files$path)) stop("Els fitxers CMIP6 no coincideixen amb la tasca.")
  vapply(seq_len(nrow(files)), function(i) {
    monthly <- annual_monthly_climate(raw[[i]], files$variable[i], files$year[i])
    destination <- file.path("data/climate/monthly/nasa", job$model, job$experiment,
                             sub("[.]nc$", ".tif", files$name[i]))
    write_geotiff(monthly, destination)
  }, "")
}
