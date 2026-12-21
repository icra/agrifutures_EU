# Supplementary data

These CSV files contain aggregated results for wheat, maize and barley. The study domain is the European coverage of the EU-27 in EUCROPMAP 2022. Baseline suitability uses the 1991–2020 climatology. Projection data use the fixed 2022 crop footprint. Files use comma-separated UTF-8 text with a decimal point.

| File | Contents |
| --- | --- |
| `present_suitability_validation.csv` | Area and baseline validation by crop for EUCROPMAP, the Catalan DUN-SIGPAC register and the 60 km × 60 km window around Reims from RPG. The denominator for `unsuitable_pct_of_assessed` is the area of that crop assessed in the same source. |
| `catalonia_declared_irrigation.csv` | Baseline suitability by crop and declared rainfed or irrigated management. The denominator for each suitability percentage is the assessed area of that crop and declared regime. |
| `present_exclusion_criteria.csv` | Mutually exclusive Papadakis exclusion criteria by crop and source. Percentages use the area of that crop classified as unsuitable in the same source. |
| `present_profile_sensitivity.csv` | Area by crop and pair of original and fused suitability classes on the EUCROPMAP footprint. |
| `projections_by_climate_model.csv` | Model-specific area and water results for SSP2-4.5 and SSP5-8.5 at 2041–2060 and 2081–2100. Rows marked `all three cereals` aggregate crop areas and irrigation volumes within a model. The projected water requirement per hectare is paired across baseline and future on hectares assigned to the irrigation-dependent class in both periods. |
| `agreement_maps_5km.csv` | Figure 2 and cumulative agreement map data for SSP5-8.5 in 2081–2100. Each record gives the centre of a 5 km display cell in EPSG:3035 and the hectares from its 1 km cells where exactly three, four or five models agreed on the stated transition. Add the columns for four and five models to reproduce Figure 2. Add all three area columns for the threshold of at least three models. Cells with zero area across these categories are omitted. |

The regional tables report aggregated hectares. The agreement grid is derived from the mapped crop footprint and modelled projections.

Data source documentation is available in the [project README](../README.md).
