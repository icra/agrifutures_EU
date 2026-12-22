"""Download the public parcel and WEI+ data used by the paper."""
from concurrent.futures import ThreadPoolExecutor
import json
import shutil
import subprocess
from urllib.parse import quote, urlencode
from zipfile import ZipFile

from common import REIMS, RPG_CODES, write_json

DUN_URL = ("https://analisi.transparenciacatalunya.cat/api/views/yh94-j2n9/files/1dce5c63-5009-4f76-8a19-c8ccd8b16b4c"
           "?download=true&filename=Cultius_DUN2022_GPKG.zip")
RPG_URL = "https://data.geopf.fr/wfs/ows"
WEI_URL = "https://water.discomap.eea.europa.eu/arcgis/rest/services/WaterExploitationIndex/csi018_wei/MapServer/2/query"
GISCO_URL = "https://gisco-services.ec.europa.eu/distribution/v2/countries/geojson/CNTR_RG_10M_2024_4326.geojson"


def curl(url, target=None, timeout=60):
    args = ["curl", "--fail", "--silent", "--show-error", "--location", "--retry", "2",
            "--connect-timeout", "15", "--max-time", str(timeout)]
    if target is not None:
        args += ["--output", str(target)]
    return subprocess.check_output(args + [url])


def read_json(url, **params):
    result = json.loads(curl(url + "?" + urlencode(params, quote_via=quote)))
    if "error" in result or result.get("exceptions"):
        raise ValueError(f"{url} returned {result.get('error', result.get('exceptions'))}")
    return result


def download_dun(folder):
    archive = folder / "dun_2022.zip"
    target = folder / "dun_2022.gpkg"
    if target.is_file():
        return
    if not archive.is_file():
        partial = archive.with_suffix(".part")
        curl(DUN_URL, partial, timeout=900)
        with ZipFile(partial) as source:
            names = [name for name in source.namelist() if name.lower().endswith(".gpkg")]
            if len(names) != 1:
                raise ValueError("The DUN ZIP must contain a single GeoPackage")
        partial.replace(archive)
    with ZipFile(archive) as source:
        [name] = [name for name in source.namelist() if name.lower().endswith(".gpkg")]
        partial = target.with_suffix(".part")
        with source.open(name) as original, partial.open("wb") as saved:
            shutil.copyfileobj(original, saved)
        partial.replace(target)


def download_rpg(folder):
    target = folder / "rpg_reims.json"
    if target.is_file():
        return
    common = dict(service="WFS", version="2.0.0", request="GetFeature", outputFormat="application/json")
    collection = read_json(RPG_URL, **common, typeNames="RPG.2022:codes_cultures", count=300)
    known = {f["properties"]["code"] for f in collection["features"]}
    classes = sorted(known.intersection(RPG_CODES))
    assert {RPG_CODES[c] for c in classes} == set(RPG_CODES.values())
    bbox = "BBOX(the_geom," + ",".join(map(str, REIMS)) + ",'EPSG:3035')"
    query = bbox + " AND code_cultu IN (" + ",".join(f"'{c}'" for c in classes) + ")"
    features = []
    step = 1000
    start = 0
    while True:
        page = read_json(RPG_URL, **common, typeNames="RPG.2022:parcelles_graphiques", srsName="EPSG:3035",
                         CQL_FILTER=query, sortBy="id_parcel", count=step, startIndex=start)
        features.extend(page["features"])
        if len(page["features"]) < step or len(features) == page.get("numberMatched"):
            break
        start += step
    ids = {f["properties"]["id_parcel"] for f in features}
    if not features or len(ids) != len(features) or len(features) != page.get("numberMatched"):
        raise ValueError("The Reims WFS query did not return every matching parcel exactly once")
    write_json(target, {"features": features, "extent": REIMS})


def download_wei(folder):
    series = folder / "wei_q2_1991_2019.json"
    geometry = folder / "wei_subbasins_3035.geojson"
    if series.is_file() and geometry.is_file():
        return
    where = "Season='Q2'"
    count = read_json(WEI_URL, f="json", where=where, returnCountOnly="true")["count"]
    if count != 10350:
        raise ValueError(f"The EEA archive changed ({count} spring observations, expected 10,350). Use the original snapshots.")

    def values(offset):
        page = read_json(WEI_URL, f="json", where=where, outFields="OBJECTID,SB_Code,SB_Name,Year,Season,WEI",
                         returnGeometry="false", resultOffset=offset, resultRecordCount=1000, orderByFields="OBJECTID")
        return [f["attributes"] for f in page["features"]]

    def polygons(group):
        ids = ",".join(str(r["OBJECTID"]) for r in group)
        return read_json(WEI_URL, f="geojson", objectIds=ids, outFields="OBJECTID,SB_Code,SB_Name", outSR=3035,
                         resultRecordCount=1000, returnGeometry="true")

    with ThreadPoolExecutor(max_workers=5) as pool:
        data = [record for page in pool.map(values, range(0, count, 1000)) for record in page]
        if len({r["OBJECTID"] for r in data}) != count or len(data) != count:
            raise ValueError("The EEA queries duplicated or missed WEI+ observations")
        latest = {}
        for record in sorted(data, key=lambda x: x["Year"]):
            latest[record["SB_Code"]] = record
        requests = list(latest.values())
        pieces = list(pool.map(polygons, (requests[i:i+35] for i in range(0,len(requests),35))))
    basins = pieces[0]
    basins["features"] = [feature for piece in pieces for feature in piece["features"]]
    if len(basins["features"]) != 378 or {f["properties"]["SB_Code"] for f in basins["features"]} != set(latest):
        raise ValueError("The EEA queries did not recover the archived set of 378 sub-basin geometries")
    assert basins["crs"]["properties"]["name"] == "EPSG:3035"
    write_json(series, [r for r in data if 1991 <= r["Year"] <= 2019])
    write_json(geometry, basins)


def run(root, inputs, with_validation=True):
    inputs.mkdir(parents=True, exist_ok=True)
    if with_validation:
        download_dun(inputs)
        download_rpg(inputs)
    download_wei(inputs)
    countries = root / "data/area_estudi/CNTR_RG_10M_2024_4326.geojson"
    if not countries.is_file():
        countries.parent.mkdir(parents=True, exist_ok=True)
        temporary = countries.with_suffix(".part")
        curl(GISCO_URL, temporary)
        temporary.replace(countries)
