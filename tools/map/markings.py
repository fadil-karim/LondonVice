"""Road paint: centre and lane lines, stop lines, crossings, one-way arrows, double yellow lines.

A tile's paint is worked out on its own, like its ground. What is written down is not a mesh:
a line is kept as the points along its middle, with its width, and the game makes a ribbon of
it when it loads the tile. The points already include one wherever the line passes from one
flat triangle of the ground to the next (ground.split_line), and each has the height of the
road under it, on the ground or on a bridge, so the ribbon bends exactly where the road does.
Shapes that are not lines (the bars of a crossing, an arrow) are kept as triangles, cut to the
ground's triangles in the same way.
"""
from __future__ import annotations

import math

import numpy as np
import shapely
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import substring, unary_union
from shapely.strtree import STRtree

import ground as ground_mod

LIFT = 0.02                  # metres above the road; the game adds it
WHITE, YELLOW = 0, 1
COLOURS = [(0.90, 0.90, 0.88), (0.86, 0.68, 0.10)]      # sRGB, in the order of the numbers above
NARROW_MAX = 7.6             # double yellow lines on streets up to this wide
YELLOW_CLASSES = ("tertiary", "unclassified", "residential", "living_street")
REACH = 24.0                 # metres beyond the tile that roads are looked at


class Paint:
    """The paint of one tile. Lines are cut off at the tile's edge, where the next tile's
    begin; a shape belongs to the tile its middle is in."""

    def __init__(self, rect):
        self.rect = rect
        self.box = box(*rect)
        self.lines = []          # (points (k, 2) in plan, width, colour, what it lies on)
        self.shapes = []         # (triangles (m, 3, 2) in plan, colour, what it lies on)
        self.on = ""             # what is painted next lies on: "" the ground, or a deck's name

    def strip(self, line, width: float, colour: int) -> None:
        """A ribbon of `width` along a LineString (or coordinate list)."""
        if not isinstance(line, LineString):
            line = LineString(line)
        if line.is_empty or line.length < 0.05:
            return
        x0, n0, x1, n1 = self.rect
        lx0, ln0, lx1, ln1 = line.bounds
        if lx1 < x0 or lx0 > x1 or ln1 < n0 or ln0 > n1:
            return
        pieces = [line]
        if lx0 < x0 or lx1 > x1 or ln0 < n0 or ln1 > n1:
            inside = line.intersection(self.box)
            pieces = [g for g in (inside.geoms if hasattr(inside, "geoms") else [inside])
                      if g.geom_type == "LineString" and g.length >= 0.05]
        for piece in pieces:
            p = ground_mod.split_line(np.asarray(piece.coords)[:, :2])
            d = p[1:] - p[:-1]
            keep = np.concatenate([[True], np.hypot(d[:, 0], d[:, 1]) > 1e-6])
            p = p[keep]
            if len(p) >= 2:
                self.lines.append((p, float(width), colour, self.on))

    def dashes(self, line: LineString, width: float, colour: int, mark: float, gap: float, phase: float = 0.0) -> None:
        length = line.length
        s = phase
        while s < length - 0.3:
            e = min(s + mark, length)
            if e - s > 0.3:
                self.strip(substring(line, s, e), width, colour)
            s += mark + gap

    def add(self, tri_xn, colour: int) -> None:
        t = np.asarray(tri_xn, dtype=np.float64).reshape(-1, 3, 2)
        if not len(t):
            return
        mid = t.reshape(-1, 2).mean(axis=0)
        x0, n0, x1, n1 = self.rect
        if not (x0 <= mid[0] < x1 and n0 <= mid[1] < n1):
            return
        a, b, c = t[:, 0], t[:, 1], t[:, 2]
        area2 = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
        keep = np.abs(area2) > 1e-8
        t = t[keep]
        ccw = area2[keep] > 0
        t[ccw] = t[ccw][:, ::-1]                     # clockwise in plan faces up in the game
        cut = ground_mod.slice_triangles(t)
        if len(cut):
            self.shapes.append((cut, colour, self.on))

    def quad(self, centre, along, half_len: float, half_wid: float, colour: int) -> None:
        """Rectangle centred at `centre`, long axis `along` (unit vector)."""
        c = np.asarray(centre, dtype=np.float64)
        a = np.asarray(along, dtype=np.float64)
        l = np.array([-a[1], a[0]])
        p0 = c - a * half_len - l * half_wid
        p1 = c + a * half_len - l * half_wid
        p2 = c + a * half_len + l * half_wid
        p3 = c - a * half_len + l * half_wid
        self.add(np.array([[p0, p1, p2], [p0, p2, p3]]), colour)

    def arrays(self, fields) -> dict:
        """What goes into the tile file. x east, y up and z south, as the game has them.
        fields: {"": the terrain, a deck's name: its heights}."""
        def placed(pts, on):
            y = fields[on].y(pts[:, 0], pts[:, 1]) if len(pts) else np.zeros(0)
            return np.stack([pts[:, 0], y, -pts[:, 1]], axis=1)

        pts = [placed(p, on) for p, _w, _c, on in self.lines]
        tri = [placed(t.reshape(-1, 2), on) for t, _c, on in self.shapes]
        return {
            "line_pts": (np.concatenate(pts) if pts else np.zeros((0, 3))).astype(np.float32),
            "line_n": np.array([len(p) for p, _w, _c, _on in self.lines], dtype=np.int32),
            "line_w": np.array([w for _p, w, _c, _on in self.lines], dtype=np.float32),
            "line_c": np.array([c for _p, _w, c, _on in self.lines], dtype=np.uint8),
            "tri_pts": (np.concatenate(tri) if tri else np.zeros((0, 3))).astype(np.float32),
            "tri_c": np.concatenate([np.full(len(t), c, dtype=np.uint8) for t, c, _on in self.shapes])
            if self.shapes else np.zeros(0, dtype=np.uint8),
        }


