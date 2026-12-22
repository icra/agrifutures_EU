"""Create the manuscript tables, supplementary tables and figure source data."""
import json
import statistics

import numpy as np

from common import CROPS, LATE_HIGH, SCENARIOS, read_csv, write_csv, write_json

PROJECTION_COLUMNS = {
    "assessed": "paired_assessed_ha",
    "baseline_suitable": "baseline_suitable_ha",
    "baseline_rainfed": "baseline_suitable_rainfed_ha",
    "rainfed": "future_suitable_rainfed_ha",
    "irrigated": "future_suitable_with_irrigation_ha",
    "loss": "becomes_unsuitable_ha",
    "new_irrigation": "rainfed_to_irrigation_dependent_ha",
    "gain": "becomes_suitable_ha",
    "retained_suitable": "retains_suitability_ha",
    "retained_irrigated": "retains_irrigation_dependent_suitability_ha",
    "baseline_water": "baseline_irrigation_m3_per_year",
    "future_water": "future_irrigation_m3_per_year",
    "net_water": "net_irrigation_change_m3_per_year",
    "retained_water_baseline": "baseline_irrigation_on_retained_area_m3_per_year",
    "retained_water_future": "future_irrigation_on_retained_area_m3_per_year",
    "existing_water_change": "irrigation_change_on_retained_area_m3_per_year",
    "entry_from_rainfed": "future_irrigation_from_rainfed_area_m3_per_year",
    "entry_from_unsuitable": "future_irrigation_from_unsuitable_area_m3_per_year",
    "exit_water": "baseline_irrigation_on_area_leaving_class_m3_per_year",
    "exit_to_not_suitable": "baseline_irrigation_on_area_becoming_unsuitable_m3_per_year",
    "exit_to_rainfed": "baseline_irrigation_on_area_becoming_rainfed_m3_per_year",
}


def format_interval(values, divider, signed=False):
    first,median,third=(v/divider for v in values[1:4])
    fmt="+.2f" if signed else ".2f"
    return f"{median:{fmt}} ({first:{fmt}} to {third:{fmt}})"


