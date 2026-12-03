# 02_classify_change.R
# Baturiya Wetland 500 m buffer assessment, 2019-2024
# Purpose: add spectral indices, train a Random Forest on the
# 2024 training polygons (data/training_polygons.gpkg, made in QGIS),
# classify 2019 and 2024, build the transition table in hectares,
# and export violation polygons as GeoPackages.
# Run AFTER 01_fetch_sentinel2.R and AFTER drawing training polygons.
# Classes: 1 Built-Up, 2 Cropland, 3 Bare/Excavated,
#          4 Natural Vegetation, 5 Water/Wetland
# Pixel size is 10 m, so 1 pixel = 100 m2 = 0.01 ha.

library(sf)
library(terra)
library(ranger)
library(dplyr)

dir.create("output", showWarnings = FALSE)

s2_2019 <- rast("output/s2_2019_buffer.tif")
s2_2024 <- rast("output/s2_2024_buffer.tif")

# FIX 2 Dec 2026: 2019 is tile 32PPU, 2024 is tile 32PPV, so the two
# rasters have different extents. Extend each to the other's extent
# (extend only ever expands, so doing both gives the union extent;
# same 10 m UTM grid, so no resampling of values is needed) so
# that (lc_2019 * 10) + lc_2024 later does not fail with
# "extents do not match". Areas covered by only one year stay NA.
s2_2019 <- extend(s2_2019, s2_2024)
s2_2024 <- extend(s2_2024, s2_2019)

# ------------------------------------------------------------------
# 1. Spectral indices (NDBI, UI, NDVI, BSI, MNDWI)
# ------------------------------------------------------------------
calc_indices <- function(r) {
  ndbi  <- (r$B11 - r$B08) / (r$B11 + r$B08)
  ui    <- (r$B12 - r$B08) / (r$B12 + r$B08)
  ndvi  <- (r$B08 - r$B04) / (r$B08 + r$B04)
  bsi   <- ((r$B11 + r$B04) - (r$B08 + r$B02)) / ((r$B11 + r$B04) + (r$B08 + r$B02))
  mndwi <- (r$B03 - r$B11) / (r$B03 + r$B11)
  out   <- c(r, ndbi, ui, ndvi, bsi, mndwi)
  names(out)[7:11] <- c("NDBI", "UI", "NDVI", "BSI", "MNDWI")
  out
}

stack_2019 <- calc_indices(s2_2019)
stack_2024 <- calc_indices(s2_2024)

# ------------------------------------------------------------------
# 2. Train Random Forest on 2024 training polygons
# ------------------------------------------------------------------
train_poly <- vect("data/training_polygons.gpkg") |> project("EPSG:32632")
train_df   <- terra::extract(stack_2024, train_poly, df = TRUE) |>
  mutate(class_id = as.factor(train_poly$class_id[ID])) |>
  select(-ID) |>
  na.omit()

stopifnot("No training samples extracted - check training_polygons.gpkg" =
            nrow(train_df) > 0)
message("Training samples: ", nrow(train_df),
        " | classes: ", paste(sort(unique(train_df$class_id)), collapse = ", "))

rf_model <- ranger(class_id ~ ., data = train_df, num.trees = 300,
                   importance = "impurity")
print(rf_model)

# ------------------------------------------------------------------
# 3. Predict 2019 & 2024 land cover
# ------------------------------------------------------------------
# FIX vs. the first draft: ranger::predict() returns a list, so
# terra::predict() needs an explicit fun that extracts $predictions.
rf_predict <- function(model, data) {
  predict(model, data)$predictions
}

lc_2019 <- predict(stack_2019, rf_model, fun = rf_predict, na.rm = TRUE)
lc_2024 <- predict(stack_2024, rf_model, fun = rf_predict, na.rm = TRUE)
# Convert the factor predictions to integer class codes 1-5
lc_2019 <- as.int(lc_2019)
lc_2024 <- as.int(lc_2024)