def _on(e) -> str:
    """What an edge's paint lies on: the ground, or the deck the edge is on."""
    return "d%d" % e.deck if e.deck else ""


def _tangent(line: LineString, s: float):
    a = line.interpolate(max(0.0, s - 0.5))
    b = line.interpolate(min(line.length, s + 0.5))
    dx, dn = b.x - a.x, b.y - a.y
    ln = math.hypot(dx, dn) or 1.0
    return dx / ln, dn / ln


def _dir_away(e, nd):
    """Unit vector along the edge, pointing away from node nd."""
    c = list(e.line.coords)
    if e.a == nd.id:
        p, q = c[0], c[1]
    else:
        p, q = c[-1], c[-2]
    dx, dn = q[0] - p[0], q[1] - p[1]
    ln = math.hypot(dx, dn) or 1.0
    return dx / ln, dn / ln


def _turn_between(e, o, nd) -> float:
    a = _dir_away(e, nd)
    b = _dir_away(o, nd)
    return math.pi - math.acos(max(-1.0, min(1.0, a[0] * b[0] + a[1] * b[1])))


def trim_at(look, e, nid: int) -> float:
    """How far an edge's markings stop short of one of its ends."""
    nd = look.nodes[nid]
    carriage = [look.edges[i] for i in nd.edges if look.edges[i].kind in ("drive", "ped")]
    others = [o for o in carriage if o.id != e.id]
    if len(others) >= 2 or (len(others) == 1 and _turn_between(e, others[0], nd) > math.radians(40)):
        return max(o.width for o in others) / 2.0 + 1.2
    if len(others) == 0:
        return 1.0
    return 0.0


