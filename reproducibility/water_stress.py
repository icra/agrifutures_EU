"""Overlay the late-century wheat consensus map on historical spring WEI+."""
from collections import defaultdict
import json
import math

import numpy as np
from osgeo import gdal, ogr

from common import YEARS, grid_path, open_raster, write_csv, write_json

STRESS_THRESHOLD = 20
MIN_YEARS = 24


def eligible_polygons(input_file, grid, values):
    ogr.UseExceptions()
    source=ogr.Open(str(input_file))
    original=source.GetLayer()
    crs=grid.GetSpatialRef()
    assert original.GetSpatialRef().IsSame(crs)
    target=ogr.GetDriverByName("MEM").CreateDataSource("WEI+ sub-basins")
    layer=target.CreateLayer("basins",srs=crs)
    layer.CreateField(ogr.FieldDefn("value",ogr.OFTInteger))
    index={}
    for feature in original:
        code=feature["SB_Code"]
        series=tuple(values[code].values())
        if len(series)<MIN_YEARS:
            continue
        idx=len(index)+1
        g=feature.GetGeometryRef().Clone()
        gdal.PushErrorHandler("CPLQuietErrorHandler")
        try:
            if not g.IsValid():
                g=ogr.ForceToMultiPolygon(g.MakeValid())
        finally:
            gdal.PopErrorHandler()
        assert not g.IsEmpty()
        out=ogr.Feature(layer.GetLayerDefn())
        out.SetGeometry(g)
        out.SetField("value",idx)
        layer.CreateFeature(out)
        stress=sum(n>STRESS_THRESHOLD for n in series)
        index[idx]=dict(code=code,name=feature["SB_Name"],years=len(series),stress_years=stress,
                        class_id=3 if 2*stress>=len(series) else 2 if stress else 1)
    return target,layer,index


def rasterize(grid,layer,rows,cols,options):
    scratch=gdal.GetDriverByName("MEM").Create("",grid.RasterXSize,grid.RasterYSize,1,gdal.GDT_UInt16)
    scratch.SetGeoTransform(grid.GetGeoTransform())
    scratch.SetSpatialRef(grid.GetSpatialRef())
    layer.ResetReading()
    assert gdal.RasterizeLayer(scratch,[1],layer,**options)==0
    return scratch.ReadAsArray()[rows,cols]


def run(root,output,inputs):
    centers=np.load(output/"wheat_cells.npz")
    grid=open_raster(grid_path(root))
    assert tuple(centers["geotransform"])==grid.GetGeoTransform()
    row,col,pixels=(centers[k] for k in ("row","col","pixels"))
    values=defaultdict(dict)
    observations=json.loads((inputs/"wei_q2_1991_2019.json").read_text(encoding="utf-8"))
    for record in observations:
        if record["WEI"] is None or not YEARS[0]<=record["Year"]<=YEARS[1]:
            continue
        code=record["SB_Code"]
        assert record["Season"]=="Q2" and record["Year"] not in values[code]
        value=float(record["WEI"])
        assert math.isfinite(value) and value>-900
        values[code][record["Year"]]=value
    owner,layer,index=eligible_polygons(inputs/"wei_subbasins_3035.geojson",grid,values)
    basin=rasterize(grid,layer,row,col,{"options":["ATTRIBUTE=value"]})
    multiplicity=rasterize(grid,layer,row,col,{"burn_values":[1],"options":["MERGE_ALG=ADD"]})
    basin[multiplicity>1]=0
    assert np.array_equal(basin>0,multiplicity==1)
    # Use integer pixel counts for the area accounting. A pixel is 0.01 ha.
    by_basin=np.bincount(basin,weights=pixels,minlength=len(index)+1)
    classification=np.zeros(len(index)+1,dtype=np.uint8)
    for i,record in index.items():
        classification[i]=record["class_id"]
        record["hectares"]=float(by_basin[i]/100)
    code=classification[basin]
    amounts=np.bincount(code,weights=pixels,minlength=4)/100
    labels=("insufficient coverage","never exceeded 20%","occasional stress","recurrent stress")
    summary=dict(year0=YEARS[0],year1=YEARS[1],min_years=MIN_YEARS,total=float(pixels.sum()/100),
                 covered=float(amounts[1:].sum()),recurrent=float(amounts[3]),occasional=float(amounts[2]),
                 no_stress=float(amounts[1]),unclassified=float(amounts[0]),
                 recurrent_basins=sorted([r for r in index.values() if r["class_id"]==3 and r["hectares"]>0],
                                         key=lambda r:-r["hectares"]))
    assert np.isclose(sum(amounts),summary["total"],rtol=0,atol=.000001)
    write_json(output/"wei_summary.json",summary)
    np.savez_compressed(output/"wei_wheat_cells.npz",row=row,col=col,pixels=pixels,classes=code,
                        grid_size=centers["grid_size"],geotransform=centers["geotransform"])
    write_csv(output/"wei_wheat_by_subbasin.csv",[
        dict(subbasin_code=r["code"],subbasin=r["name"],q2_years=r["years"],q2_above_20_pct_years=r["stress_years"],
             historical_stress=labels[r["class_id"]],wheat_ha=r["hectares"])
        for r in index.values() if r["hectares"]>0])
    write_csv(output/"wei_wheat_thresholds.csv",[
        dict(wei_threshold_pct=threshold,
             recurrent_wheat_ha=round(sum(r["hectares"] for r in index.values()
                 if 2*sum(v>threshold for v in values[r["code"]].values())>=r["years"]),2),
             wheat_ha_at_least_one_year=round(sum(r["hectares"] for r in index.values()
                 if any(v>threshold for v in values[r["code"]].values())),2))
        for threshold in (0,20,40,100)])
    print(f"WEI+: {summary['recurrent']:,.2f} ha recurrent stress",flush=True)
