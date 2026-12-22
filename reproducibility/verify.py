"""Verify the documented results against the manuscript's published tables."""
import json
import math

import numpy as np

from common import read_csv

PUBLISHED = {
    "present_suitability_validation.csv": ("dataset","crop"),
    "present_exclusion_criteria.csv": ("dataset","crop","exclusion_criterion"),
    "catalonia_declared_irrigation.csv": ("crop","declared_regime"),
    "present_profile_sensitivity.csv": ("crop","original_profile_class","fused_profile_class"),
    "projections_by_climate_model.csv": ("crop","climate_model","scenario","horizon"),
    "agreement_maps_5km.csv": ("crop","transition","easting_center_epsg3035_m","northing_center_epsg3035_m"),
}


def compare(path,reference,keys):
    actual={tuple(r[k] for k in keys):r for r in read_csv(path)}
    expected={tuple(r[k] for k in keys):r for r in read_csv(reference)}
    if actual.keys()!=expected.keys():
        raise ValueError(f"{path.name} has different records: {list(actual.keys()^expected.keys())[:5]}")
    for key, row in expected.items():
        check=actual[key]
        for field,val in row.items():
            got=check[field]
            if got==val:
                continue
            try:
                match=math.isclose(float(got),float(val),rel_tol=1e-10,abs_tol=2e-5)
            except ValueError:
                match=False
            if not match:
                raise ValueError(f"{path.name}, {key}, {field}: calculated {got!r}; expected {val!r}")
    print(f"Matches published data: {path.name}",flush=True)


def run(root,work,validation,tables,figures):
    published=root/"supplementary-data"
    for filename,keys in PUBLISHED.items():
        folder=tables if filename in ("projections_by_climate_model.csv","agreement_maps_5km.csv") else validation
        compare(folder/filename,published/filename,keys)

    reported=json.loads((tables/"reported_results.json").read_text(encoding="utf-8"))
    assert math.isclose(reported["wheat_total_consensus_ha"],3976497.42,abs_tol=.01)
    assert math.isclose(reported["wheat_recurrent_wei_ha"],1019183.59,abs_tol=.01)
    assert math.isclose(reported["wheat_without_wei_ha"],129226.30,abs_tol=.01)
    assert round(reported["maize_warm_gossypium_only_pct"]["median"],2)==99.95
    baseline=read_csv(validation/"present_suitability_validation.csv")
    for source, target in [("DUN-SIGPAC",292630.377986),("RPG",125302.018604)]:
        total=sum(float(r["assessed_ha"]) for r in baseline if source in r["dataset"])
        assert abs(total-target)<1e-4
    a=np.load(work/"agreement.npz")
    assert math.isclose((a["maize_loss_4"]+a["maize_loss_5"]).sum(),5856730.27,abs_tol=.01)
    for name in ("figure_1","figure_2","figure_3","supplementary_figure_1","supplementary_figure_2","supplementary_figure_3"):
        assert (figures/f"{name}.png").stat().st_size>10000,name
    print("All six figures and the manuscript headline statistics verified.",flush=True)
