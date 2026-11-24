download_observed_minima <- function(job, scratch, prune) {
  year <- job$year
  source <- job$url
  original <- job$path
  paths <- observed_minima_paths(year)
  raster <- paths[["raster"]]
  provenance <- paths[["provenance"]]

  dir.create(dirname(raster), showWarnings = FALSE, recursive = TRUE)
  lock <- filelock::lock(paste0(raster, ".lock"))
  on.exit(filelock::unlock(lock), add = TRUE)

  recorded <- tryCatch(
    utils::read.csv(provenance, colClasses = "character"),
    warning = function(condition) NULL,
    error = function(condition) NULL
  )
  if (!is.null(recorded) && nrow(recorded) == 1L &&
      isTRUE(recorded$year == year && recorded$url == source &&
             nzchar(recorded$source_md5) && !is.na(recorded$source_md5) &&
             file.exists(raster) && recorded$raster_md5 == unname(tools::md5sum(raster)))) {
    source_md5 <- recorded$source_md5
  } else {
    message("BOKU / mínima extrema / ", year)
    scratch <- if (nzchar(scratch)) scratch else tempdir()
    dir.create(scratch, showWarnings = FALSE, recursive = TRUE)
    work <- tempfile(paste0("boku-", year, "-"), tmpdir = scratch)
    if (!dir.create(work)) stop("No es pot crear l'espai temporal per a BOKU: ", work)
    previous_tempdir <- terra::terraOptions(print = FALSE)$tempdir
    on.exit({
      terra::terraOptions(tempdir = previous_tempdir)
      unlink(work, recursive = TRUE)
    }, add = TRUE, after = FALSE)
    terra::terraOptions(tempdir = work)

    raw <- original
    if (!isTRUE(file.size(original) > 0)) {
      raw <- download_file(source, file.path(work, basename(original)))
    }
    source_md5 <- unname(tools::md5sum(raw))
    if (is.na(source_md5)) stop("No es pot comprovar el GeoTIFF original de BOKU: ", raw)
    observed_daily_minima(raw, year)
    monthly <- terra::rast(raster)
    if (!identical(names(monthly), sprintf("m%02d", 1:12)) ||
        any(terra::global(monthly, "notNA")[[1L]] == 0)) {
      stop("GeoTIFF de mínimes mensuals incomplet: ", raster)
    }
    raster_md5 <- unname(tools::md5sum(raster))
    if (is.na(raster_md5)) stop("No es pot comprovar el GeoTIFF de mínimes mensuals: ", raster)

    temporary <- tempfile(tmpdir = dirname(provenance), fileext = ".csv")
    on.exit(unlink(temporary), add = TRUE)
    utils::write.csv(data.frame(
      year = year, url = source,
      source_bytes = file.size(raw), source_md5 = source_md5,
      raster_md5 = raster_md5, processed_utc = format(Sys.time(), tz = "UTC", usetz = TRUE)
    ), temporary, row.names = FALSE)
    if (!file.rename(temporary, provenance)) stop("No es pot desar ", provenance)
  }

  if (prune && file.exists(original)) {
    if (identical(unname(tools::md5sum(original)), source_md5)) {
      if (unlink(original) != 0L) stop("No es pot eliminar el GeoTIFF diari: ", original)
    } else {
      message("Es conserva el GeoTIFF diari perquè difereix del que s'ha processat: ", original)
    }
  }
  unname(paths)
}

download_observed <- function() {
  files <- observed_annual_files()
  base <- "https://s3.boku.ac.at/oekbwaldklimadaten/cogeo"
  selections <- Sys.getenv("AGRIFUTURES_OBS_YEARS")
  if (nzchar(selections)) {
    limits <- suppressWarnings(as.integer(strsplit(selections, ":", fixed = TRUE)[[1]]))
    if (length(limits) > 2L || anyNA(limits) || !all(limits %in% files$year) ||
        (length(limits) == 2L && limits[1] > limits[2])) {
      stop("AGRIFUTURES_OBS_YEARS ha de ser un any o un interval com 1971:1980.")
    }
    files <- files[files$year >= min(limits) & files$year <= max(limits), ]
  }
  workers <- suppressWarnings(as.integer(Sys.getenv("AGRIFUTURES_OBS_WORKERS", "1")))
  if (is.na(workers) || workers < 1L) stop("AGRIFUTURES_OBS_WORKERS ha de ser un enter positiu.")
  scratch <- Sys.getenv("AGRIFUTURES_OBS_SCRATCH")
  prune <- Sys.getenv("AGRIFUTURES_PRUNE_OBS_RAW") == "1"

  files$url <- paste(base, files$key, sep = "/")
  monthly <- files[files$variable != "tminabs", ]
  daily <- files[files$variable == "tminabs", ]
  for (i in seq_len(nrow(monthly))) {
    if (!file.exists(monthly$path[i])) message("BOKU / ", monthly$variable[i], " / ", monthly$year[i])
    download_file(monthly$url[i], monthly$path[i])
  }
  jobs <- lapply(seq_len(nrow(daily)), function(i) daily[i, , drop = FALSE])
  workers <- min(workers, length(jobs))
  if (workers == 1L) {
    annual <- lapply(jobs, download_observed_minima, scratch = scratch, prune = prune)
  } else {
    cluster <- parallel::makePSOCKcluster(workers, outfile = "")
    on.exit(parallel::stopCluster(cluster), add = TRUE)
    invisible(parallel::clusterCall(cluster, function(root, libraries) {
      setwd(root)
      .libPaths(libraries)
      for (script in c("R/hpc.R", "R/climate.R", "R/observed_climate.R",
                       "inst/download_common.R", "inst/download_observed.R")) {
        source(script)
      }
      NULL
    }, getwd(), .libPaths()))
    annual <- parallel::parLapplyLB(cluster, jobs, download_observed_minima, scratch = scratch, prune = prune)
  }
  c(monthly$path, unlist(annual, use.names = FALSE))
}
