"""Count JRC crop pixels by analysis cell and write one hectares band per class."""

import argparse
import os
from pathlib import Path
from tempfile import NamedTemporaryFile

import numpy as np
import rasterio
from rasterio.windows import Window, from_bounds


def count_crops(source, grid, codes):
    if source.crs != grid.crs or grid.crs is None or grid.crs.to_epsg() != 3035:
        raise ValueError("The crop raster and grid must both use EPSG:3035.")
    if source.transform.b or source.transform.d or grid.transform.b or grid.transform.d:
        raise ValueError("Rotated grids are unsupported.")
    for native, cell, delta in (
        (source.res[0], grid.res[0], grid.transform.c - source.transform.c),
        (source.res[1], grid.res[1], grid.transform.f - source.transform.f),
    ):
        if not (np.isclose(cell / native, round(cell / native), rtol=0, atol=1e-6)
                and np.isclose(delta / native, round(delta / native), rtol=0, atol=1e-6)):
            raise ValueError("Analysis grid boundaries must align with crop pixels.")

    coverage = from_bounds(*grid.bounds, transform=source.transform)
    left = max(0, round(coverage.col_off))
    top = max(0, round(coverage.row_off))
    right = min(source.width, round(coverage.col_off + coverage.width))
    bottom = min(source.height, round(coverage.row_off + coverage.height))
    mask = grid.read(1, masked=True)
    in_domain = ~np.ma.getmaskarray(mask) & (mask.filled(0) != 0)
    counts = np.zeros((len(codes), grid.height * grid.width), dtype=np.uint32)

    for row in range(top, bottom, 1024):
        height = min(1024, bottom - row)
        y = source.transform.f - (row + np.arange(height) + 0.5) * source.res[1]
        rows = np.floor((grid.transform.f - y) / grid.res[1]).astype(np.int64)
        if not in_domain[rows[0]:rows[-1] + 1].any():
            continue
        for column in range(left, right, 4096):
            width = min(4096, right - column)
            x = source.transform.c + (column + np.arange(width) + 0.5) * source.res[0]
            columns = np.floor((x - grid.transform.c) / grid.res[0]).astype(np.int64)
            if not in_domain[rows[0]:rows[-1] + 1, columns[0]:columns[-1] + 1].any():
                continue
            cells = rows[:, None] * grid.width + columns
            values = source.read(1, window=Window(column, row, width, height))
            for index, code in enumerate(codes):
                selected = cells[values == code]
                if selected.size:
                    found, frequency = np.unique(selected, return_counts=True)
                    counts[index, found] += frequency.astype(np.uint32)
    area = counts.reshape(len(codes), grid.height, grid.width).astype(np.float32)
    area *= source.res[0] * source.res[1] / 10000
    area[:, ~in_domain] = -9999
    return area


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("grid", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("codes", type=int, nargs="+")
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with rasterio.open(args.source) as source, rasterio.open(args.grid) as grid:
        area = count_crops(source, grid, args.codes)
        if not np.any(area > 0):
            raise ValueError("The source has no selected crop pixels inside the study area.")
        profile = grid.profile
        profile.update(driver="GTiff", count=len(args.codes), dtype="float32", nodata=-9999,
                       compress="deflate")
        with NamedTemporaryFile(dir=args.output.parent, suffix=".tif", delete=False) as temporary:
            path = Path(temporary.name)
        try:
            with rasterio.open(path, "w", **profile) as destination:
                destination.write(area)
                for band, code in enumerate(args.codes, start=1):
                    destination.set_band_description(band, f"class_{code}")
                    destination.set_band_unit(band, "ha")
            os.replace(path, args.output)
        finally:
            path.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
