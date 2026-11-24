# Run from the root of agrifutures_EU. The crop workbook is an existing model input.
source("R/hpc.R")
read_project_environment()
package <- Sys.getenv("AGRIFUTURES_PACKAGE", "../agrifutures")
workbook <- Sys.getenv("AGRIFUTURES_CROP_TABLE", "../agrifutures_2100/data/cultius_Climes_Kc.xlsx")
if (!file.exists(file.path(package, "DESCRIPTION"))) stop("Indica el paquet local amb AGRIFUTURES_PACKAGE.")
destination <- "data/cultius_Climes_Kc.xlsx"
if (!file.exists(destination)) {
  if (!file.exists(workbook)) stop("Indica el fitxer de paràmetres amb AGRIFUTURES_CROP_TABLE.")
  dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
  if (!file.copy(workbook, destination)) stop("No s'ha pogut copiar la taula de cultius.")
}
if ("--copy-only" %in% commandArgs(trailingOnly = TRUE)) quit(save = "no")

library_path <- .libPaths()[1L]
if (file.access(library_path, 2L) != 0L) {
  user_libraries <- strsplit(Sys.getenv("R_LIBS_USER"), .Platform$path.sep, fixed = TRUE)[[1L]]
  if (!length(user_libraries) || !nzchar(user_libraries[1L])) {
    stop("Indica una biblioteca d'R amb permisos d'escriptura a R_LIBS_USER.")
  }
  library_path <- path.expand(user_libraries[1L])
  dir.create(library_path, recursive = TRUE, showWarnings = FALSE)
  if (file.access(library_path, 2L) != 0L) stop("No es pot escriure a ", library_path)
  .libPaths(c(library_path, .libPaths()))
}

fields <- c("Depends", "Imports", "LinkingTo")
description <- read.dcf(file.path(package, "DESCRIPTION"), fields = fields)[1L, ]
requirements <- strsplit(paste(na.omit(description), collapse = ","), ",", fixed = TRUE)[[1L]]
requirements <- c("targets", "crew", "terra", "ncdf4", "curl", "filelock", trimws(requirements))
requirements <- strsplit(requirements, "[[:space:]()]+")
missing_packages <- function() {
  missing <- vapply(requirements, function(requirement) {
    name <- requirement[1L]
    installed <- if (name == "R") getRversion() else {
      tryCatch(utils::packageVersion(name), error = function(condition) NULL)
    }
    if (is.null(installed)) return(name)
    if (length(requirement) > 1L) {
      compare <- get(requirement[2L], envir = baseenv(), mode = "function")
      if (!compare(installed, package_version(requirement[3L]))) {
        if (name == "R") stop("La versió d'R necessària és ", paste(requirement, collapse = " "))
        return(name)
      }
    }
    ""
  }, character(1L))
  unique(missing[nzchar(missing)])
}

# Installation subprocesses should not run a development .Rprofile.
Sys.setenv(R_PROFILE_USER = tempfile())
missing <- missing_packages()
if (length(missing)) {
  repos <- getOption("repos")
  if (!length(repos)) repos <- c(CRAN = "@CRAN@")
  repos[repos == "@CRAN@"] <- "https://cloud.r-project.org"
  utils::install.packages(missing, lib = library_path, repos = repos)
  missing <- missing_packages()
  if (length(missing)) stop("Dependències d'R pendents: ", paste(missing, collapse = ", "))
}

status <- system2(file.path(R.home("bin"), "R"), c(
  "CMD", "INSTALL", "-l", shQuote(normalizePath(library_path)), shQuote(normalizePath(package))
))
if (status != 0L) stop("Ha fallat la instal·lació del paquet local agrifutures.")
