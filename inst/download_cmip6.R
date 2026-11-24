cmip_annual_urls <- function(file) {
  ncss <- "https://ds.nccs.nasa.gov/thredds/ncss/grid/AMES/NEX/GDDP-CMIP6"
  bucket <- "https://nex-gddp-cmip6.s3.amazonaws.com/NEX-GDDP-CMIP6"
  list(
    subset = paste0(
      ncss, "/", file$key, "?var=", file$variable, "&north=74&south=33&west=-18&east=38&accept=netcdf4",
      "&time_start=", file$year, "-01-01T00:00:00Z&time_end=", file$year, "-12-31T23:59:59Z"
    ),
    global = paste(bucket, file$key, sep = "/")
  )
}

download_cmip6 <- function() {
  unlist(lapply(cmip_jobs(), function(job) {
    files <- cmip_annual_files(job)
    message(job$model, " / ", job$experiment, " / ", job$period)
    vapply(seq_len(nrow(files)), function(i) {
      file <- files[i, ]
      urls <- cmip_annual_urls(file)
      tryCatch(download_file(urls$subset, file$path), error = function(error) {
        message("Descarregant el fitxer mundial: ", file$name)
        download_file(urls$global, file$path)
      })
    }, "")
  }), use.names = FALSE)
}
