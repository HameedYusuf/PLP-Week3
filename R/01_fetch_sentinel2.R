# 01_fetch_sentinel2.R
# Baturiya Wetland 500 m buffer assessment, 2019-2024
# Purpose: load the core boundary, build the 500 m buffer ring,
# and fetch cloud-free dry-season Sentinel-2 L2A imagery (Jan-Mar)
# for 2019 and 2024, clipped to the buffer ring.
# Run from the project root in RStudio. Requires internet.
# CRS: WGS84 (EPSG:4326) for the boundary file, UTM Zone 32N
# (EPSG:32632, metres) for buffering and analysis.
# NOTE: OpenStreetMap may not contain a complete Baturiya /
# Hadejia protected-area polygon. If 01 fails at the OSM step,
# trace the boundary in QGIS (see README, Method B) and save it
# as data/baturiya_boundary.geojson, then re-run from step 1 below.

library(sf)
library(terra)
library(rstac)
library(dplyr)

dir.create("output", showWarnings = FALSE)
dir.create("data", showWarnings = FALSE)

# ------------------------------------------------------------------
# 0. Boundary from Ramsar (run once; skip if the file exists)
# ------------------------------------------------------------------
# FIX 1 Dec 2026: OSM returned 0 protected-area polygons in the
# Baturiya bbox ("OSM polygons found: 0"), so the OSM route is dead
# for this site. The authoritative boundary is the Ramsar Sites
# Information Service (RSIS) shapefile for Site 1752, WDPA 903105.
# Verified 1 Dec 2026: 1 polygon, 117 vertices, valid, area
# 101,094.7 ha in UTM 32N - matching the official 101,095 ha.
if (!file.exists("data/baturiya_boundary.geojson")) {
  ramsar_url <- paste0(
    "https://rsis.ramsar.org/geoserver/wfs?request=GetFeature",
    "&service=wfs&version=1.0.0",
    "&typename=ramsar_sdi:features_param_idrvis",
    "&viewparams=idrvis:50744846&outputformat=SHAPE-ZIP")
  tmp_zip <- tempfile(fileext = ".zip")
  download.file(ramsar_url, tmp_zip, mode = "wb", quiet = TRUE)
  tmp_dir <- tempfile()
  dir.create(tmp_dir)
  unzip(tmp_zip, exdir = tmp_dir)
  shp <- list.files(tmp_dir, pattern = "\\.shp$", full.names = TRUE)[1]
  baturiya_poly <- st_read(shp, quiet = TRUE)
  message("Ramsar boundary area (ha): ",
          round(as.numeric(st_area(st_transform(baturiya_poly, 32632))) / 10000, 1))
  st_write(baturiya_poly, "data/baturiya_boundary.geojson", delete_dsn = TRUE)
}

# ------------------------------------------------------------------
# 1. Load boundary and project to UTM Zone 32N (metres)
# ------------------------------------------------------------------
baturiya_core <- st_read("data/baturiya_boundary.geojson", quiet = TRUE) |>
  st_transform(32632)

# ------------------------------------------------------------------
# 2. Create the 500 m statutory buffer ring (outside the core park)
# ------------------------------------------------------------------
baturiya_outer <- st_buffer(baturiya_core, dist = 500)
buffer_ring    <- st_difference(baturiya_outer, baturiya_core)
# Drop the copied attribute fields - keep geometry only
buffer_ring <- st_sf(geometry = st_geometry(buffer_ring))
st_write(buffer_ring, "output/baturiya_500m_buffer_ring.gpkg",
         delete_dsn = TRUE)
message("Buffer ring area (ha): ",
        round(as.numeric(st_area(buffer_ring)) / 10000, 1))

# ------------------------------------------------------------------
# 3. Fetch cloud-free dry-season Sentinel-2 L2A bands
# ------------------------------------------------------------------
# FIX vs. the first draft: pick the LEAST-cloudy scene in the
# window, not simply the first item returned by the STAC search.
bbox_wgs84 <- buffer_ring |> st_buffer(1000) |> st_transform(4326) |> st_bbox()