def run(work,validation,out):
    out.mkdir(parents=True,exist_ok=True)
    stats=json.loads((work/"projection_metrics.json").read_text(encoding="utf-8"))
    write_csv(out/"table_1.csv",[
        dict(scenario=scenario,horizon=period,
             becomes_irrigation_dependent_mha=format_interval(stats[k]["total"]["stats"]["new_irrigation"],1e6),
             becomes_unsuitable_mha=format_interval(stats[k]["total"]["stats"]["loss"],1e6),
             net_irrigation_change_km3_per_year=format_interval(stats[k]["total"]["stats"]["net_water"],1e9,True))
        for k,(scenario,period) in SCENARIOS.items()])
    observed=read_csv(validation/"present_suitability_validation.csv")
    lookup={(r["crop"],r["dataset"].split()[0]):r for r in observed}
    write_csv(out/"table_2.csv",[
        dict(crop=c.capitalize(),
             eu_assessed_mha=f'{float(lookup[c,"EUCROPMAP"]["assessed_ha"])/1e6:.2f}',
             eu_unsuitable_pct=f'{float(lookup[c,"EUCROPMAP"]["unsuitable_pct_of_assessed"]):.2f}',
             catalonia_assessed_ha=f'{float(lookup[c,"DUN-SIGPAC"]["assessed_ha"]):,.0f}',
             catalonia_unsuitable_ha=f'{float(lookup[c,"DUN-SIGPAC"]["unsuitable_ha"]):.2f}',
             reims_assessed_ha=f'{float(lookup[c,"RPG"]["assessed_ha"]):,.0f}',
             reims_unsuitable_ha=f'{float(lookup[c,"RPG"]["unsuitable_ha"]):.2f}')
        for c in CROPS])
    write_csv(out/"supplementary_table_1.csv",observed)
    write_csv(out/"supplementary_table_2.csv",read_csv(validation/"catalonia_declared_irrigation.csv"))
    write_csv(out/"supplementary_table_3a.csv",read_csv(validation/"present_exclusion_criteria.csv"))
    profile=read_csv(validation/"present_profile_sensitivity.csv")
    sensitivity=[]
    for crop in CROPS:
        rows=[r for r in profile if r["crop"]==crop and r["original_profile_class"]!="not assessed"]
        def area(predicate):
            return sum(float(r["area_ha"]) for r in rows if predicate(r))
        assessed=area(lambda _:True)
        sensitivity.append(dict(crop=crop,
            suitable_original_pct=round(100*area(lambda r:r["original_profile_class"]!="unsuitable")/assessed,2),
            suitable_fused_pct=round(100*area(lambda r:r["fused_profile_class"]!="unsuitable")/assessed,2),
            unsuitable_to_rainfed_ha=round(area(lambda r:r["original_profile_class"]=="unsuitable" and r["fused_profile_class"]=="suitable under rainfed conditions"),2),
            unsuitable_to_irrigation_ha=round(area(lambda r:r["original_profile_class"]=="unsuitable" and r["fused_profile_class"]=="suitable with irrigation"),2)))
    write_csv(out/"supplementary_table_3b.csv",sensitivity)

    write_csv(out/"projections_by_climate_model.csv",(
        dict(crop=crop if crop!="total" else "all three cereals",climate_model=m["model"],scenario=scenario,horizon=horizon,
             **{name:round(m[key],6) for key,name in PROJECTION_COLUMNS.items()},
             rainfed_to_irrigation_dependent_pct_of_baseline_suitable=round(100*m["new_irrigation"]/m["baseline_suitable"],6),
             becomes_unsuitable_pct_of_baseline_suitable=round(100*m["loss"]/m["baseline_suitable"],6),
             retained_area_irrigation_change_m3_per_ha_per_year=round(m["existing_water_change"]/m["retained_irrigated"],6)
             if m["retained_irrigated"] else "")
        for key,(scenario,horizon) in SCENARIOS.items() for crop in (*CROPS,"total") for m in stats[key][crop]["individual"]))
    a=np.load(work/"agreement.npz")
    west,_,_,north=a["extent"]
    agreement=[]
    for crop,key,transition in (("wheat","wheat_new","rainfed to irrigation dependent"),("maize","maize_loss","suitable to unsuitable")):
        values=[a[f"{key}_{n}"] for n in (3,4,5)]
        r,c=np.nonzero(sum(values))
        agreement.extend(dict(crop=crop,transition=transition,scenario=SCENARIOS[LATE_HIGH][0],horizon=SCENARIOS[LATE_HIGH][1],
                     easting_center_epsg3035_m=int(west+2500+5000*x),northing_center_epsg3035_m=int(north-2500-5000*y),
                     **{f"area_exactly_{n}_models_ha":round(values[i][y,x],2) for i,n in enumerate((3,4,5))})
                     for y,x in zip(r,c))
    write_csv(out/"agreement_maps_5km.csv",agreement)

    matrices=json.loads((work/"transition_matrices.json").read_text(encoding="utf-8"))
    classes=("unsuitable","suitable under rainfed conditions","suitable with irrigation")
    write_csv(out/"transition_matrices_by_model.csv",[
        dict(crop=crop,scenario=scenario,horizon=horizon,climate_model=model["model"],baseline_class=source,
             future_class=target,area_ha=round(model["transition_ha"][i][j],2))
        for crop in CROPS for key,(scenario,horizon) in SCENARIOS.items() for model in matrices[crop][key]
        for i,source in enumerate(classes) for j,target in enumerate(classes)])

    wei=json.loads((work/"wei_summary.json").read_text(encoding="utf-8"))
    maize=json.loads((work/"maize_loss_diagnostics.json").read_text(encoding="utf-8"))
    rows=maize[LATE_HIGH]["models"]
    hot=[100*r["warm_gossypium_only_ha"]/r["total_ha"] for r in rows]
    write_json(out/"reported_results.json",dict(
        maize_warm_gossypium_only_pct=dict(median=statistics.median(hot),minimum=min(hot),maximum=max(hot)),
        wheat_recurrent_wei_ha=wei["recurrent"],wheat_recurrent_wei_pct=100*wei["recurrent"]/wei["total"],
        wheat_recurrent_wei_pct_of_covered=100*wei["recurrent"]/wei["covered"],
        wheat_total_consensus_ha=wei["total"],wheat_without_wei_ha=wei["unclassified"]))
