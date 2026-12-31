#!/usr/bin/env python3
"""Checks on the baked map: pictures to look at and a physics probe.

    python3 tools/map/checks.py              # pictures + probe
    python3 tools/map/checks.py --no-shots   # probe only (no display needed)

Pictures go to out/map/ (not committed):
    top.png                 the baked scene from straight above, 4 px per metre, north up
    osm_reference.png       the same area drawn directly from the raw OSM file
    top_overlay.png         OSM building outlines and road centrelines drawn over the render
    overlay_<place>.png     crops of the overlay
    street_<place>.png      street-level views, air_<n>.png oblique views
The probe result is merged into map_data/built/report.json under "checks". Timings (scene load,
instantiate) change from run to run, so they go to out/map/timings.json and not into the report.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
from pathlib import Path

from common import BUILT, CACHE, OUT, RAW, RECT_X, RECT_NN, ROOT

PX = 4                      # pixels per metre in the top-down pictures
SHOTS = OUT / "map"
W = int((RECT_X[1] - RECT_X[0]) * PX)
H = int((RECT_NN[1] - RECT_NN[0]) * PX)


def godot_binary() -> str:
    for cand in (os.environ.get("GODOT", ""), "/opt/godot/Godot_v4.8-stable_linux.x86_64",
                 shutil.which("godot") or "", shutil.which("godot4") or ""):
        if cand and Path(cand).exists():
            return cand
    raise SystemExit("Godot 4.8 not found: set the GODOT environment variable to its path")


def run_godot(args: list[str], display: bool) -> int:
    cmd = [godot_binary(), "--path", str(ROOT)]
    if display:
        cmd += ["--audio-driver", "Dummy"]
    cmd += args
    if display:
        if sys.platform.startswith("linux") and not os.environ.get("DISPLAY") and shutil.which("xvfb-run"):
            cmd = ["xvfb-run", "-a", "-s", "-screen 0 1920x1080x24"] + cmd
    else:
        cmd.insert(1, "--headless")
    print("[checks] " + " ".join(cmd), flush=True)
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    for line in proc.stdout.splitlines():
        if line.strip() and ("ERROR" in line or "WARNING" in line or line.startswith(("shots:", "probe:", "bake:"))):
            print("    " + line)
    return proc.returncode


def heading_vec(deg: float):
    r = math.radians(deg)
    return math.sin(r), -math.cos(r)        # x, z


def shot_list(places: dict) -> list:
    shots = [{"name": "top", "ortho": float(RECT_NN[1] - RECT_NN[0]), "pos": [0, 700, 0], "look_at": [0, 0, 0],
              "up": [0, 0, -1], "size": [W, H], "shadows": False}]
    views = {
        "oxford_circus": (-8.0, 1.7, 0.0), "cambridge_circus": (-8.0, 1.7, 0.0), "regent_street_curve": (-10.0, 1.7, 0.0),
        "old_compton_street": (-6.0, 1.7, 0.0), "soho_square": (-6.0, 1.7, 0.0), "piccadilly_circus": (-8.0, 1.7, 0.0),
        "st_giles_circus": (-8.0, 1.7, 0.0), "golden_square": (-6.0, 1.7, 0.0),
    }
    for key, (back, eye, _) in views.items():
        if key not in places:
            continue
        p = places[key]
        dx, dz = heading_vec(p["heading_deg"])
        pos = [p["x"] + dx * back, p["y"] + eye, p["z"] + dz * back]
        look = [p["x"] + dx * 60.0, p["y"] + 6.0, p["z"] + dz * 60.0]
        shots.append({"name": "street_" + key, "pos": pos, "look_at": look, "fov": 68, "size": [1600, 900]})
    if "oxford_circus" in places:
        p = places["oxford_circus"]
        shots.append({"name": "kerb_oxford_circus", "pos": [p["x"] + 2.0, p["y"] + 0.5, p["z"] + 5.5],
                      "look_at": [p["x"] + 14.0, p["y"] + 0.1, p["z"] - 1.0], "fov": 55, "size": [1600, 900]})
    shots.append({"name": "air_1", "pos": [-640, 260, 330], "look_at": [-150, 0, -40], "fov": 55, "size": [1600, 900]})
    shots.append({"name": "air_2", "pos": [520, 190, -560], "look_at": [200, 20, -180], "fov": 55, "size": [1600, 900]})
    if "centre_point" in places:
        p = places["centre_point"]
        shots.append({"name": "air_centre_point", "pos": [p["building_x"] - 190, 95, p["building_z"] + 200],
                      "look_at": [p["building_x"], 55, p["building_z"]], "fov": 60, "size": [1600, 900]})
    return shots


def px(x: float, n: float):
    return ((x - RECT_X[0]) * PX, (RECT_NN[1] - n) * PX)


def reference_and_overlay(places: dict) -> None:
    """Draw the raw OSM (not the built graph) and lay it over the render."""
    from PIL import Image, ImageDraw

    import osm as osm_mod

    Image.MAX_IMAGE_PIXELS = None
    data = osm_mod.load(RAW / "soho_osm.xml")
    report = json.loads((BUILT / "report.json").read_text())
    sh = report.get("alignment", {})
    if sh.get("applied"):
        osm_mod.shift(data, sh["dx_east_m"], sh["dn_north_m"])

    ref = Image.new("RGB", (W, H), (236, 234, 228))
    dr = ImageDraw.Draw(ref)
    for g in data.greens:
        dr.polygon([px(x, n) for x, n in g.exterior.coords], fill=(190, 215, 170))
    nominal = {"primary": 11, "secondary": 9, "tertiary": 7.5, "unclassified": 6, "residential": 6,
               "living_street": 5, "service": 3.5, "pedestrian": 6}
    lines = []
    for w in data.highways:
        hw = w.tags.get("highway")
        if w.tags.get("area") == "yes" or w.tags.get("tunnel") == "yes":
            continue
        pts = [px(*data.nodes[r]) for r in w.refs if r in data.nodes]
        if len(pts) < 2:
            continue
        if hw in osm_mod.DRIVABLE:
            lines.append((pts, "drive", nominal.get(hw.replace("_link", ""), 6)))
        elif hw == "pedestrian":
            lines.append((pts, "ped", 6))
        elif hw in ("footway", "path", "steps", "cycleway") and w.tags.get("footway") not in ("sidewalk", "crossing"):
            lines.append((pts, "foot", 1.5))
    for pts, kind, width in lines:
        col = {"drive": (70, 72, 78), "ped": (200, 180, 150), "foot": (170, 150, 150)}[kind]
        dr.line(pts, fill=col, width=max(1, int(width * PX)), joint="curve")
    outlines = [b for b in data.buildings if not b.is_part]
    for b in outlines:
        dr.polygon([px(x, n) for x, n in b.poly.exterior.coords], fill=(214, 196, 178), outline=(150, 60, 50))
    ref.save(SHOTS / "osm_reference.png")

    top_path = SHOTS / "top.png"
    if not top_path.exists():
        print("[checks] no top.png: overlay skipped")
        return
    top = Image.open(top_path).convert("RGB")
    if top.size != (W, H):
        top = top.resize((W, H))
    over = top.copy()
    do = ImageDraw.Draw(over)
    for b in outlines:
        do.line([px(x, n) for x, n in b.poly.exterior.coords], fill=(255, 40, 40), width=1)
    for pts, kind, _w in lines:
        do.line(pts, fill={"drive": (255, 230, 0), "ped": (0, 230, 255), "foot": (255, 0, 255)}[kind], width=1)
    over.save(SHOTS / "top_overlay.png")
    small = top.resize((W // 3, H // 3), Image.LANCZOS)
    small.save(SHOTS / "top_small.png")
    ref.resize((W // 3, H // 3), Image.LANCZOS).save(SHOTS / "osm_reference_small.png")
    # where the game data sits: parking slots, exits, helipads and named places
    doc = json.loads((BUILT / "places.json").read_text())
    note = top.copy()
    dn = ImageDraw.Draw(note)
    for s in doc["parking"]:
        dx, dz = heading_vec(s["heading_deg"])
        ln, wd = {"car": (5.0, 1.9), "van": (5.8, 2.1), "scooter": (2.0, 0.9)}[s["kind"]]
        c = [(s["x"] + dx * a * ln / 2 - dz * b * wd / 2, s["z"] + dz * a * ln / 2 + dx * b * wd / 2)
             for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        col = {"car": (0, 220, 255), "van": (255, 160, 0), "scooter": (255, 80, 255)}[s["kind"]]
        dn.polygon([px(x, -z) for x, z in c], outline=col)
        fx, fz = px(s["x"] + dx * ln / 2, -(s["z"] + dz * ln / 2))
        dn.ellipse([fx - 2, fz - 2, fx + 2, fz + 2], fill=col)            # the dot marks the front
    for e in doc["exits"]:
        x0, y0 = px(e["x"], -e["z"])
        x1, y1 = px(e["x"] + e["dir_x"] * 15.0, -(e["z"] + e["dir_z"] * 15.0))
        col = (255, 0, 200) if e["kind"] == "road" else (255, 255, 0)
        dn.line([x0, y0, x1, y1], fill=col, width=3)
        hw = e["width"] / 2.0
        dn.line([px(e["x"] - e["dir_z"] * hw, -(e["z"] + e["dir_x"] * hw)),
                 px(e["x"] + e["dir_z"] * hw, -(e["z"] - e["dir_x"] * hw))], fill=col, width=3)
    for hp in doc["helipads"]:
        cx, cy = px(hp["x"], -hp["z"])
        r = hp["radius"] * PX
        dn.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(255, 255, 255), width=3)
    for key, p in places.items():
        cx, cy = px(p["x"], -p["z"])
        dx, dz = heading_vec(p["heading_deg"])
        dn.ellipse([cx - 6, cy - 6, cx + 6, cy + 6], fill=(60, 255, 60))
        dn.line([cx, cy, cx + dx * 40, cy + dz * 40], fill=(60, 255, 60), width=3)
    bd = [px(x, -z) for x, z in doc["boundary"]]
    dn.line(bd + [bd[0]], fill=(255, 60, 60), width=3)
    note.save(SHOTS / "top_places.png")
    note.resize((W // 3, H // 3), Image.LANCZOS).save(SHOTS / "top_places_small.png")
    half = 130
    for key, p in places.items():
        cx, cy = px(p.get("junction_x", p["x"]), -p.get("junction_z", p["z"]))
        box = (int(cx - half * PX), int(cy - half * PX), int(cx + half * PX), int(cy + half * PX))
        note.crop(box).save(SHOTS / ("places_%s.png" % key))
    for key, p in places.items():
        cx, cy = px(p.get("junction_x", p["x"]), -p.get("junction_z", p["z"]))
        box = (int(cx - half * PX), int(cy - half * PX), int(cx + half * PX), int(cy + half * PX))
        over.crop(box).save(SHOTS / ("overlay_%s.png" % key))
        top.crop(box).save(SHOTS / ("top_%s.png" % key))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--no-shots", action="store_true", help="skip the pictures (they need a display or xvfb)")
    ap.add_argument("--no-probe", action="store_true", help="skip the physics probe")
    ap.add_argument("--wetness", type=float, default=0.0)
    ap.add_argument("--night", type=float, default=0.0)
    args = ap.parse_args()
    places = json.loads((BUILT / "places.json").read_text())["places"]
    code = 0
    if not args.no_shots:
        SHOTS.mkdir(parents=True, exist_ok=True)
        cfg = {"out_dir": "res://out/map/", "wetness": args.wetness, "night": args.night, "shots": shot_list(places)}
        (SHOTS / "shots.json").write_text(json.dumps(cfg, indent=1))
        rc = run_godot(["--script", "res://tools/godot/map_shots.gd", "--", "res://out/map/shots.json"], display=True)
        if rc != 0:
            print("[checks] pictures failed (exit %d)" % rc)
            code = 1
        reference_and_overlay(places)
    if not args.no_probe:
        rc = run_godot(["--script", "res://tools/godot/map_probe.gd"], display=False)
        result_path = CACHE / "probe" / "probe_result.json"
        if rc != 0 or not result_path.exists():
            print("[checks] probe failed (exit %d)" % rc)
            return 1
        res = json.loads(result_path.read_text())
        report_path = BUILT / "report.json"
        report = json.loads(report_path.read_text())
        rays = res["rays"]
        sweep = res["edge_sweep"]
        # paint is laid 2 cm above the road: under 1 cm it flickers or sinks, over 4 cm it floats
        paint = report.get("markings", {}).get("paint_above_ground_m", [0.02, 0.02])
        paint_ok = paint[0] >= 0.01 and paint[1] <= 0.04
        ok = rays["holes"] == 0 and rays["height_errors_over_tolerance"] == 0 and sweep["blocked_edges"] == 0 \
            and all(r["clear"] for r in res["route_sweep"].values()) and paint_ok
        report["checks"] = {
            "passed": ok,
            "paint_above_ground_m": paint,
            "load": {k: v for k, v in res["load"].items() if not k.endswith("_ms")},
            "rays": {k: v for k, v in rays.items() if not k.startswith("first_")},
            "ray_holes": rays["first_holes"], "ray_height_errors": rays["first_height_errors"],
            "edge_sweep": sweep,
            "route_sweep": res["route_sweep"],
        }
        with open(report_path, "w") as f:
            json.dump(report, f, indent=1)
            f.write("\n")
        SHOTS.mkdir(parents=True, exist_ok=True)
        timings = {k: v for k, v in res["load"].items() if k.endswith("_ms")}
        (SHOTS / "timings.json").write_text(json.dumps(timings, indent=1) + "\n")
        print("[checks] timings: " + ", ".join("%s %.1f" % (k, v) for k, v in sorted(timings.items())))
        print("[checks] probe: %d rays, %d holes, %d height errors, %d blocked edges, routes %s, "
              "paint %.1f to %.1f cm above the road -> %s"
              % (rays["samples"], rays["holes"], rays["height_errors_over_tolerance"], sweep["blocked_edges"],
                 {k: ("clear" if v["clear"] else "BLOCKED") for k, v in res["route_sweep"].items()},
                 paint[0] * 100.0, paint[1] * 100.0, "PASS" if ok else "FAIL"))
        if not ok:
            code = 1
    return code


if __name__ == "__main__":
    sys.exit(main())
