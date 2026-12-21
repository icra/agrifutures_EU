download_destination_error <- function(path, detail) {
  directory <- normalizePath(dirname(path), winslash = "/", mustWork = FALSE)
  message <- paste0("No es pot escriure el fitxer ", basename(path), " a ", directory, ". ",
                    "Comprova l'espai lliure, la quota i els permisos. ", detail)
  stop(errorCondition(message, class = "download_destination_error"))
}

download_file <- function(url, path, validate = function(path) TRUE) {
  usable <- function(file) isTRUE(file.size(file) > 0) && validate(file)
  if (usable(path)) return(path)
  directory <- dirname(path)
  dir.create(directory, showWarnings = FALSE, recursive = TRUE)
  if (!dir.exists(directory)) download_destination_error(path, "No es pot crear el directori.")

  temporary <- tempfile(pattern = basename(path), tmpdir = directory, fileext = ".part")
  on.exit(unlink(temporary), add = TRUE)
  if (!file.create(temporary)) download_destination_error(path, "No es pot crear el fitxer temporal.")

  handle <- curl::new_handle(failonerror = TRUE, connecttimeout = 30L, low_speed_limit = 1024L, low_speed_time = 90L)
  for (attempt in seq_len(3L)) {
    response <- tryCatch(curl::curl_fetch_disk(url, temporary, handle = handle), error = identity)
    if (inherits(response, "error")) {
      failure <- conditionMessage(response)
      if (inherits(response, "curl_error_write_error") ||
          grepl("^Failed to open file |Failed writing received data|Failure writing output to destination", failure)) {
        download_destination_error(path, failure)
      }
      if (curl::handle_data(handle)$status_code %in% c(403L, 404L)) break
    } else if (!isTRUE(file.size(temporary) > 0)) {
      failure <- sprintf("Descàrrega buida (HTTP %d)", response$status_code)
    } else if (!validate(temporary)) {
      failure <- sprintf("Format del fitxer inesperat (HTTP %d)", response$status_code)
    } else {
      if (!usable(path) && !file.rename(temporary, path) && !usable(path)) {
        download_destination_error(path, "No es pot desar el fitxer temporal amb el nom definitiu.")
      }
      return(path)
    }
    if (attempt < 3L) Sys.sleep(attempt * 2L)
  }
  stop(failure, " [", url, "]", call. = FALSE)
}
