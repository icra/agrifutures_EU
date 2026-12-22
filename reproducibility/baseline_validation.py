"""Reproduce the EUCROPMAP, Catalonia and Reims baseline checks."""
from collections import defaultdict
import json

import numpy as np
from osgeo import ogr, osr
import shapely

from common import (
    BASELINE, CLASS_NAMES, CROPS, GROUPS, LEGACY_ROWS, REIMS, RPG_CODES, SOURCE_CODES,
    Suitability, criteria_name, grid_path, open_raster, workbook_rows, write_csv,
)

EU = "EUCROPMAP 2022 (EU-27 study area)"
CATALONIA = "DUN-SIGPAC 2022 (Catalonia)"
REIMS_SOURCE = "RPG 2022 (Reims window)"
CROP_BY_CODE = {SOURCE_CODES[i]:crop for crop in CROPS for i in GROUPS[crop]}
DUN_CODES = {"BLAT TOU":211,"BLAT DUR":212,"BLAT DE MORO":216,"ORDI":213}


def describe(states):
    total = states.sum()
    assessed = states[1:].sum()
    return dict(total_ha=round(float(total),6),assessed_ha=round(float(assessed),6),
                unassessed_ha=round(float(states[0]),6),unsuitable_ha=round(float(states[1]),6),
                suitable_rainfed_ha=round(float(states[2]),6),suitable_with_irrigation_ha=round(float(states[3]),6),
                assessed_pct=round(float(100*assessed/total),6) if total else "",
                unsuitable_pct_of_assessed=round(float(100*states[1]/assessed),6) if assessed else "")


def baseline_eu(signature, suitability, counts, legacy):
    matrices=np.zeros((len(CROPS),4,4))
    reasons=np.zeros((len(CROPS),8))
    for i,crop in enumerate(CROPS):
        state, flags=suitability.rules[crop]
        for j in GROUPS[crop]:
            current=state[signature]
            original=legacy[SOURCE_CODES[j]][signature]
            mass=counts[j].ravel()/100
            matrix=np.bincount((original*4+current).ravel(),weights=mass,minlength=16).reshape(4,4)
            assert np.isclose(matrix.sum(),mass.sum(),rtol=0,atol=1e-5)
            failures=current==1
            by_reason=np.bincount(flags[signature[failures]],weights=counts[j][failures].astype(float)/100,minlength=8)
            matrices[i]+=matrix
            reasons[i]+=by_reason
    # The raw pixel counts are integral centihectares.
    return matrices.round(2),reasons.round(2)


def catalan_fields(path, crs):
    ogr.UseExceptions()
    dataset=ogr.Open(str(path))
    layer=dataset.GetLayerByName("Cultius_DUN2022")
    if layer is None:
        raise ValueError(f"{path} lacks the Cultius_DUN2022 layer")
    layer.SetAttributeFilter("Cultiu IN ("+",".join(f"'{k}'" for k in DUN_CODES)+")")
    original=layer.GetSpatialRef().Clone()
    target=crs.Clone()
    for ref in (original,target):
        ref.SetAxisMappingStrategy(osr.OAMS_TRADITIONAL_GIS_ORDER)
    transform=osr.CoordinateTransformation(original,target)
    for feature in layer:
        ha=feature["HA"]
        if ha is None or ha<=0:
            continue
        geom=feature.GetGeometryRef()
        if geom is None or geom.IsEmpty():
            geometry=None
        else:
            projected=geom.Clone()
            projected.Transform(transform)
            geometry=bytes(projected.ExportToWkb())
        yield (DUN_CODES[feature["Cultiu"]],feature["Seca_Regad"],ha,geometry)


def french_fields(path):
    rows=json.loads(path.read_text(encoding="utf-8"))
    assert tuple(rows["extent"])==REIMS
    window=shapely.box(*REIMS)
    features=rows["features"]
    for first in range(0,len(features),10000):
        selection=[f for f in features[first:first+10000] if f["properties"]["code_cultu"] in RPG_CODES]
        if not selection:
            continue
        geoms=shapely.from_geojson([json.dumps(p["geometry"]) for p in selection])
        invalid=~shapely.is_valid(geoms)
        geoms[invalid]=shapely.make_valid(geoms[invalid])
        areas=shapely.area(geoms)
        clipped=shapely.intersection(geoms,window)
        clipped_area=shapely.area(clipped)
        keep=(areas>0)&(clipped_area>0)
        for i,geometry in zip(np.flatnonzero(keep),shapely.to_wkb(clipped[keep]),strict=True):
            fields=selection[i]["properties"]
            yield RPG_CODES[fields["code_cultu"]],"",float(fields["surf_parc"])*clipped_area[i]/areas[i],geometry


