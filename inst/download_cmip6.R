cmip_annual_urls <- function(file) {
  nasa <- "https://ds.nccs.nasa.gov/thredds"
  nasa_key <- paste("AMES/NEX/GDDP-CMIP6", file$key, sep = "/")
  bucket <- "https://nex-gddp-cmip6.s3.us-west-2.amazonaws.com/NEX-GDDP-CMIP6"
  c(
    "retall europeu (NASA)" = paste0(
      nasa, "/ncss/grid/", nasa_key, "?var=", file$variable, "&north=74&south=33&west=-18&east=38&accept=netcdf4",
      "&time_start=", file$year, "-01-01T00:00:00Z&time_end=", file$year, "-12-31T23:59:59Z"
    ),
    "fitxer mundial (AWS S3)" = paste(bucket, file$key, sep = "/"),
    "fitxer mundial (NASA)" = paste(nasa, "fileServer", nasa_key, sep = "/")
  )
}

has_netcdf_signature <- function(path) {
  signature <- readBin(path, "raw", n = 8L)
  identical(signature, as.raw(c(137, 72, 68, 70, 13, 10, 26, 10))) ||
    (length(signature) >= 4L && identical(signature[1:3], charToRaw("CDF")) &&
       as.integer(signature[4L]) %in% c(1L, 2L, 5L))
}

valid_cmip_netcdf <- function(path, variable) {
  open_netcdf <- ncdf4::nc_open
  nc <- tryCatch({
    if (!has_netcdf_signature(path)) return(FALSE)
    open_netcdf(path, readunlim = FALSE)
  }, error = function(error) NULL)
  if (is.null(nc)) return(FALSE)
  on.exit(ncdf4::nc_close(nc), add = TRUE)
  variable %in% names(nc$var)
}

download_cmip_annual_file <- function(file) {
  urls <- cmip_annual_urls(file)
  validate <- function(path) valid_cmip_netcdf(path, file$variable)
  for (i in seq_along(urls)) {
    if (i > 1L) message("Descarregant ", names(urls)[i], " — ", file$name)
    result <- tryCatch(download_file(urls[[i]], file$path, validate = validate), error = identity)
    if (!inherits(result, "error")) return(result)
    if (inherits(result, "download_destination_error")) stop(result)
    if (i < length(urls)) message(conditionMessage(result))
  }
  stop(result)
}

download_cmip6 <- function(filename = NULL) {
  if (!is.null(filename)) {
    files <- do.call(rbind, lapply(cmip_jobs(), cmip_annual_files))
    index <- match(filename, files$name)
    if (is.na(index)) stop("El fitxer no forma part de la configuració CMIP6: ", filename, call. = FALSE)
    return(download_cmip_annual_file(files[index, ]))
  }
  unlist(lapply(cmip_jobs(), function(job) {
    files <- cmip_annual_files(job)
    message(job$model, " / ", job$experiment, " / ", job$period)
    vapply(seq_len(nrow(files)), function(i) {
      download_cmip_annual_file(files[i, ])
    }, "")
  }), use.names = FALSE)
}
