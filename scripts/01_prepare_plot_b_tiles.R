# Purpose: prepare zoomable views of Coki B section 0-0 for the homepage.
# Inputs: February 23 and April 22, 2026 GeoTIFFs, in that order.
# Output: assets/coki/plot-b-detail/<date>/<source pixels per pixel>/<x>-<y>.webp.
# Use only the checked shared crop. No reprojection, registration or gap filling.
# The website uses the same zero-based grid and tile size in assets/home.js.

# Settings ----
dates <- c("20260223", "20260422")
window <- c(2048, 11008, 30208, 11776)  # Left, top, width, height in source pixels
steps <- c(8, 4, 2, 1)
tile_size <- 1024
overlap <- 2  # Hide seams on the right and bottom at fractional zoom levels.
quality <- 84
resume <- TRUE  # Use only with the same inputs and settings.

# File paths ----
script <- sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE))
root <- dirname(dirname(normalizePath(script)))
sources <- commandArgs(trailingOnly = TRUE)
output <- file.path(root, "assets", "coki", "plot-b-detail")
if (length(sources) != 2L || !all(file.exists(sources)) ||
    !all(startsWith(basename(sources), paste0("Coki_Plot_B_", dates, "-0-0")))) {
  stop("Supply the February and April Coki Plot B section 0-0 TIFF paths in date order.")
}

# 1. Check the two grids before comparing matching pixel windows ----
metadata <- lapply(sources, function(path) {
  jsonlite::fromJSON(sf::gdal_utils("info", path, options = "-json", quiet = TRUE))
})
for (info in metadata) {
  stopifnot(sf::st_crs(info$coordinateSystem$wkt)$epsg == 4326,
            all(info$size == c(32767, 32767)),
            identical(info$bands$colorInterpretation, c("Red", "Green", "Blue", "Alpha")))
}
february <- metadata[[1]]$geoTransform
april <- metadata[[2]]$geoTransform
stopifnot(all(february[c(2, 3, 5, 6)] == april[c(2, 3, 5, 6)]),
          abs(february[1] - april[1]) < abs(february[2]),
          abs(february[4] - april[4]) < abs(february[6]))

# 2. Read each compressed source window once into temporary tiled storage ----
# These inputs may end early outside the window. Check every pixel of the
# extracted alpha band before generating any display tiles.
crops <- file.path(tempdir(), paste0(dates, ".tif"))
for (i in seq_along(sources)) {
  message("Reading ", sources[i], " (EPSG:4326), window ", paste(window, collapse = ", "))
  sf::gdal_utils(
    "translate", sources[i], crops[i],
    options = c("-of", "GTiff", "-srcwin", window, "-co", "TILED=YES", "-strict"),
    config_options = c(GDAL_PAM_ENABLED = "NO")
  )
  crop <- jsonlite::fromJSON(sf::gdal_utils(
    "info", crops[i], options = c("-json", "-mm"), quiet = TRUE
  ))
  stopifnot(all(crop$size == window[3:4]),
            sf::st_crs(crop$coordinateSystem$wkt)$epsg == 4326,
            crop$bands$computedMin[4] == 255, crop$bands$computedMax[4] == 255)
}

# 3. Write identical tile grids at four resolutions ----
# Average source pixels for smaller views. Keep the final tiles at each
# edge to their true dimensions so the browser never displays padded reef.
message("Writing ", output)
for (i in seq_along(crops)) {
  for (step in steps) {
    folder <- file.path(output, dates[i], step)
    dir.create(folder, recursive = TRUE, showWarnings = FALSE)
    size <- window[3:4] / step
    grid <- ceiling(size / tile_size)
    for (y in seq_len(grid[2]) - 1) {
      for (x in seq_len(grid[1]) - 1) {
        path <- file.path(folder, sprintf("%d-%d.webp", x, y))
        if (resume && file.exists(path) && file.size(path) > 0) next
        origin <- c(x, y) * tile_size
        extent <- pmin(tile_size + overlap, size - origin)
        partial <- paste0(path, ".partial")
        sf::gdal_utils(
          "translate", crops[i], partial,
          options = c("-of", "WEBP", "-co", paste0("QUALITY=", quality),
                      "-b", 1, "-b", 2, "-b", 3, "-srcwin", origin * step, extent * step,
                      "-outsize", extent, "-r", "average"),
          config_options = c(GDAL_PAM_ENABLED = "NO")
        )
        stopifnot(file.size(partial) > 0, file.rename(partial, path))
      }
      message(dates[i], " at 1/", step, " resolution, row ", y + 1, " of ", grid[2])
    }
  }
}
