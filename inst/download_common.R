download_file <- function(url, path) {
  if (file.exists(path) && file.size(path) > 0) return(path)
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)
  temporary <- tempfile(pattern = basename(path), tmpdir = dirname(path), fileext = ".part")
  on.exit(unlink(temporary), add = TRUE)
  handle <- curl::new_handle(failonerror = TRUE, connecttimeout = 30L, low_speed_limit = 1024L, low_speed_time = 90L)
  for (attempt in seq_len(3L)) {
    result <- tryCatch(curl::curl_download(url, temporary, quiet = TRUE, handle = handle), error = identity)
    if (!inherits(result, "error") && file.size(temporary) > 0) {
      if (!file.rename(temporary, path) && !file.exists(path)) stop("No es pot desar ", path)
      return(path)
    }
    if (inherits(result, "error") && grepl("HTTP (403|404)|[ :](403|404)[ .:]", conditionMessage(result))) break
    if (attempt < 3L) Sys.sleep(attempt * 2L)
  }
  if (inherits(result, "error")) stop(conditionMessage(result), " [", url, "]", call. = FALSE)
  stop("Descàrrega buida: ", url, call. = FALSE)
}