writeRaster(lc_2019, "output/lc_2019_buffer.tif", overwrite = TRUE)
writeRaster(lc_2024, "output/lc_2024_buffer.tif", overwrite = TRUE)

# ------------------------------------------------------------------
# 4. 2019-2024 transition table (hectares)
# ------------------------------------------------------------------
# Safety net: if the two classified rasters still differ in extent
# or origin, align 2024 to 2019 (nearest neighbour, class codes).
if (!compareGeom(lc_2019, lc_2024, stopOnError = FALSE)) {
  lc_2024 <- resample(lc_2024, lc_2019, method = "near")
}
transition_rast <- (lc_2019 * 10) + lc_2024
class_labels    <- c("Built-Up", "Cropland", "Bare / Excavated",
                     "Natural Vegetation", "Water / Wetland")

transition_table <- freq(transition_rast) |>
  as.data.frame() |>
  mutate(
    From_Class = class_labels[floor(value / 10)],
    To_Class   = class_labels[value %% 10],
    Area_Ha    = round(count * 0.01, 2)
  ) |>
  filter(!is.na(From_Class), !is.na(To_Class), From_Class != To_Class) |>
  select(From_Class, To_Class, Area_Ha) |>
  arrange(desc(Area_Ha))

# Also save the full table (including no-change) for the report
full_table <- freq(transition_rast) |>
  as.data.frame() |>
  mutate(
    From_Class = class_labels[floor(value / 10)],
    To_Class   = class_labels[value %% 10],
    Area_Ha    = round(count * 0.01, 2)
  ) |>
  filter(!is.na(From_Class), !is.na(To_Class)) |>
  select(From_Class, To_Class, Area_Ha) |>
  arrange(desc(Area_Ha))
write.csv(full_table, "output/transition_table_full_2019_2024.csv",
          row.names = FALSE)
write.csv(transition_table, "output/transition_table_2019_2024.csv",
          row.names = FALSE)
print(head(transition_table, 10))

# Class totals per year, for the report
for (yr in c(2019, 2024)) {
  lc <- if (yr == 2019) lc_2019 else lc_2024
  totals <- freq(lc) |> as.data.frame() |>
    mutate(Class = class_labels[value], Area_Ha = round(count * 0.01, 2)) |>
    select(Class, Area_Ha)
  write.csv(totals, paste0("output/class_totals_", yr, ".csv"), row.names = FALSE)
  print(totals)
}

# ------------------------------------------------------------------
# 5. Export violation polygons
#    Built-up: not built-up in 2019, built-up in 2024, >= 300 m2
#    Farms:    vegetation/water in 2019, cropland in 2024, >= 500 m2
#    Borrow pits: vegetation/water in 2019, bare in 2024, >= 300 m2
# ------------------------------------------------------------------
export_violations <- function(binary_rast, min_m2, out_path) {
  # FIX 2 Dec 2026: the value column from as.polygons() is not
  # always called "lyr.1" in this terra version, so name it
  # explicitly first, then filter on that name.
  names(binary_rast) <- "is_change"
  polys <- as.polygons(binary_rast, dissolve = TRUE) |>
    st_as_sf() |>
    filter(is_change == 1) |>
    st_cast("POLYGON") |>
    mutate(area_m2 = as.numeric(st_area(geometry))) |>
    filter(area_m2 >= min_m2)
  if (nrow(polys) == 0) {
    message("No polygons >= ", min_m2, " m2 for ", out_path)
    return(invisible(NULL))
  }
  st_write(polys, out_path, delete_dsn = TRUE)
  message(nrow(polys), " polygons saved to ", out_path)
}

export_violations((lc_2019 != 1) & (lc_2024 == 1), 300,
                  "output/illegal_buildings_2019_2024.gpkg")
export_violations((lc_2019 %in% c(4, 5)) & (lc_2024 == 2), 500,
                  "output/illegal_farms_2019_2024.gpkg")
export_violations((lc_2019 %in% c(4, 5)) & (lc_2024 == 3), 300,
                  "output/borrow_pits_2019_2024.gpkg")
message("Done.")
