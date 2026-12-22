"""Shared dataset definitions for the AgriFutures_EU manuscript."""
import csv
import json
from pathlib import Path
import unicodedata

import numpy as np
from openpyxl import load_workbook
from osgeo import gdal

gdal.UseExceptions()

ROOT = Path(__file__).resolve().parents[1]
CROPS = ("wheat", "maize", "barley")
SOURCE_CODES = (211, 212, 216, 213)
GROUPS = {"wheat": (0, 1), "maize": (2,), "barley": (3,)}
CROP_NAMES = {"wheat": "Blat", "maize": "Blat de moro", "barley": "Ordi"}
NBR_NAMES = {"wheat": "blat", "maize": "class_216", "barley": "class_213"}
LEGACY_ROWS = {211: 22, 212: 21, 216: 17, 213: 107}
MODELS = ("ACCESS-CM2", "CanESM5", "GFDL-ESM4", "MIROC6", "MRI-ESM2-0")
SCENARIOS = {
    "ssp245-2050": ("SSP2-4.5", "2041–2060"),
    "ssp585-2050": ("SSP5-8.5", "2041–2060"),
    "ssp245-2100": ("SSP2-4.5", "2081–2100"),
    "ssp585-2100": ("SSP5-8.5", "2081–2100"),
}
LATE_HIGH = "ssp585-2100"
BASELINE = "present_observed"
YEARS = (1991, 2019)
REIMS = (3857000, 2893000, 3917000, 2953000)
RPG_CODES = {"BTH": 211, "BTP": 211, "BDH": 212, "BDP": 212, "BDT": 212,
             "MIS": 216, "MIE": 216, "ORH": 213, "ORP": 213}
CLASS_NAMES = ("not assessed", "unsuitable", "suitable under rainfed conditions", "suitable with irrigation")
CRITERIA = ("winter", "summer", "humidity")
VARIABLES = (("winter_type", 2, 15), ("summer_type", 16, 29), ("humid_regime", 30, 44))


def read_csv(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def write_csv(path, rows):
    rows = iter(rows)
    first = next(rows)
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(first), lineterminator="\n")
        writer.writeheader()
        writer.writerow(first)
        writer.writerows(rows)


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def find_geofiles(root):
    for path in (root / "results/geofiles", root / "results/results/geofiles"):
        if (path / "climate_classifications/legend.csv").is_file():
            return path
    raise FileNotFoundError("Run the R targets pipeline or provide --geofiles.")


def open_raster(path):
    return gdal.Open(str(path))


def read_raster(grid, path, selected=None, categorical=False):
    ds = open_raster(path)
    if ds.GetGeoTransform() != grid.GetGeoTransform() or not ds.GetSpatialRef().IsSame(grid.GetSpatialRef()):
        raise ValueError(f"{path} does not match the project grid")
    band = ds.GetRasterBand(1)
    values = band.ReadAsArray()
    if selected is not None:
        values = values[selected]
    nodata = band.GetNoDataValue()
    valid = np.isfinite(values)
    if nodata is not None and np.isfinite(nodata):
        valid &= values != nodata
    if categorical:
        return np.where(valid, values, 0).astype(np.uint16)
    return np.where(valid, values, np.nan)


def grid_path(root):
    return root / "data/area_estudi/template_raster.tif"


def group_counts(counts, crop):
    idx = GROUPS[crop]
    return counts[idx[0]] if len(idx) == 1 else counts[idx[0]] + counts[idx[1]]


def criteria_name(flags):
    return " and ".join(name for i, name in enumerate(CRITERIA) if flags & (1 << i))


def normalized(text):
    return "".join(c for c in unicodedata.normalize("NFKD", text.lower()) if c.isalnum())


def workbook_rows(path):
    with_path = load_workbook(path, read_only=True, data_only=True)
    try:
        return list(with_path["TaulaFusionada"].values)
    finally:
        with_path.close()


class Suitability:
    """Apply the crop workbook to the three categorical GeoTIFFs from targets."""

    def __init__(self, grid, geofiles, workbook):
        self.grid = grid
        self.climate = geofiles / "climate_classifications"
        self.legend = read_csv(self.climate / "legend.csv")
        self.rows = workbook_rows(workbook)
        self.rules = {c: self.rule(self.rows[0], next(r for r in self.rows[1:] if r[0] == name))
                      for c, name in CROP_NAMES.items()}

    def rule(self, header, row):
        lookups = []
        for variable, low, high in VARIABLES:
            columns = {normalized(header[i]): i for i in range(low, high)}
            lut = np.full(16, -2, dtype=np.int8)
            for record in self.legend:
                if record["variable"] == variable:
                    lut[int(record["code"])] = row[columns[normalized(record["label_ca"])]]
            lookups.append(lut)
        winter, summer, humidity = (lookups[0][:, None, None], lookups[1][None, :, None], lookups[2][None, None, :])
        flags = (winter == 0).astype(np.uint8) + 2 * (summer == 0).astype(np.uint8) + 4 * (humidity == -1).astype(np.uint8)
        valid = (winter >= 0) & (summer >= 0) & (humidity >= -1)
        states = np.where(valid, np.where(flags > 0, 1, np.where(humidity == 1, 2, 3)), 0)
        return states.astype(np.uint8).ravel(), flags.ravel()

    def signature(self, run, selected=None):
        winter, summer, humidity = [read_raster(self.grid, self.climate / f"{v}_{run}.tif",
                                                selected, categorical=True) for v, _, _ in VARIABLES]
        if max(winter.max(), summer.max(), humidity.max()) >= 16:
            raise ValueError(f"Unexpected climate class code in {run}")
        return (winter << 8) | (summer << 4) | humidity


def map_grid(grid):
    x, _, _, y, _, _ = grid.GetGeoTransform()
    rows, cols = (grid.RasterYSize + 4) // 5, (grid.RasterXSize + 4) // 5
    return (rows, cols), (x, x + cols * 5000, y - rows * 5000, y)


def aggregate_5km(row, col, values, shape):
    return np.bincount((row // 5) * shape[1] + col // 5, weights=values,
                       minlength=shape[0] * shape[1]).reshape(shape)
