"""Flat 2D data for the minimap and the full-screen map."""
from __future__ import annotations

import math

import numpy as np
from shapely.geometry import LineString, Point
from shapely.ops import linemerge, unary_union

from common import r2

LABEL_KINDS = ("drive", "ped", "foot")


def _ring(coords) -> list:
    out = []
    for x, n in list(coords)[:-1]:
        out.append(round(float(x), 1))
        out.append(round(float(-n), 1))
    return out


def _rings(geoms, tolerance: float, min_area: float) -> list:
    out = []
    for g in geoms:
        g = g.simplify(tolerance, preserve_topology=True)
        for p in ([g] if g.geom_type == "Polygon" else list(getattr(g, "geoms", []))):
            if p.geom_type == "Polygon" and not p.is_empty and p.area >= min_area:
                out.append(_ring(p.exterior.coords))
    return out


def street_labels(net) -> list:
    by_name = {}
    for e in net.edges:
        if e.name and e.kind in LABEL_KINDS:
            by_name.setdefault(e.name, []).append(e)
    labels = []
    for name in sorted(by_name):
        es = by_name[name]
        carriage = [e for e in es if e.kind != "foot"]
        use = carriage or es
        merged = linemerge([e.line for e in use])
        lines = [merged] if merged.geom_type == "LineString" else list(merged.geoms)
        lines.sort(key=lambda l: -l.length)
        total = sum(l.length for l in lines)
        if total < 12.0:
            continue
        cls = max(use, key=lambda e: e.line.length)
        cls_name = cls.cls if cls.kind == "drive" else ("pedestrian" if cls.kind == "ped" else "footway")
        spots = []
        main = lines[0]
        if main.length > 260.0:
            spots = [(main, 0.27), (main, 0.73)]
        elif len(lines) > 1 and lines[1].length > 90.0 and lines[1].distance(main) > 60.0:
            spots = [(main, 0.5), (lines[1], 0.5)]
        else:
            spots = [(main, 0.5)]
        for line, frac in spots:
            s = line.length * frac
            p = line.interpolate(s)
            a = line.interpolate(max(0.0, s - 4.0))
            b = line.interpolate(min(line.length, s + 4.0))
            x, n = p.x, p.y
            # a dual carriageway is two lines: put the name between them
            near = min(use, key=lambda e: e.line.distance(p))
            if near.pair >= 0:
                q = net.edges[near.pair].line
                d = q.distance(p)
                if d < 16.0:
                    qp = q.interpolate(q.project(p))
                    x, n = (p.x + qp.x) / 2.0, (p.y + qp.y) / 2.0
            ang = math.degrees(math.atan2(-(b.y - a.y), b.x - a.x))     # x right, z down
            if ang > 90.0:
                ang -= 180.0
            elif ang < -90.0:
                ang += 180.0
            labels.append({"text": name, "x": r2(x), "z": r2(-n), "angle_deg": round(ang, 1), "cls": cls_name})
    return labels


def build(net, units, greens, waters, plazas) -> dict:
    b_rings, b_heights = [], []
    for u in units:
        g = u.poly.simplify(0.4, preserve_topology=True)
        for p in ([g] if g.geom_type == "Polygon" else list(getattr(g, "geoms", []))):
            if p.geom_type == "Polygon" and not p.is_empty and p.area >= 6.0:
                b_rings.append(_ring(p.exterior.coords))
                b_heights.append(round(float(u.height), 1))
    return {
        "note": "flat rings are [x, z, x, z, ...] in world metres; angle_deg is measured in the map plane "
                "(x right, z down), kept within -90..90 so text reads left to right",
        "buildings": b_rings,
        "building_heights": b_heights,
        "parks": _rings(greens, 0.3, 4.0),
        "water": _rings(waters, 0.2, 1.0),
        "plazas": _rings(plazas, 0.3, 10.0),
        "labels": street_labels(net),
    }
