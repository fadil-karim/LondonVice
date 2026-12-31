#!/usr/bin/env python3
"""Cut hand-supplied LiDAR tiles down to the map rectangle.

A full Environment Agency tile is 5 km square, roughly 100 MB per model: too
big to keep in git, and nearly all of it is not Soho. This script reads the
DSM and DTM rasters found in map_data/raw/ (tiles, or zips of tiles), cuts out
the 1060 x 1000 m the map uses and writes them as

    map_data/raw/lidar_dsm_1m.tif
    map_data/raw/lidar_dtm_1m.tif

the same two files the WCS download would have given, a few megabytes each.
From then on the build reads only those. map_data/raw/sources.json records
which tiles they were cut from (name, size, sha256), so the big tiles can be
moved out of the project; map_data/raw/.gitignore keeps them out of git
either way.

    python3 tools/map/crop_lidar.py          # does nothing when there is nothing to cut

A later tile that fills a gap (TQ38SW for the easternmost 20 m) is merged in
the same way: drop it into map_data/raw/ and run this again.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

import numpy as np

import lidar as lidar_mod
from common import CACHE, RECT_E, RECT_N

TITLES = {
    "dsm": "Environment Agency LIDAR Composite Last Return DSM 1 m, cut to the map rectangle",
    "dtm": "Environment Agency LIDAR Composite DTM 1 m, cut to the map rectangle",
}
PAGE = "https://environment.data.gov.uk/DefraDataDownload/?Mode=survey"
NODATA = -9999.0


def log(msg: str) -> None:
    print("[crop] " + msg, flush=True)


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def utc(ts: float | None = None) -> str:
    when = datetime.now(timezone.utc) if ts is None else datetime.fromtimestamp(ts, timezone.utc)
    return when.strftime("%Y-%m-%dT%H:%M:%SZ")


def write_geotiff(path: Path, grid: np.ndarray) -> None:
    import tifffile

    data = np.where(np.isnan(grid), NODATA, grid).astype(np.float32)
    extratags = [
        (33550, "d", 3, (1.0, 1.0, 0.0), True),                                             # ModelPixelScaleTag
        (33922, "d", 6, (0.0, 0.0, 0.0, float(RECT_E[0]), float(RECT_N[1]), 0.0), True),    # ModelTiepointTag
        (34735, "H", 16, (1, 1, 0, 3,                                                       # GeoKeyDirectoryTag
                          1024, 0, 1, 1,          # projected coordinates
                          1025, 0, 1, 1,          # a pixel is an area, the tie point its corner
                          3072, 0, 1, 27700), True),   # British National Grid
        (42113, "s", 0, "%d" % NODATA, True),                                               # GDAL_NODATA
    ]
    tifffile.imwrite(path, data, extratags=extratags, compression="zlib")


def source_record(p: Path) -> dict:
    rec = {"file": p.name, "bytes": p.stat().st_size, "sha256": sha256_of(p), "file_time_utc": utc(p.stat().st_mtime)}
    try:
        rel = p.resolve().relative_to((CACHE / "lidar_unzipped").resolve())
        rec["from_archive"] = rel.parts[0] + ".zip"
    except ValueError:
        pass
    return rec


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--lidar-dir", help="folder to read the tiles from and write the cut files to "
                                        "(default map_data/raw/)")
    args = ap.parse_args()
    if args.lidar_dir:
        lidar_mod.read_from(args.lidar_dir)
    raw = lidar_mod.RAW

    plan = {}
    for kind in ("dsm", "dtm"):
        exact = raw / ("lidar_%s_1m.tif" % kind)
        paths = lidar_mod._candidates(kind, everything=True)
        extra = [p for p in paths if p != exact]
        if not extra:
            continue
        have = None
        if exact.exists():
            have, _used = lidar_mod._mosaic([exact])
            if np.isfinite(have).all():
                continue                               # nothing a tile could add: leave the big files shut
        grid, used = lidar_mod._mosaic(paths)
        cells = int(np.isfinite(grid).sum())
        had = int(np.isfinite(have).sum()) if have is not None else 0
        if cells == 0:
            log("%s: %s do not reach the map" % (kind, ", ".join(p.name for p in extra)))
            continue
        if cells <= had:
            continue                                   # the cut file already holds everything these tiles have
        plan[kind] = (exact, grid, [p for p in extra if p.name in used], cells, had)

    if not plan:
        log("nothing to cut")
        return 0

    sources_path = raw / "sources.json"
    sources = json.loads(sources_path.read_text()) if sources_path.exists() else {}
    for kind, (exact, grid, extra, cells, had) in plan.items():
        earlier = sources.get("lidar_" + kind, {}) if exact.exists() else {}
        write_geotiff(exact, grid)
        back, _used = lidar_mod._mosaic([exact])
        if not np.array_equal(back, grid, equal_nan=True):
            log("%s: the file written does not read back the same: stopping" % kind)
            exact.unlink()
            return 1
        cut_from = list(earlier.get("cut_from", []))
        if earlier and not cut_from:                   # the first part came from the WCS download
            cut_from.append({k: earlier[k] for k in ("url", "downloaded_utc", "bytes", "sha256") if k in earlier})
        cut_from += [source_record(p) for p in extra]
        sources["lidar_" + kind] = {
            "file": exact.name,
            "title": TITLES[kind],
            "url": PAGE,
            "licence": "OGL v3.0",
            "cut_utc": utc(),
            "cut_from": cut_from,
            "covers": "E %d-%d, N %d-%d, 1 m cells" % (RECT_E[0], RECT_E[1], RECT_N[0], RECT_N[1]),
            "cells_with_data": round(cells / grid.size, 4),
            "bytes": exact.stat().st_size,
            "sha256": sha256_of(exact),
        }
        log("%s: %s written from %s (%.1f%% of the map has data%s, %.1f MB)"
            % (kind, exact.name, ", ".join(p.name for p in extra), 100.0 * cells / grid.size,
               ", was %.1f%%" % (100.0 * had / grid.size) if had else "", exact.stat().st_size / 1048576.0))
    sources_path.write_text(json.dumps(sources, indent=2) + "\n")
    log("the build now reads only lidar_dsm_1m.tif and lidar_dtm_1m.tif; the tiles they were cut from "
        "can be moved out of the project")
    return 0


if __name__ == "__main__":
    sys.exit(main())
