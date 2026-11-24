make_eu_grid <- function(boundary, resolution) {
  countries <- terra::vect(boundary)
  countries <- countries[countries$CNTR_ID %in% eu_members, ]
  # Geographic extent of the JRC European crop product. Keep the country mask on this domain.
  europe <- terra::crop(countries, terra::ext(-17, 37, 34, 73))
  if (length(setdiff(eu_members, europe$CNTR_ID))) {
    stop("Falten estats membres de la UE-27 a la malla GISCO.")
  }
  europe <- terra::project(europe, "EPSG:3035")
  limits <- as.vector(terra::ext(europe))
  limits <- c(floor(limits[1:2] / resolution), floor(limits[3:4] / resolution)) * resolution
  limits[c(2, 4)] <- limits[c(2, 4)] + resolution
  grid <- terra::rast(
    xmin = limits[1], xmax = limits[2], ymin = limits[3], ymax = limits[4],
    resolution = resolution, crs = "EPSG:3035"
  )
  mask <- terra::rasterize(europe, grid, field = 1, touches = TRUE)
  write_geotiff(mask, "data/area_estudi/template_raster.tif", "INT1U")
}

crop_axis_windows <- function(grid_size, source_size, ratio, offset, max_pixels) {
  step <- max(1L, max_pixels %/% ratio)
  lapply(seq.int(1L, grid_size, by = step), function(start) {
    size <- min(step, grid_size - start + 1L)
    origin <- offset + (start - 1L) * ratio
    first <- max(0L, origin)
    end <- min(source_size, origin + size * ratio)
    pixels <- max(0L, end - first)
    list(start = start, size = size, source_start = first + 1L,
         grid_index = (first - origin + seq_len(pixels) - 1L) %/% ratio)
  })
}

prepare_crop_areas <- function(files, grid, lookup) {
  configure_terra_worker()
  source <- terra::rast(unname(files[1L]))[[1L]]
  template <- terra::rast(grid)[[1L]]
  if (!terra::same.crs(source, "EPSG:3035") || !terra::same.crs(template, "EPSG:3035")) {
    stop("El mapa de cultius i la graella han d'estar en EPSG:3035.")
  }
  if (any(terra::is.rotated(source)) || any(terra::is.rotated(template))) {
    stop("El mapa de cultius i la graella han d'estar orientats al nord.")
  }

  native_resolution <- terra::res(source)
  ratio <- terra::res(template) / native_resolution
  offset <- c(terra::xmin(template) - terra::xmin(source),
              terra::ymax(source) - terra::ymax(template)) / native_resolution
  if (any(round(ratio) < 1L) || any(abs(c(ratio, offset) - round(c(ratio, offset))) > 1e-6)) {
    stop("Els límits de la graella han d'estar alineats amb els píxels originals del mapa de cultius.")
  }
  columns <- terra::ncol(template)
  row_windows <- crop_axis_windows(terra::nrow(template), terra::nrow(source),
                                   round(ratio[2L]), round(offset[2L]), 1024L)
  col_windows <- crop_axis_windows(columns, terra::ncol(source),
                                   round(ratio[1L]), round(offset[1L]), 4096L)
  col_windows <- Filter(function(window) length(window$grid_index) > 0L, col_windows)
  hectares_per_pixel <- prod(native_resolution) / 10000
  codes <- lookup$code

  terra::readStart(source)
  on.exit(terra::readStop(source), add = TRUE)
  terra::readStart(template)
  on.exit(terra::readStop(template), add = TRUE)

  destination <- "data/crops/crop_area_ha.tif"
  dir.create(dirname(destination), recursive = TRUE, showWarnings = FALSE)
  temporary <- tempfile(tmpdir = dirname(destination), fileext = ".tif")
  output <- terra::rast(template, nlyrs = length(codes))
  names(output) <- paste0("class_", codes)
  terra::units(output) <- rep("ha", length(codes))
  writing <- FALSE
  on.exit({
    if (writing) try(terra::writeStop(output), silent = TRUE)
    unlink(temporary)
  }, add = TRUE)
  terra::writeStart(output, temporary, overwrite = TRUE, datatype = "FLT4S", NAflag = -9999,
                    gdal = c("COMPRESS=DEFLATE", "TILED=YES"))
  writing <- TRUE

  found_crop <- FALSE
  for (rows in row_windows) {
    mask <- terra::readValues(template, row = rows$start, nrows = rows$size)
    inside <- !is.na(mask) & mask != 0
    area <- matrix(0, nrow = length(mask), ncol = length(codes))
    if (length(rows$grid_index) && any(inside)) {
      row_offsets <- (seq_len(rows$size) - 1L) * columns
      for (cols in col_windows) {
        grid_columns <- cols$start + seq_len(cols$size) - 1L
        cells <- as.vector(outer(row_offsets, grid_columns, "+"))
        if (!any(inside[cells])) next

        width <- length(cols$grid_index)
        values <- terra::readValues(source, row = rows$source_start, nrows = length(rows$grid_index),
                                    col = cols$source_start, ncols = width)
        classes <- match(values, codes, nomatch = 0L)
        selected <- which(classes > 0L)
        if (!length(selected)) next

        # readValues returns cells in row order. Match their row and column to this tile of the grid.
        fine_index <- selected - 1L
        grid_rows <- rows$grid_index[fine_index %/% width + 1L]
        grid_cols <- cols$grid_index[fine_index %% width + 1L]
        tile_cells <- grid_rows + grid_cols * rows$size + 1L
        bins <- tile_cells + (classes[selected] - 1L) * length(cells)
        counts <- tabulate(bins, nbins = length(cells) * length(codes))
        area[cells, ] <- counts * hectares_per_pixel
      }
    }
    area[!inside, ] <- NA_real_
    if (!found_crop) found_crop <- any(area > 0, na.rm = TRUE)
    terra::writeValues(output, area, rows$start, rows$size)
  }
  terra::writeStop(output)
  writing <- FALSE
  if (!found_crop) stop("El mapa de cultius no conté cap dels cultius seleccionats dins l'àmbit d'estudi.")
  if (!file.rename(temporary, destination)) stop("No es pot desar ", destination)
  destination
}
