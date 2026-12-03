# Baturiya Wetland 500 m Buffer Assessment, 2019–2024

Peri-urban expansion and buffer-zone pressures in Hadejia Wetlands National Park (Baturiya), Jigawa State, Nigeria. A 5-year Sentinel-2 spatial assessment, with a technical note.

Author: Yusuf Abdulhamid Idriss

## What this is

- **Study area:** the 500 m statutory buffer ring around the Baturiya Wetland core (Ramsar Site No. 1752, ~101,095 ha, Hadejia-Nguru floodplain). Buffer ring area: 7,638.7 ha.
- **Data:** cloud-free dry-season (Jan–Mar) Sentinel-2 Level-2A, 10 m, 2019 and 2024. The buffer spans two Sentinel-2 tiles (32PPU west, 32PPV east), so the least-cloudy scene was taken per tile for each year and the two tiles were mosaicked.
- **Method:** spectral indices (NDVI, NDBI, UI, BSI, MNDWI) + supervised Random Forest (300 trees, out-of-bag error about 16.2%), 5 classes: Built-Up, Cropland, Bare/Excavated, Natural Vegetation, Water/Wetland.
- **Outputs:** transition table in hectares, violation polygons (new buildings ≥300 m², new farms ≥500 m², borrow pits ≥300 m²), Figure 1 map, and a 4-page PDF technical note.

## Key findings (2019–2024)

- Natural vegetation: 2,645.44 ha → 1,982.26 ha, a net loss of 663.18 ha (−25%)
- Bare / excavated: 4,835.92 ha → 5,296.73 ha (+460.81 ha)
- Built-up: 140.75 ha → 195.12 ha (+54.37 ha, +39%)
- Cropland: 131.97 ha → 146.83 ha (+14.86 ha)
- Water / wetland: 82.39 ha → 215.43 ha (+133.04 ha) — treat with caution, part of this is likely wet vegetation misread as water
- Largest single transition: natural vegetation → bare / excavated, 792.35 ha
- Violation polygons: 632 new built-up, 233 new farm, 2,205 new bare / excavated polygons (counts, not areas — the bare count includes many small fragments)

## Folder structure

```
.
├── data/       # Boundary (Ramsar Site 1752 GeoJSON)
├── R/          # 01_fetch_sentinel2.R, 02_classify_change.R, 03_plot_figures.R
├── output/     # Figure 1, transition and class-total tables (large rasters and GeoPackages are not committed — see .gitignore)
└── report/     # Quarto (.qmd) and final PDF technical note
```

## How to run (Windows, RStudio)

1. Install R, RStudio, QGIS, and Quarto (bundled with modern RStudio).
2. Open this folder as an RStudio Project (`baturiya-buffer-2019-2024.Rproj`).
3. Install packages once:
   ```r
   install.packages(c("sf", "terra", "rstac", "ranger", "dplyr", "tidyr",
                      "ggplot2", "tidyterra", "patchwork", "osmdata", "knitr"))
   ```
4. Run in order: `R/01_fetch_sentinel2.R` → draw training polygons in QGIS → `R/02_classify_change.R` → `R/03_plot_figures.R` → Render `report/baturiya_technical_note.qmd` to PDF (needs TinyTeX: `quarto install tinytex`).

## Boundary

The boundary is the authoritative Ramsar Sites Information Service shapefile for Site 1752 (WDPA 903105): 1 valid polygon, 117 vertices, area 101,094.7 ha, matching the official 101,095 ha. OpenStreetMap has no Baturiya protected-area polygon, so the OSM route was not used. The Ramsar boundary is a protected-area boundary, not a surveyed beacon line — verify against gazetted beacon coordinates before use in enforcement.

## Training polygons (QGIS)

Load `output/s2_2024_buffer.tif` (Red = B04, Green = B03, Blue = B02) with a satellite basemap. Create `data/training_polygons.gpkg` (Polygon, EPSG:32632, integer field `class_id`). Draw small polygons per class: 1 Built-Up, 2 Cropland, 3 Bare/Excavated, 4 Natural Vegetation, 5 Water/Wetland. Training set used here: 86,109 pixels across all five classes.

## Known limitations

- The Random Forest is trained on 2024 polygons and applied back to 2019; 2019 accuracy is not directly validated.
- Dry-season imagery alone can confuse bare soil, harvested cropland and wetland margins.
- The water / wetland increase should be treated with particular caution (see note).

## Licence / reuse

Code and note are the author's own work. Sentinel-2 data: Copernicus / ESA. Boundary data: Ramsar Sites Information Service, Site 1752.