def build(look, rect, surfaces: dict, fields, parking_rects=None):
    """The paint of the tile `rect` (x0, n0, x1, n1). surfaces: roads.Surfaces.window() for a
    window that holds it. fields: the heights paint is laid on, {"": the terrain, a deck's
    name: that deck}. parking_rects: the parking bays near it, which yellow lines stop at.
    Returns (arrays for the tile file, counts)."""
    paint = Paint(rect)
    edges = look.edges
    near = look.edges_near(rect, REACH)
    drive = [e for e in near if e.kind == "drive"]
    stats = {"centre_lines_m": 0.0, "lane_lines_m": 0.0, "median_lines_m": 0.0, "stop_lines": 0,
             "crossings": 0, "arrows": 0, "yellow_lines_m": 0.0}
    x0, n0, x1, n1 = rect
    trims = {}

    def trim(e, nid):
        key = (e.id, nid)
        if key not in trims:
            trims[key] = trim_at(look, e, nid)
        return trims[key]

    def usable(e):
        return trim(e, e.a), e.line.length - trim(e, e.b)

    def own_share(line) -> float:
        """How much of a line is in this tile: each tile counts its own part and no more."""
        if line.is_empty:
            return 0.0
        lx0, ln0, lx1, ln1 = line.bounds
        if lx0 >= x0 and lx1 <= x1 and ln0 >= n0 and ln1 <= n1:
            return line.length
        return line.intersection(paint.box).length

    # 1. centre lines on two-way roads, lane lines on wide one-way roads
    for e in drive:
        paint.on = _on(e)
        s0, s1 = usable(e)
        if s1 - s0 < 3.0:
            continue
        seg = substring(e.line, s0, s1)
        if e.oneway == 0 and e.pair < 0 and e.width >= 5.4 and e.cls != "service":
            if seg.length < 45.0:
                paint.dashes(seg, 0.12, WHITE, 4.0, 2.0, 1.0)
            else:
                paint.dashes(substring(seg, 0.0, 20.0), 0.12, WHITE, 4.0, 2.0, 1.0)
                paint.dashes(substring(seg, 20.0, seg.length - 20.0), 0.12, WHITE, 2.0, 4.0, 1.0)
                paint.dashes(substring(seg, seg.length - 20.0, seg.length), 0.12, WHITE, 4.0, 2.0, 1.0)
            stats["centre_lines_m"] += own_share(seg)
        elif e.oneway != 0 and e.lanes >= 2 and e.width >= 6.0:
            for i in range(1, e.lanes):
                off = -e.width / 2.0 + i * e.width / e.lanes
                ln = seg.offset_curve(off) if abs(off) > 0.05 else seg
                if ln.is_empty or ln.geom_type != "LineString":
                    continue
                paint.dashes(ln, 0.10, WHITE, 1.0, 5.0, 2.0)
                stats["lane_lines_m"] += own_share(ln)

    # 2. the line between the two halves of a dual carriageway
    for e in drive:
        paint.on = _on(e)
        if e.pair < 0 or look.half_tree is None:
            continue
        s0, s1 = usable(e)
        if s1 - s0 < 4.0:
            continue
        ds = np.arange(s0, s1, 1.0)
        pts = shapely.line_interpolate_point(e.line, ds)
        run, runs = [], []
        for d, p in zip(ds, pts):
            best = None
            for j in look.half_tree.query(p.buffer(14.0, quad_segs=2)):
                c = look.halves[int(j)]
                if c.id == e.id:
                    continue
                dist = c.line.distance(p)
                if dist < 2.0 or dist > 14.0:
                    continue
                te = _tangent(e.line, float(d))
                sc = c.line.project(p)
                tc = _tangent(c.line, sc)
                dot = (te[0] * tc[0] + te[1] * tc[1]) * (e.oneway or 1) * (c.oneway or 1)
                if dot > -0.5:
                    continue
                if best is None or dist < best[0]:
                    best = (dist, c, sc)
            if best is None or best[1].id < e.id:
                if len(run) >= 2:
                    runs.append(run)
                run = []
                continue
            q = best[1].line.interpolate(best[2])
            run.append(((p.x + q.x) / 2.0, (p.y + q.y) / 2.0))
        if len(run) >= 2:
            runs.append(run)
        for r in runs:
            ln = LineString(r).simplify(0.08)
            if ln.length >= 3.0:
                paint.dashes(ln, 0.14, WHITE, 4.0, 2.0, 0.5)
                stats["median_lines_m"] += own_share(ln)

    # 3. stop lines at signals
    def junction_within(nd, e, limit=40.0):
        """Distance along the road from node nd, leaving by edge e, to the next real junction (or None)."""
        dist = 0.0
        cur, edge = nd, e
        for _ in range(12):
            dist += edge.line.length
            if dist > limit:
                return None
            nxt = look.nodes[edge.b if edge.a == cur.id else edge.a]
            if look.carriage_deg[nxt.id] >= 3:
                return dist
            onward = [edges[i] for i in nxt.edges if edges[i].kind == "drive" and i != edge.id]
            if len(onward) != 1:
                return None
            cur, edge = nxt, onward[0]
        return None

    seen_nodes = set()
    for e0 in drive:
        for nid in (e0.a, e0.b):
            if nid in seen_nodes:
                continue
            seen_nodes.add(nid)
            nd = look.nodes[nid]
            if not nd.signal:
                continue
            at = [edges[i] for i in nd.edges if edges[i].kind == "drive"]
            approaches = set(e.id for e in at)
            if look.carriage_deg[nd.id] == 2 and len(at) == 2:
                # a signal on the approach to a junction: only the traffic heading for the junction stops here
                tag = look.node_tags.get(nd.osm_id, {}).get("traffic_signals:direction", "")
                at_crossing = look.marked_near_point(nd.x, nd.n, 3.0)
                d0 = junction_within(nd, at[0])
                d1 = junction_within(nd, at[1])
                if tag in ("forward", "backward"):
                    # forward: for traffic moving in the way's direction, which arrives on the edge ending here
                    approaches = {e.id for e in at if (e.b == nd.id) == (tag == "forward")}
                elif at_crossing and d0 is None and d1 is None:
                    pass                                         # mid-block crossing: both directions stop
                elif d0 is not None and (d1 is None or d0 < d1):
                    approaches = {at[1].id}                      # junction lies beyond edge 0: arrive along edge 1
                elif d1 is not None:
                    approaches = {at[0].id}
            for e in at:
                if e.id not in approaches:
                    continue
                at_b = e.b == nd.id
                if (at_b and e.oneway == -1) or ((not at_b) and e.oneway == 1):
                    continue                                     # traffic leaves the node along this edge
                paint.on = _on(e)
                back = max(trim(e, nd.id), 2.6) + 0.4
                if e.line.length < back + 1.5:
                    continue
                s = e.line.length - back if at_b else back
                p = e.line.interpolate(s)
                tx, tn = _tangent(e.line, s)
                if not at_b:
                    tx, tn = -tx, -tn                            # now pointing towards the node
                lx, ln_ = -tn, tx                                # left of the approach
                half = e.width / 2.0
                if e.oneway != 0:
                    a_off, b_off = -(half - 0.25), (half - 0.25)
                else:
                    a_off, b_off = 0.12, (half - 0.25)
                if b_off - a_off < 1.0:
                    continue
                p0 = (p.x + lx * a_off, p.y + ln_ * a_off)
                p1 = (p.x + lx * b_off, p.y + ln_ * b_off)
                paint.strip([p0, p1], 0.30, WHITE)
                if x0 <= p.x < x1 and n0 <= p.y < n1:
                    stats["stop_lines"] += 1

    # 4. striped crossings
    for c in look.crossings_near(rect, 4.0):
        e = edges[c["edge"]]
        paint.on = _on(e)
        s = e.line.project(Point(c["x"], c["n"]))
        tx, tn = _tangent(e.line, s)
        lx, ln_ = -tn, tx
        half = e.width / 2.0 - 0.15
        n_stripes = int(math.floor((2 * half) / 1.0))
        if n_stripes < 2:
            continue
        start = -((n_stripes - 1) * 1.0) / 2.0
        for i in range(n_stripes):
            off = start + i * 1.0
            paint.quad((c["x"] + lx * off, c["n"] + ln_ * off), (tx, tn), 1.3, 0.25, WHITE)
        if x0 <= c["x"] < x1 and n0 <= c["n"] < n1:
            stats["crossings"] += 1

    # 5. arrows on one-way streets
    for e in drive:
        paint.on = _on(e)
        if e.oneway == 0 or e.pair >= 0 or e.cls == "service" or e.width < 3.4:
            continue
        s0, s1 = usable(e)
        if s1 - s0 < 22.0:
            continue
        entry = s0 + 9.0 if e.oneway == 1 else s1 - 9.0
        spots = [entry]
        k = 1
        while True:
            s = entry + k * 48.0 * (1 if e.oneway == 1 else -1)
            if s < s0 + 6.0 or s > s1 - 6.0:
                break
            spots.append(s)
            k += 1
        crossings_s = [e.line.project(Point(c["x"], c["n"])) for c in look.cross_by_edge.get(e.id, [])]
        for s in spots:
            if any(abs(s - cs) < 5.0 for cs in crossings_s):
                continue
            p = e.line.interpolate(s)
            tx, tn = _tangent(e.line, s)
            if e.oneway == -1:
                tx, tn = -tx, -tn
            f = np.array([tx, tn])
            l = np.array([-tn, tx])
            c0 = np.array([p.x, p.y])
            shaft = [c0 - f * 2.0 - l * 0.11, c0 + f * 0.7 - l * 0.11, c0 + f * 0.7 + l * 0.11, c0 - f * 2.0 + l * 0.11]
            head = [c0 + f * 0.7 - l * 0.42, c0 + f * 2.0, c0 + f * 0.7 + l * 0.42]
            before = len(paint.shapes)
            paint.add(np.array([[shaft[0], shaft[1], shaft[2]], [shaft[0], shaft[2], shaft[3]], head]), WHITE)
            if len(paint.shapes) > before:
                stats["arrows"] += 1

    # 6. double yellow lines along the kerbs of the narrow streets
    paint.on = ""
    narrow = [e for e in drive if e.cls in YELLOW_CLASSES and e.width <= NARROW_MAX and e.pair < 0 and not e.deck]
    if narrow:
        patch = box(x0 - 2.0, n0 - 2.0, x1 + 2.0, n1 + 2.0)
        blocks = [b for b in surfaces["road_blocks"] if b.intersects(patch)]
        road = patch.difference(unary_union(blocks)) if blocks else patch
        zone = unary_union([e.line.buffer(e.width / 2.0 + 0.9, quad_segs=3) for e in narrow])
        narrow_ids = {e.id for e in narrow}
        wide = [e.line.buffer(e.width / 2.0 + 0.5, quad_segs=3, cap_style="flat") for e in drive
                if e.id not in narrow_ids and e.line.length > 1.0]
        if wide:
            zone = zone.difference(unary_union(wide))
        blocked = [r.buffer(0.5, quad_segs=1) for r in (parking_rects or [])]
        blocked += [Point(c["x"], c["n"]).buffer(2.2, quad_segs=2) for c in look.crossings_near(rect, 6.0)]
        if blocked:
            zone = zone.difference(unary_union(blocked))
        zone = zone.intersection(paint.box)
        if not zone.is_empty and not road.is_empty:
            for inset in (0.22, 0.40):
                ring = road.buffer(-inset, quad_segs=3, join_style="mitre", mitre_limit=2.0).boundary
                lines = ring.intersection(zone)
                for g in (lines.geoms if hasattr(lines, "geoms") else [lines]):
                    for h in (g.geoms if g.geom_type == "MultiLineString" else [g]):
                        if h.geom_type == "LineString" and h.length >= 2.0:
                            paint.strip(h.simplify(0.02), 0.09, YELLOW)
                            stats["yellow_lines_m"] += h.length / 2.0
    for k in list(stats):
        if isinstance(stats[k], float):
            stats[k] = round(stats[k], 1)
    out = paint.arrays(fields)
    stats["lines"] = int(len(out["line_n"]))
    stats["line_points"] = int(len(out["line_pts"]))
    stats["shape_triangles"] = int(len(out["tri_c"]))
    return out, stats