def parcel_overlay(fields, grid, signature, suitability):
    gx,_,_,gy,_,_=grid.GetGeoTransform()
    out=defaultdict(lambda:np.zeros(4))
    reasons=defaultdict(lambda:np.zeros(8))
    totals=defaultdict(float)
    expected=len(CROPS)

    def allocate(batch):
        grouped=[(CROP_BY_CODE[code],regime) for code,regime,_,_ in batch]
        declared=np.array([ha for _,_,ha,_ in batch])
        geom=shapely.from_wkb([g for _,_,_,g in batch],on_invalid="ignore")
        repair=(~shapely.is_missing(geom))&~shapely.is_valid(geom)
        geom[repair]=shapely.make_valid(geom[repair])
        face=shapely.area(geom)
        good=np.isfinite(face)&(face>0)
        idx, ys, xs=[],[],[]
        for i,(minx,miny,maxx,maxy) in enumerate(shapely.bounds(geom)):
            key=grouped[i]
            totals[key]+=declared[i]
            if not good[i]:
                out[key][0]+=declared[i]
                continue
            c0,c1=(int(np.floor((x-gx)/1000)) for x in (minx,maxx))
            r0,r1=(int(np.floor((gy-y)/1000)) for y in (maxy,miny))
            for r in range(r0,r1+1):
                for c in range(c0,c1+1):
                    idx.append(i);ys.append(r);xs.append(c)
        if not idx:
            return
        idx,ys,xs=map(np.asarray,(idx,ys,xs))
        left,top=gx+xs*1000,gy-ys*1000
        intersections=shapely.area(shapely.intersection(geom[idx],shapely.box(left,top-1000,left+1000,top)))
        cover=np.bincount(idx,weights=intersections,minlength=len(geom))
        if not np.allclose(cover[good],face[good],rtol=1e-7,atol=.005):
            raise ValueError("Parcel area was not conserved in the grid intersection")
        weights=declared[idx]*intersections/cover[idx]
        active=(ys>=0)&(ys<signature.shape[0])&(xs>=0)&(xs<signature.shape[1])
        codes=np.zeros(len(idx),dtype=np.uint16)
        codes[active]=signature[ys[active],xs[active]]
        for key in set(grouped):
            match=np.asarray([v==key for v in grouped])[idx]
            states,flags=suitability.rules[key[0]]
            prediction=states[codes[match]]
            mass=weights[match]
            out[key]+=np.bincount(prediction,weights=mass,minlength=4)
            failed=prediction==1
            reasons[key]+=np.bincount(flags[codes[match][failed]],weights=mass[failed],minlength=8)

    batch=[]
    for field in fields:
        batch.append(field)
        if len(batch)==15000:
            allocate(batch)
            batch=[]
    if batch:
        allocate(batch)
    if len({k[0] for k in totals})!=expected or not all(np.isclose(v,out[k].sum(),rtol=0,atol=1e-5) for k,v in totals.items()):
        raise ValueError("The parcel totals or the set of crops were not conserved")
    return out,reasons


def run(root,output,inputs,geofiles,fused,original,counts):
    grid=open_raster(grid_path(root))
    suitability=Suitability(grid,geofiles,fused)
    signature=suitability.signature(BASELINE)
    rows=workbook_rows(original)
    legacy={code:suitability.rule(rows[0],rows[index-1])[0] for code,index in LEGACY_ROWS.items()}
    matrices,exclusions=baseline_eu(signature,suitability,counts,legacy)
    all_validation=[]
    exclusion_rows=[]
    def add(source,crop,states,reason):
        all_validation.append(dict(dataset=source,crop=crop,**describe(states)))
        if not np.isclose(reason.sum(),states[1],rtol=0,atol=.011):
            raise ValueError(f"Exclusion areas do not sum to the unsuitable total for {source}, {crop}")
        for j,ha in enumerate(reason):
            if j and ha>0:
                exclusion_rows.append(dict(dataset=source,crop=crop,exclusion_criterion=criteria_name(j),
                                           unsuitable_ha=round(float(ha),6),pct_of_unsuitable_crop_area=round(float(100*ha/states[1]),6)))
    for i,crop in enumerate(CROPS):
        add(EU,crop,matrices[i].sum(axis=0),exclusions[i])
    write_csv(output/"present_profile_sensitivity.csv",[
        dict(crop=crop,original_profile_class=CLASS_NAMES[a],fused_profile_class=CLASS_NAMES[b],area_ha=float(matrices[i,a,b]))
        for i,crop in enumerate(CROPS) for a,b in zip(*np.nonzero(matrices[i]))])
    print("Baseline: EUCROPMAP",flush=True)

    for name,loader in (
        (CATALONIA,lambda:catalan_fields(inputs/"dun_2022.gpkg",grid.GetSpatialRef())),
        (REIMS_SOURCE,lambda:french_fields(inputs/"rpg_reims.json")),
    ):
        classes,reason=parcel_overlay(loader(),grid,signature,suitability)
        for crop in CROPS:
            selected=[key for key in classes if key[0]==crop]
            add(name,crop,sum(classes[k] for k in selected),sum(reason[k] for k in selected))
        if name==CATALONIA:
            regime=[]
            for crop in CROPS:
                for code,title in (("S","declared rainfed"),("R","declared irrigated")):
                    s=classes[crop,code]
                    regime.append(dict(crop=crop,declared_regime=title,**describe(s),
                                       suitable_with_irrigation_pct_of_assessed=round(float(100*s[3]/s[1:].sum()),6)))
            write_csv(output/"catalonia_declared_irrigation.csv",regime)
        print(f"Baseline: {name}",flush=True)
    write_csv(output/"present_suitability_validation.csv",all_validation)
    write_csv(output/"present_exclusion_criteria.csv",exclusion_rows)