fetch_dry_season_s2 <- function(year, bbox, buffer_utm) {
  s_obj <- stac("https://earth-search.aws.element84.com/v1")
  items <- s_obj |>
    stac_search(
      collections = "sentinel-2-l2a",
      bbox        = as.numeric(bbox),
      datetime    = paste0(year, "-01-15T00:00:00Z/", year, "-03-15T23:59:59Z"),
      limit       = 20
    ) |>
    ext_query(`eo:cloud_cover` < 10) |>
    post_request() |>
    items_fetch()

  if (length(items$features) == 0) {
    stop("No Sentinel-2 scene with <10% cloud found for ", year,
         ". Widen the date window or raise the cloud threshold.")
  }
  # FIX 2 Dec 2026: the buffer spans two Sentinel-2 tiles
  # (32PPU in the west, 32PPV in the east). Picking only the
  # single least-cloudy scene leaves most of the ring blank -
  # Figure 1 showed only the north-east strip for 2024.
  # So pick the least-cloudy scene PER TILE, then mosaic them.
  tile_id <- vapply(items$features, function(f) {
    # id is like S2A_32PPU_20190204_0_L2A - second token is the tile
    strsplit(f$id, "_")[[1]][2]
  }, character(1))
  clouds <- vapply(items$features,
                   function(f) f$properties$`eo:cloud_cover`, numeric(1))
  tiles <- unique(tile_id)
  message(year, ": tiles found: ", paste(tiles, collapse = ", "))

  load_one_tile <- function(item) {
    message(year, ": using ", item$id,
            " (cloud ", round(item$properties$`eo:cloud_cover`, 1), "%)")
    bands <- c("blue", "green", "red", "nir", "swir16", "swir22")
    urls <- sapply(bands, function(b) item$assets[[b]]$href)
    # FIX 1 Dec 2026: B02/B03/B04/B08 are 10 m, B11/B12 (SWIR) are
    # 20 m, so rast() on all six together fails with
    # "[rast] number of rows and/or columns do not match".
    # Load the 10 m bands first, then resample the 20 m SWIR bands
    # to the same 10 m grid with bilinear interpolation.
    r10 <- rast(paste0("/vsicurl/", urls[1:4]))
    names(r10) <- c("B02", "B03", "B04", "B08")
    r20 <- rast(paste0("/vsicurl/", urls[5:6]))
    names(r20) <- c("B11", "B12")
    r20_10 <- resample(r20, r10, method = "bilinear")
    r_stack <- c(r10, r20_10)
    r_crop <- crop(r_stack, project(vect(buffer_utm), crs(r_stack)))
    r_utm  <- project(r_crop, "EPSG:32632", res = 10)
    mask(r_utm, vect(buffer_utm))
  }

  tile_rasters <- lapply(tiles, function(t) {
    idx <- which(tile_id == t)
    best_item <- items$features[[idx[which.min(clouds[idx])]]]
    load_one_tile(best_item)
  })
  if (length(tile_rasters) == 1) {
    return(tile_rasters[[1]])
  }
  # Mosaic the tiles (mean where they overlap - same dry season)
  do.call(mosaic, c(tile_rasters, list(fun = "mean")))
}

# ------------------------------------------------------------------
# 4. Fetch and save 2019 & 2024 rasters
# ------------------------------------------------------------------
s2_2019 <- fetch_dry_season_s2(2019, bbox_wgs84, buffer_ring)
s2_2024 <- fetch_dry_season_s2(2024, bbox_wgs84, buffer_ring)

writeRaster(s2_2019, "output/s2_2019_buffer.tif", overwrite = TRUE)
writeRaster(s2_2024, "output/s2_2024_buffer.tif", overwrite = TRUE)
message("Done. Saved output/s2_2019_buffer.tif and output/s2_2024_buffer.tif")
