"""Street names for the corner map: where each is set, and at what angle."""
from __future__ import annotations

import math

from shapely.ops import linemerge

from common import r2

LABEL_KINDS = ("drive", "ped", "foot")
EVERY = 420.0            # metres between two settings of a name along one street
APART = 160.0            # no two settings of the same name nearer than this
SHORTEST = 24.0          # a street shorter than this gets no name


def street_labels(net) -> list:
    """[{text, x, z, angle_deg, cls}]. angle_deg is measured in the map plane (x right, z down)
    and kept within -90..90, so that the text reads left to right."""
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
        lines.sort(key=lambda l: (-l.length, l.bounds))
        cls = max(use, key=lambda e: e.line.length)
        cls_name = cls.cls if cls.kind == "drive" else ("pedestrian" if cls.kind == "ped" else "footway")
        pairs = {e.id: e.pair for e in use if e.pair >= 0}
        placed = []
        for line in lines:
            if line.length < SHORTEST:
                continue
            count = max(1, int(round(line.length / EVERY)))
            for k in range(count):
                s = line.length * (k + 0.5) / count
                p = line.interpolate(s)
                x, n = p.x, p.y
                if any(math.hypot(x - px, n - pn) < APART for px, pn in placed):
                    continue
                a = line.interpolate(max(0.0, s - 4.0))
                b = line.interpolate(min(line.length, s + 4.0))
                if pairs:
                    # a dual carriageway is two lines: put the name between them
                    near = min(use, key=lambda e: e.line.distance(p))
                    if near.pair >= 0:
                        q = net.edges[near.pair].line
                        if q.distance(p) < 16.0:
                            qp = q.interpolate(q.project(p))
                            x, n = (p.x + qp.x) / 2.0, (p.y + qp.y) / 2.0
                ang = math.degrees(math.atan2(-(b.y - a.y), b.x - a.x))     # x right, z down
                if ang > 90.0:
                    ang -= 180.0
                elif ang < -90.0:
                    ang += 180.0
                placed.append((x, n))
                labels.append({"text": name, "x": r2(x), "z": r2(-n), "angle_deg": round(ang, 1), "cls": cls_name})
    return labels
