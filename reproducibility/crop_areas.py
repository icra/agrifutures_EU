"""Count original 10 m pixels by crop and 1 km cell, and rank mapped crops."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import threading
import xml.etree.ElementTree as ET

import numpy as np
from osgeo import gdal

from common import SOURCE_CODES, grid_path, open_raster, write_csv


def run(root, output, workers):
    folder = root / "data/crops/raw"
    file = folder / "EU_CropMap_22_v1_stratum_EU27-HR.tif"
    source = open_raster(file)
    grid = open_raster(grid_path(root))
    gdal.SetCacheMax(128 * 1024**2)
    if not grid.GetSpatialRef().IsSame(source.GetSpatialRef()):
        raise ValueError("The crop map and the project grid must use the same CRS")
    gx, scale_x, rx, gy, ry, scale_y = grid.GetGeoTransform()
    x, fine_x, sx, y, sy, fine_y = source.GetGeoTransform()
    if (scale_x, scale_y, fine_x, fine_y, rx, ry, sx, sy) != (1000, -1000, 10, -10, 0, 0, 0, 0):
        raise ValueError("Expected north-up 1 km and 10 m grids")
    ox, oy = (gx - x) / fine_x, (y - gy) / fine_x
    if not np.allclose((ox, oy), np.rint((ox, oy)), atol=1e-5, rtol=0):
        raise ValueError("The study grid does not align with the 10 m pixels")
    ox, oy = round(ox), round(oy)
    mask = grid.ReadAsArray() == 1
    height, width = mask.shape
    src_height, src_width = source.RasterYSize, source.RasterXSize
    counts = np.zeros((len(SOURCE_CODES), height, width), dtype=np.uint16)
    totals = np.zeros(65536, dtype=np.int64)
    worker = threading.local()

    def read_tile(tile):
        row, col, nrows, ncols = tile
        if not hasattr(worker, "dataset"):
            worker.dataset = open_raster(file)
        west, north = ox + col * 100, oy + row * 100
        x1, x2 = max(0, west), min(src_width, west + ncols * 100)
        y1, y2 = max(0, north), min(src_height, north + nrows * 100)
        if x1 >= x2 or y1 >= y2:
            return tile, None, None
        values = worker.dataset.ReadAsArray(x1, y1, x2-x1, y2-y1, buf_type=gdal.GDT_UInt16)
        shape = (nrows * 100, ncols * 100)
        if values.shape != shape:
            copy = np.zeros(shape, dtype=np.uint16)
            copy[y1-north:y2-north, x1-west:x2-west] = values
            values = copy
        local_mask = mask[row:row+nrows, col:col+ncols]
        blocks = values.reshape(nrows, 100, ncols, 100).transpose(0, 2, 1, 3)[local_mask]
        rank = np.bincount(blocks.ravel())
        selected = np.zeros((len(SOURCE_CODES), nrows, ncols), dtype=np.uint16)
        for i, code in enumerate(SOURCE_CODES):
            selected[i][local_mask] = np.count_nonzero(blocks == code, axis=(1, 2))
        return tile, selected, rank

    chunk = 32
    tiles = []
    for row in range(0, height, chunk):
        for col in range(0, width, chunk):
            nrows, ncols = min(chunk, height-row), min(chunk, width-col)
            if mask[row:row+nrows, col:col+ncols].any():
                tiles.append((row, col, nrows, ncols))
    # Limit outstanding chunks so a single slow read cannot queue all the raster arrays.
    with ThreadPoolExecutor(max_workers=workers) as pool:
        for start in range(0, len(tiles), 8 * workers):
            for (row, col, nrows, ncols), selected, ranking in pool.map(read_tile, tiles[start:start+8*workers]):
                if selected is not None:
                    counts[:, row:row+nrows, col:col+ncols] = selected
                    totals[:len(ranking)] += ranking
            if (start // (8 * workers)) % 40 == 0:
                print(f"Crop map tiles: {min(start+8*workers, len(tiles))}/{len(tiles)}", flush=True)

    for i, code in enumerate(SOURCE_CODES):
        assert counts[i].sum() == totals[code]
    labels = {int(o.attrib["value"]): o.attrib["label"] for o in
              ET.parse(folder / "EuroCropMap2022.qml").findall(".//colorrampshader/item")}
    merged = totals.copy()
    merged[211] += merged[212]
    merged[212] = 0
    labels[211] = "Wheat (common and durum)"
    ranking = [{"code": int(i), "crop": labels[int(i)], "area_ha": round(float(merged[i]) / 100, 2)}
               for i in np.argsort(merged)[::-1] if i in labels and 200 < i < 290 and merged[i] > 0]
    assert [r["code"] for r in ranking[:3]] == [211, 216, 213], ranking[:3]
    np.save(output / "crop_counts_10m.npy", counts)
    write_csv(output / "crop_ranking.csv", ranking)
