#!/usr/bin/env python3
"""Self-test of the LiDAR path with made-up rasters (no download needed).

    python3 tools/map/selftest_lidar.py

Builds a fake 1 m surface and terrain model from the OSM footprints: gently
sloping ground, buildings at their tagged heights, everything moved 1.6 m
east and 1.2 m south of where OSM has it, and no data east of E 530000 (as
with tile TQ28SE). As in the real survey, the terrain model is only right
between the buildings: under each one it is out by a few metres either way,
and under one of the biggest it is the bottom of a building site fourteen
metres down. The DSM is written as a compressed GeoTIFF and the DTM inside
a zip, the two forms a real download is likely to take. The normal build
then runs on them into map_data/cache/selftest/ and the result is checked:
the offset must be found and removed, Centre Point must come out near
117 m, the roads must lie on the made-up ground to within 15 cm with no
trace of what is under the buildings, and the baked scene must pass the
same physics probe as the real map.

Last, crop_lidar.py cuts the fake tiles down to the map rectangle and the two
small files it writes must hold exactly the same numbers.

Nothing under map_data/raw/ or map_data/built/ is touched.
"""
from __future__ import annotations

import json
import subprocess
import sys
import zipfile
from pathlib import Path

import numpy as np

import checks
import lidar as lidar_mod
import osm as osm_mod
from common import CACHE, RAW, RECT_E, RECT_N, ROOT

SHIFT = (1.6, -1.2)            # metres east, north: where the "real" buildings sit relative to OSM
SITE_DEPTH = -14.0             # metres: the building site's floor, below the street
TILE_E = (528900.0, 530000.0)  # stops at E 530000 like TQ28SE
TILE_N = (180400.0, 181600.0)


def write_geotiff(path: Path, data: np.ndarray, west: float, north: float, compression=None) -> None:
    import tifffile

    extratags = [
        (33550, "d", 3, (1.0, 1.0, 0.0), True),                           # ModelPixelScaleTag
        (33922, "d", 6, (0.0, 0.0, 0.0, west, north, 0.0), True),         # ModelTiepointTag
        (42113, "s", 0, "-9999", True),                                   # GDAL_NODATA
    ]
    tifffile.imwrite(path, data.astype(np.float32), extratags=extratags, compression=compression)


