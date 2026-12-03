# 03_plot_figures.R
# Baturiya Wetland 500 m buffer assessment, 2019-2024
# Purpose: Figure 1 - (A) 2024 land cover in the 500 m buffer ring,
# (B) 2019-2024 encroachment hotspots (new built-up, new cropland,
# new bare/excavated on former vegetation/wetland).
# This is the code that was missing from the first plan draft.
# Run AFTER 02_classify_change.R.
# Output: output/Figure1_Baturiya_Buffer_Assessment.png

library(sf)
library(terra)
library(ggplot2)
library(tidyterra)
library(patchwork)
library(dplyr)

dir.create("output", showWarnings = FALSE)

lc_2024 <- rast("output/lc_2024_buffer.tif")
lc_2019 <- rast("output/lc_2019_buffer.tif")
# FIX 2 Dec 2026: the classified rasters are integer (continuous
# to ggplot2), so scale_fill_manual() fails with "Continuous value
# supplied to a discrete scale". Make them categorical factors first.
lc_2024 <- as.factor(lc_2024)
lc_2019 <- as.factor(lc_2019)
core    <- st_read("data/baturiya_boundary.geojson", quiet = TRUE) |>
  st_transform(32632)
ring    <- st_read("output/baturiya_500m_buffer_ring.gpkg", quiet = TRUE)

# Class colours and labels - keep the same in both panels
class_cols <- c("1" = "#d73027",  # Built-Up - red
                "2" = "#fdae61",  # Cropland - orange
                "3" = "#ffffbf",  # Bare / Excavated - pale yellow
                "4" = "#1a9850",  # Natural Vegetation - green
                "5" = "#2166ac")  # Water / Wetland - blue
class_labs <- c("1" = "Built-Up", "2" = "Cropland",
                "3" = "Bare / Excavated", "4" = "Natural Vegetation",
                "5" = "Water / Wetland")

# Panel A: 2024 land cover
p_a <- ggplot() +
  geom_spatraster(data = lc_2024) +
  scale_fill_manual(values = class_cols, labels = class_labs,
                    name = "Land cover, 2024", na.value = "transparent") +
  geom_sf(data = core, fill = NA, colour = "black", linewidth = 0.6) +
  geom_sf(data = ring, fill = NA, colour = "black", linewidth = 0.4,
          linetype = "dashed") +
  labs(title = "A. Land cover in the 500 m buffer, 2024",
       x = "Longitude", y = "Latitude") +
  coord_sf() +
  theme_minimal(base_size = 9)

# Panel B: encroachment hotspots 2019-2024
# 1 = new built-up, 2 = new cropland, 3 = new bare, 0 = no encroachment
change <- ifel((lc_2019 != 1) & (lc_2024 == 1), 1,
               ifel((lc_2019 %in% c(4, 5)) & (lc_2024 == 2), 2,
                    ifel((lc_2019 %in% c(4, 5)) & (lc_2024 == 3), 3, 0)))
change <- mask(change, vect(ring))
# 0 = no encroachment: turn it to NA so it is transparent, then
# make the hotspot raster categorical too, for the same reason as above.
change[change == 0] <- NA
change <- as.factor(change)
writeRaster(change, "output/change_hotspots_2019_2024.tif", overwrite = TRUE)

hot_cols <- c("1" = "#d73027", "2" = "#fdae61", "3" = "#a50026")
hot_labs <- c("1" = "New built-up", "2" = "New cropland",
              "3" = "New bare / excavated")
p_b <- ggplot() +
  geom_spatraster(data = change) +
  scale_fill_manual(values = hot_cols, labels = hot_labs,
                    name = "Encroachment, 2019-2024",
                    na.value = "transparent") +
  geom_sf(data = core, fill = NA, colour = "black", linewidth = 0.6) +
  geom_sf(data = ring, fill = NA, colour = "black", linewidth = 0.4,
          linetype = "dashed") +
  labs(title = "B. Encroachment hotspots, 2019-2024",
       subtitle = "Solid line = park core boundary; dashed = 500 m buffer edge",
       x = "Longitude", y = "Latitude") +
  coord_sf() +
  theme_minimal(base_size = 9)

fig <- (p_a / p_b) +
  plot_annotation(
    title = "Peri-urban expansion in the 500 m buffer of Baturiya Wetland, 2019-2024",
    caption = "Source: Sentinel-2 L2A, dry season (Jan-Mar), 10 m; Random Forest classification. Boundary: Ramsar Sites Information Service, Site 1752 (WDPA 903105).")

ggsave("output/Figure1_Baturiya_Buffer_Assessment.png", fig,
       width = 8.5, height = 10, dpi = 300)
message("Saved output/Figure1_Baturiya_Buffer_Assessment.png")
