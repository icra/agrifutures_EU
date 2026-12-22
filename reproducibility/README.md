# Reproducing the AgriFutures_EU article

This folder reproduces the quantitative results of manuscript v5 and its Supplementary Information. It covers the ranking of mapped crops, present-day validation, future projections of suitability and irrigation, model agreement, the cause of maize suitability loss, and the historical WEI+ overlay for wheat.

## Environment and inputs

```sh
conda env create -f reproducibility/environment.yml
conda activate agrifutures-article
```

Run the commands below from the AgriFutures_EU repository root. The entry point also accepts `--root`, `--inputs`, `--output` and `--geofiles` for installations with different layouts.

1. Prepare the R model outputs following the [project README](../README.md). For a clean installation, the R workflow creates the 1 km project grid, obtains the 2022 crop map and runs the Papadakis and irrigation models for all five CMIP6 models. The R package access requirement in the project README still applies when regenerating these model outputs. The paper calculations can start from an existing copy of the raster outputs. They use `crop_nbr/class_{211,212,216,213}_*.tif`, `climate_classifications/*_*.tif` and `climate_classifications/legend.csv` in the `geofiles` directory. The script looks under `results/geofiles` and `results/results/geofiles`.
2. The 10 m inputs are `data/crops/raw/EU_CropMap_22_v1_stratum_EU27-HR.tif` and `EuroCropMap2022.qml`. The paper counts pixels on the project grid and groups classes 211 and 212 as wheat before ranking the crops.
3. Download the public validation and WEI+ inputs. The downloader also retrieves the GISCO 10M country outlines for plotting.

   ```sh
   python reproducibility/reproduce.py --stages inputs
   ```

   The default input directory is `data/article-reproduction/`. You can supply local copies instead:

   | File | Source and scope |
   | --- | --- |
   | `dun_2022.gpkg` | [DUN-SIGPAC 2022 GeoPackage](https://agricultura.gencat.cat/ca/ambits/desenvolupament-rural/sigpac/mapa-cultius/index.html), layer `Cultius_DUN2022`. |
   | `rpg_reims.json` | [IGN Géoplateforme WFS](https://data.geopf.fr/wfs/ows), RPG 2022 graphical parcels for the three cereals in the 60 × 60 km Reims window. The downloader writes a JSON object with `features` and `extent` in EPSG:3035. |
   | `wei_q2_1991_2019.json` | [EEA archived quarterly WEI+ service](https://water.discomap.eea.europa.eu/arcgis/rest/services/WaterExploitationIndex/csi018_wei/MapServer/2), the April–June records in 1991–2019. |
   | `wei_subbasins_3035.geojson` | Sub-basin polygons from the same EEA service, keyed by `SB_Code`, in EPSG:3035. |

4. For validation from the source records, provide the legacy crop workbook as `data/cultius_Climes_Kc.xlsx` or pass its location with `--original-profiles`. This is needed for the comparison with the old crop profiles. The fused workbook is [tracked under `inst/`](../inst/cultius_Climes_Kc_fusionats.xlsx). To regenerate the tables and figures from model rasters while reusing the published present-day validation, add `--use-published-validation`. This option uses the repository's [aggregate CSV files](../supplementary-data/README.md) and skips the raw parcel and legacy workbook processing. If you use this option with the `inputs` stage, only the WEI+ and plotting boundaries are downloaded.

## Run and inspect the outputs

```sh
python reproducibility/reproduce.py
```

The default run executes `areas validation projections wei tables figures verify`, in that order. To run selected steps with existing intermediate files, use `--stages`. For example:

```sh
python reproducibility/reproduce.py --stages tables figures verify
```

Outputs go to `results/article-reproduction/`. The `--output` option lets you specify a different directory. Each selected step reads the current inputs and regenerates its outputs. The crop scan reads a large raster and can take several minutes. Use `--workers 2` on a machine with limited RAM.

| Stage | Script | Main outputs |
| --- | --- | --- |
| `inputs` | [download_inputs.py](download_inputs.py) | Public parcel, WEI+ and map inputs. |
| `areas` | [crop_areas.py](crop_areas.py) | 10 m crop counts per 1 km cell and a crop ranking, under `intermediate/`. |
| `validation` | [baseline_validation.py](baseline_validation.py) | EU, Catalonia and Reims area tables, exclusion criteria, declared irrigation and legacy profile sensitivity, under `validation/`. |
| `projections` | [projections.py](projections.py) | Results per model, transition matrices, exact model vote counts, paired irrigation changes and maize summer-type diagnostics, under `intermediate/`. |
| `wei` | [water_stress.py](water_stress.py) | Wheat overlap by sub-basin, threshold sensitivity and the four categories used in Fig. 3, under `intermediate/`. |
| `tables` | [tables.py](tables.py) | Main Tables 1–2 and Supplementary Tables 1–3 as CSV, plus per-model results, agreement and transition source data, under `tables/`. Supplementary Table 3 has two panels and two CSV files. |
| `figures` | [figures.py](figures.py) | Main Figs. 1–3 and Supplementary Figs. 1–3 as PNG, under `figures/`. |
| `verify` | [verify.py](verify.py) | Compares recalculated results with the published CSV and checks the manuscript's headline values. |

The WEI+ overlay uses the centre of each 1 km cell, the April–June WEI+ series from 1991–2019 and a minimum of 24 valid years. Stress is recurrent when WEI+ exceeds 20% in at least half the available years. The code reports crop hectares, using the original 10 m wheat counts within the qualifying 1 km cells. The maize diagnosis counts mutually exclusive combinations of failed Papadakis criteria over the hectares that actually change from either suitable class to unsuitable. These denominator choices are used consistently in the table and figure calculations.

For a reproducible snapshot, retain the exact inputs used for a run. External catalogues and computed data products can be revised. The six [published CSV files](https://github.com/icra/agrifutures_EU/tree/9a9e55318f2d89f4ccd52135750606663f417510/supplementary-data) correspond to the data version used to check the paper. Plot appearance can vary slightly with the fonts and rendering libraries installed.

The manuscript reproduction was verified using the original 10 m crop map, existing R model rasters, the DUN and RPG extracts and the archived EEA series. The six checked CSV reproduce the published values within rounding tolerance. The rerun reproduced 1,019,183.59 ha of wheat in sub-basins with recurrent spring water stress and the 99.95% median share of maize suitability loss explained solely by warm gossypium. The Python scripts were tested with Python 3.12, GDAL 3.11.3, NumPy 1.26.4 and Shapely 2.0.6.