def main() -> int:
    from PIL import Image, ImageDraw
    from shapely.affinity import translate

    work = CACHE / "selftest"
    raw = work / "raw"
    raw.mkdir(parents=True, exist_ok=True)
    data = osm_mod.load(RAW / "soho_osm.xml")

    w = int(TILE_E[1] - TILE_E[0])
    h = int(TILE_N[1] - TILE_N[0])
    ce = TILE_E[0] + 0.5 + np.arange(w)
    cn = TILE_N[1] - 0.5 - np.arange(h)
    ee, nn = np.meshgrid(ce, cn)
    x = ee - 529490.0
    n = nn - 180980.0
    dtm = 22.0 + 0.006 * n + 0.003 * x + 0.6 * np.sin(x / 90.0) * np.cos(n / 70.0)

    img = Image.new("F", (w, h), 0.0)
    dr = ImageDraw.Draw(img)
    truth = []
    for b in data.buildings:
        if b.is_part:
            continue
        if b.height is not None and 2.0 < b.height < 400.0:
            height = b.height
        elif b.levels:
            height = b.levels * 3.5
        else:
            height = 14.0
        truth.append((height, b))
    truth.sort(key=lambda t: t[0])
    for height, b in truth:
        poly = translate(b.poly, SHIFT[0], SHIFT[1])
        dr.polygon([(px + 529490.0 - TILE_E[0], TILE_N[1] - (pn + 180980.0)) for px, pn in poly.exterior.coords],
                   fill=float(height))
    rng = np.random.default_rng(7)
    roofs = np.asarray(img)
    dsm = dtm + roofs + np.where(roofs > 0, rng.uniform(-0.2, 0.2, roofs.shape), rng.uniform(-0.03, 0.03, roofs.shape))

    # What the terrain model says under a roof is a guess. And one big building was a hole in
    # the ground when the survey flew over, which both models show.
    ground = dtm.copy()
    site = max((b for _height, b in truth if b.place_key != "centre_point"), key=lambda b: b.poly.area)
    guess = Image.new("F", (w, h), 0.0)
    dg = ImageDraw.Draw(guess)
    for _height, b in truth:
        poly = translate(b.poly, SHIFT[0], SHIFT[1])
        dg.polygon([(px + 529490.0 - TILE_E[0], TILE_N[1] - (pn + 180980.0)) for px, pn in poly.exterior.coords],
                   fill=SITE_DEPTH if b is site else float(rng.uniform(-4.0, 2.0)))
    guess = np.asarray(guess)
    dtm = ground + guess
    dsm = np.where(guess == SITE_DEPTH, dtm, dsm)

    for old in list(raw.glob("*")):
        old.unlink()
    write_geotiff(raw / "TQ28se_synthetic_DSM_1m.tif", dsm, TILE_E[0], TILE_N[1], compression="lzw")
    tmp = work / "TQ28se_synthetic_DTM_1m.tif"
    write_geotiff(tmp, dtm, TILE_E[0], TILE_N[1])
    with zipfile.ZipFile(raw / "synthetic_dtm_tile.zip", "w", zipfile.ZIP_DEFLATED) as z:
        z.write(tmp, "some_folder/TQ28se_synthetic_DTM_1m.tif")
    tmp.unlink()
    print("[selftest] synthetic rasters written to %s" % raw)

    rc = subprocess.run([sys.executable, str(ROOT / "tools" / "map" / "build.py"),
                         "--lidar-dir", str(raw), "--out", str(work)]).returncode
    if rc != 0:
        print("[selftest] build failed")
        return 1
    report = json.loads((work / "built" / "report.json").read_text())
    places = json.loads((work / "built" / "places.json").read_text())
    al = report["alignment"]
    ht = report["heights"]
    ter = report["terrain"]
    fails = []
    if not al["applied"] or abs(al["dx_east_m"] - SHIFT[0]) > 0.35 or abs(al["dn_north_m"] - SHIFT[1]) > 0.35:
        fails.append("alignment found %s, expected %s" % ((al["dx_east_m"], al["dn_north_m"]), SHIFT))
    if ht["path"] != "lidar" or ht["by_source"]["lidar"] < 1500:
        fails.append("heights did not come from the LiDAR: %s" % ht["by_source"])
    if ht["centre_point_height_m"] is None or abs(ht["centre_point_height_m"] - 117.0) > 3.0:
        fails.append("Centre Point came out at %s m" % ht["centre_point_height_m"])
    if ter["flat"] or ter["max_y"] - ter["min_y"] < 4.0:
        fails.append("terrain is flat: %s" % ter)
    if abs(places["base_elevation"] - np.floor(ground.min())) > 1.0:
        fails.append("base elevation %s, lowest synthetic ground %.2f" % (places["base_elevation"], ground.min()))
    # every road must lie on the made-up ground, whatever the terrain model says under the buildings
    worst = 0.0
    for e in json.loads((work / "built" / "roads.json").read_text())["edges"]:
        if e["kind"] != "road":
            continue
        for x, y, z in e["pts"]:
            if x + 529490.0 > TILE_E[1] - 12.0:
                continue                                   # no data there, as beyond a real tile's edge
            real = 22.0 + 0.006 * -z + 0.003 * x + 0.6 * np.sin(x / 90.0) * np.cos(-z / 70.0)
            worst = max(worst, abs(y + places["base_elevation"] - real))
    filled = ter["street_ground"].get("deepest_pit_filled_m", 0.0)
    if worst > 0.15:
        fails.append("a road lies %.2f m off the ground it was made from" % worst)
    if filled < -SITE_DEPTH - 1.0:
        fails.append("the building site was not filled in: deepest pit filled %.2f m" % filled)
    print("[selftest] roads lie within %.3f m of the made-up ground; a %.1f m pit was filled in" % (worst, filled))
    print("[selftest] alignment %.2f m east, %.2f m north (expected %.1f, %.1f); Centre Point %.1f m; "
          "heights %s; terrain y %.2f..%.2f above base %.0f m; LiDAR coverage %.1f%%"
          % (al["dx_east_m"], al["dn_north_m"], SHIFT[0], SHIFT[1], ht["centre_point_height_m"] or -1,
             ht["by_source"], ter["min_y"], ter["max_y"], ter["base_elevation"], ht["lidar_coverage"] * 100))

    rel = "res://" + str(work.relative_to(ROOT)).replace("\\", "/")
    rc = checks.run_godot(["--script", "res://tools/godot/bake_map.gd", "--", rel + "/cache/bake", rel + "/built/soho.scn"],
                          display=False)
    if rc != 0:
        fails.append("bake failed")
    else:
        rc = checks.run_godot(["--script", "res://tools/godot/map_probe.gd", "--", rel], display=False)
        result = work / "cache" / "probe" / "probe_result.json"
        if rc != 0 or not result.exists():
            fails.append("probe failed")
        else:
            res = json.loads(result.read_text())
            rays, sweep = res["rays"], res["edge_sweep"]
            print("[selftest] probe: %d rays, %d holes, max height error %.4f m, %d blocked edges, routes %s"
                  % (rays["samples"], rays["holes"], rays["max_height_error_m"], sweep["blocked_edges"],
                     {k: v["clear"] for k, v in res["route_sweep"].items()}))
            if rays["holes"] or rays["height_errors_over_tolerance"]:
                fails.append("rays: %d holes, %d height errors" % (rays["holes"], rays["height_errors_over_tolerance"]))
            if sweep["blocked_edges"]:
                fails.append("%d edges blocked: %s" % (sweep["blocked_edges"], sweep["blocked"][:3]))
            for key, r in res["route_sweep"].items():
                if not r["clear"]:
                    fails.append("route %s blocked: %s" % (key, r["hits"][:2]))
    # crop_lidar.py must hand the build the very same numbers in two small files
    lidar_mod.read_from(raw)
    before = lidar_mod.load()
    rc = subprocess.run([sys.executable, str(ROOT / "tools" / "map" / "crop_lidar.py"), "--lidar-dir", str(raw)]).returncode
    after = lidar_mod.load()
    if rc != 0 or before is None or after is None:
        fails.append("crop_lidar.py failed")
    elif sorted(after.files) != ["lidar_dsm_1m.tif", "lidar_dtm_1m.tif"]:
        fails.append("after the crop the build still reads %s" % after.files)
    elif not (np.array_equal(before.dsm, after.dsm, equal_nan=True) and np.array_equal(before.dtm, after.dtm, equal_nan=True)):
        fails.append("the cropped rasters differ from the tiles they were cut from")
    else:
        sizes = [(raw / n).stat().st_size / 1048576.0 for n in ("lidar_dsm_1m.tif", "lidar_dtm_1m.tif")]
        print("[selftest] crop: same values from two files of %.1f and %.1f MB" % tuple(sizes))
    if fails:
        print("[selftest] FAIL")
        for f in fails:
            print("    " + f)
        return 1
    print("[selftest] PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
