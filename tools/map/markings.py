"""Road paint: centre and lane lines, stop lines, crossings, one-way arrows, double yellow lines.

Everything is thin geometry laid a couple of centimetres above the road and
draped on the same height function as the ground.
"""
from __future__ import annotations

import math

import numpy as np
import shapely
from shapely.geometry import LineString, Point
from shapely.ops import substring, unary_union
from shapely.strtree import STRtree

import ground as ground_mod
from common import RECT_X, RECT_NN

LIFT = 0.02
WHITE = (0.90, 0.90, 0.88)
YELLOW = (0.86, 0.68, 0.10)
CHUNK = 64.0
NARROW_MAX = 7.6             # double yellow lines on streets up to this wide
YELLOW_CLASSES = ("tertiary", "unclassified", "residential", "living_street")


class Paint:
    def __init__(self, terrain):
        self.terrain = terrain
        self.tris = []       # (m, 3, 2) plan
        self.cols = []       # (m, 3)
        self.fits = []       # (m,) already bends where the ground does
        self.above = (LIFT, LIFT)   # least and most that any paint ends up above the ground, metres

    def add(self, tri_xn: np.ndarray, colour, fits: bool = False) -> None:
        """fits: the triangles already bend where the ground does (a ribbon from strip()).
        Anything else is cut to the ground's own triangles before it is laid."""
        t = np.asarray(tri_xn, dtype=np.float64).reshape(-1, 3, 2)
        if len(t) == 0:
            return
        a, b, c = t[:, 0], t[:, 1], t[:, 2]
        area2 = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
        keep = np.abs(area2) > 1e-8
        t = t[keep]
        ccw = area2[keep] > 0
        t[ccw] = t[ccw][:, ::-1]
        self.tris.append(t)
        self.cols.append(np.tile(np.asarray(colour, dtype=np.float64), (len(t), 1)))
        self.fits.append(np.full(len(t), fits))

    def strip(self, line, width: float, colour) -> None:
        """A ribbon of `width` along a LineString (or coordinate list)."""
        if not isinstance(line, LineString):
            line = LineString(line)
        if line.is_empty or line.length < 0.05:
            return
        p = np.asarray(line.coords)[:, :2]
        if self.terrain.has_lidar:
            p = ground_mod.split_line(p)
        d = p[1:] - p[:-1]
        ln = np.hypot(d[:, 0], d[:, 1])
        ok = np.concatenate([[True], ln > 1e-6])
        p = p[ok]
        if len(p) < 2:
            return
        d = p[1:] - p[:-1]
        d /= np.hypot(d[:, 0], d[:, 1])[:, None]
        nrm = np.stack([-d[:, 1], d[:, 0]], axis=1)              # left of travel
        vn = np.zeros_like(p)
        vn[0], vn[-1] = nrm[0], nrm[-1]
        if len(p) > 2:
            s = nrm[:-1] + nrm[1:]
            sl = np.hypot(s[:, 0], s[:, 1])
            sl[sl < 1e-6] = 1.0
            m = s / sl[:, None]
            cosh = np.clip((m * nrm[:-1]).sum(axis=1), 0.35, 1.0)   # mitre, limited
            vn[1:-1] = m / cosh[:, None]
        left = p + vn * (width / 2.0)
        right = p - vn * (width / 2.0)
        tris = np.concatenate([
            np.stack([left[:-1], right[:-1], right[1:]], axis=1),
            np.stack([left[:-1], right[1:], left[1:]], axis=1)])
        self.add(tris, colour, fits=True)

    def dashes(self, line: LineString, width: float, colour, mark: float, gap: float, phase: float = 0.0) -> None:
        length = line.length
        s = phase
        while s < length - 0.3:
            e = min(s + mark, length)
            if e - s > 0.3:
                self.strip(substring(line, s, e), width, colour)
            s += mark + gap

    def quad(self, centre, along, half_len: float, half_wid: float, colour) -> None:
        """Rectangle centred at `centre`, long axis `along` (unit vector)."""
        c = np.asarray(centre, dtype=np.float64)
        a = np.asarray(along, dtype=np.float64)
        l = np.array([-a[1], a[0]])
        p0 = c - a * half_len - l * half_wid
        p1 = c + a * half_len - l * half_wid
        p2 = c + a * half_len + l * half_wid
        p3 = c - a * half_len + l * half_wid
        self.add(np.array([[p0, p1, p2], [p0, p2, p3]]), colour)

    @staticmethod
    def _by_colour(cols: np.ndarray) -> list:
        """Row selections, one per colour, in the order the colours first appear."""
        if not len(cols):
            return []
        _values, first, inverse = np.unique(cols, axis=0, return_index=True, return_inverse=True)
        inverse = inverse.reshape(-1)
        return [np.where(inverse == k)[0] for k in np.argsort(first)]

    def chunks(self):
        if not self.tris:
            return {}
        tris = np.concatenate(self.tris)
        cols = np.concatenate(self.cols)
        if self.terrain.has_lidar:
            # Paint lies flat on the ground only if each piece of it is on one flat piece of ground.
            # Ribbons were bent to fit as they were made; everything else is cut to fit here.
            fits = np.concatenate(self.fits)
            parts_t, parts_c = [tris[fits]], [cols[fits]]
            loose_t, loose_c = tris[~fits], cols[~fits]
            for sel in self._by_colour(loose_c):
                cut = ground_mod.slice_triangles(loose_t[sel])
                parts_t.append(cut)
                parts_c.append(np.tile(loose_c[sel][0], (len(cut), 1)))
            tris, cols = np.concatenate(parts_t), np.concatenate(parts_c)
        flat = tris.reshape(-1, 2)
        y = self.terrain.y(flat[:, 0], flat[:, 1]) + LIFT
        if self.terrain.has_lidar:
            # how far the paint really is above the ground: in the middle of each piece and of each edge
            yv = y.reshape(-1, 3)
            mid = tris.mean(axis=1)
            gaps = [yv.mean(axis=1) - self.terrain.y(mid[:, 0], mid[:, 1])]
            for k in range(3):
                e = (tris[:, k] + tris[:, (k + 1) % 3]) / 2.0
                gaps.append((yv[:, k] + yv[:, (k + 1) % 3]) / 2.0 - self.terrain.y(e[:, 0], e[:, 1]))
            gaps = np.concatenate(gaps)
            self.above = (float(gaps.min()), float(gaps.max()))
        pos = np.stack([flat[:, 0], y, -flat[:, 1]], axis=1).astype(np.float32)
        col = np.repeat(cols, 3, axis=0)
        cen = tris.mean(axis=1)
        cx = np.floor((cen[:, 0] - RECT_X[0]) / CHUNK).astype(int)
        cz = np.floor((cen[:, 1] - RECT_NN[0]) / CHUNK).astype(int)
        out = {}
        key = cx * 1000 + cz
        for k in np.unique(key):
            sel = np.where(key == k)[0]
            vs = (sel[:, None] * 3 + np.arange(3)[None, :]).reshape(-1)
            n = len(vs)
            out[(int(k // 1000), int(k % 1000))] = {
                "pos": pos[vs],
                "normal": np.tile(np.array([0.0, 1.0, 0.0], dtype=np.float32), (n, 1)),
                "uv": np.zeros((n, 2), dtype=np.float32),
                "colour": np.concatenate([col[vs], np.ones((n, 1))], axis=1).astype(np.float32),
                "index": np.arange(n, dtype=np.uint32),
            }
        return out

def _tangent(line: LineString, s: float):
    a = line.interpolate(max(0.0, s - 0.5))
    b = line.interpolate(min(line.length, s + 0.5))
    dx, dn = b.x - a.x, b.y - a.y
    ln = math.hypot(dx, dn) or 1.0
    return dx / ln, dn / ln


def junction_trim(net):
    """For each (edge, end) how far its markings should stop short of the node."""
    trim = {}
    for nd in net.nodes:
        drive = [net.edges[i] for i in nd.edges if net.edges[i].kind == "drive"]
        carriage = [net.edges[i] for i in nd.edges if net.edges[i].kind in ("drive", "ped")]
        for e in drive:
            others = [o for o in carriage if o.id != e.id]
            if len(others) >= 2 or (len(others) == 1 and _turn_between(e, others[0], nd) > math.radians(40)):
                t = max(o.width for o in others) / 2.0 + 1.2
            elif len(others) == 0:
                t = 1.0
            else:
                t = 0.0
            trim[(e.id, nd.id)] = t
    return trim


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


def build(net, terrain, parking_rects=None, node_tags=None):
    """Returns (chunks, stats)."""
    paint = Paint(terrain)
    edges = net.edges
    trim = junction_trim(net)
    stats = {"centre_lines_m": 0.0, "lane_lines_m": 0.0, "median_lines_m": 0.0, "stop_lines": 0,
             "crossings": 0, "arrows": 0, "yellow_lines_m": 0.0}

    cross_by_edge = {}
    for c in net.crossings:
        cross_by_edge.setdefault(c["edge"], []).append(c)

    def usable(e):
        ta = trim.get((e.id, e.a), 0.0)
        tb = trim.get((e.id, e.b), 0.0)
        return ta, e.line.length - tb

    # 1. centre lines on two-way roads, lane lines on wide one-way roads
    for e in edges:
        if e.kind != "drive":
            continue
        s0, s1 = usable(e)
        if s1 - s0 < 3.0:
            continue
        seg = substring(e.line, s0, s1)
        if e.oneway == 0 and e.pair < 0 and e.width >= 5.4 and e.cls != "service":
            near_junction = seg.length < 45.0
            if near_junction:
                paint.dashes(seg, 0.12, WHITE, 4.0, 2.0, 1.0)
            else:
                paint.dashes(substring(seg, 0.0, 20.0), 0.12, WHITE, 4.0, 2.0, 1.0)
                paint.dashes(substring(seg, 20.0, seg.length - 20.0), 0.12, WHITE, 2.0, 4.0, 1.0)
                paint.dashes(substring(seg, seg.length - 20.0, seg.length), 0.12, WHITE, 4.0, 2.0, 1.0)
            stats["centre_lines_m"] += seg.length
        elif e.oneway != 0 and e.lanes >= 2 and e.width >= 6.0:
            for i in range(1, e.lanes):
                off = -e.width / 2.0 + i * e.width / e.lanes
                ln = seg.offset_curve(off) if abs(off) > 0.05 else seg
                if ln.is_empty or ln.geom_type != "LineString":
                    continue
                paint.dashes(ln, 0.10, WHITE, 1.0, 5.0, 2.0)
                stats["lane_lines_m"] += ln.length

    # 2. the line between the two halves of a dual carriageway
    halves = [e for e in edges if e.kind == "drive" and e.pair >= 0]
    if halves:
        tree = STRtree([e.line for e in halves])
        for e in halves:
            s0, s1 = usable(e)
            if s1 - s0 < 4.0:
                continue
            ds = np.arange(s0, s1, 1.0)
            pts = shapely.line_interpolate_point(e.line, ds)
            run = []
            runs = []
            for d, p in zip(ds, pts):
                best = None
                for j in tree.query(p.buffer(14.0)):
                    c = halves[int(j)]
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
                    stats["median_lines_m"] += ln.length

    # 3. stop lines at signals
    node_tags = node_tags or {}
    carriage_deg = {nd.id: sum(1 for i in nd.edges if edges[i].kind in ("drive", "ped")) for nd in net.nodes}
    cross_pts = [(c["x"], c["n"]) for c in net.crossings if c["kind"] in ("zebra", "signal")]

    def junction_within(nd, e, limit=40.0):
        """Distance along the road from node nd, leaving by edge e, to the next real junction (or None)."""
        dist = 0.0
        cur, edge = nd, e
        for _ in range(12):
            dist += edge.line.length
            if dist > limit:
                return None
            nxt = net.nodes[edge.b if edge.a == cur.id else edge.a]
            if carriage_deg[nxt.id] >= 3:
                return dist
            onward = [edges[i] for i in nxt.edges if edges[i].kind == "drive" and i != edge.id]
            if len(onward) != 1:
                return None
            cur, edge = nxt, onward[0]
        return None

    for nd in net.nodes:
        if not nd.signal:
            continue
        drive = [edges[i] for i in nd.edges if edges[i].kind == "drive"]
        approaches = set(e.id for e in drive)
        if carriage_deg[nd.id] == 2 and len(drive) == 2:
            # a signal on the approach to a junction: only the traffic heading for the junction stops here
            tag = node_tags.get(nd.osm_id, {}).get("traffic_signals:direction", "")
            at_crossing = any(math.hypot(nd.x - cx, nd.n - cn) < 3.0 for cx, cn in cross_pts)
            d0 = junction_within(nd, drive[0])
            d1 = junction_within(nd, drive[1])
            if tag in ("forward", "backward"):
                # forward: for traffic moving in the way's direction, which arrives on the edge ending here
                approaches = {e.id for e in drive if (e.b == nd.id) == (tag == "forward")}
            elif at_crossing and d0 is None and d1 is None:
                pass                                         # mid-block crossing: both directions stop
            elif d0 is not None and (d1 is None or d0 < d1):
                approaches = {drive[1].id}                   # junction lies beyond edge 0: arrive along edge 1
            elif d1 is not None:
                approaches = {drive[0].id}
        for e in drive:
            if e.id not in approaches:
                continue
            at_b = e.b == nd.id
            if (at_b and e.oneway == -1) or ((not at_b) and e.oneway == 1):
                continue                                     # traffic leaves the node along this edge
            back = max(trim.get((e.id, nd.id), 0.0), 2.6) + 0.4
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
            stats["stop_lines"] += 1

    # 4. striped crossings
    for c in net.crossings:
        if c["kind"] not in ("zebra", "signal"):
            continue
        e = edges[c["edge"]]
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
        stats["crossings"] += 1

    # 5. arrows on one-way streets
    for e in edges:
        if e.kind != "drive" or e.oneway == 0 or e.pair >= 0 or e.cls == "service" or e.width < 3.4:
            continue
        s0, s1 = usable(e)
        if s1 - s0 < 22.0:
            continue
        spots = []
        entry = s0 + 9.0 if e.oneway == 1 else s1 - 9.0
        spots.append(entry)
        step = 48.0
        k = 1
        while True:
            s = entry + k * step * (1 if e.oneway == 1 else -1)
            if s < s0 + 6.0 or s > s1 - 6.0:
                break
            spots.append(s)
            k += 1
        crossings_s = [e.line.project(Point(c["x"], c["n"])) for c in cross_by_edge.get(e.id, [])]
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
            paint.add(np.array([[shaft[0], shaft[1], shaft[2]], [shaft[0], shaft[2], shaft[3]], head]), WHITE)
            stats["arrows"] += 1

    # 6. double yellow lines along the kerbs of the narrow streets
    narrow = [e for e in edges if e.kind == "drive" and e.cls in YELLOW_CLASSES and e.width <= NARROW_MAX
              and e.pair < 0]
    if narrow and not net.carriageway.is_empty:
        zone = unary_union([e.line.buffer(e.width / 2.0 + 0.9, quad_segs=3) for e in narrow])
        narrow_ids = {e.id for e in narrow}
        wide = [e.line.buffer(e.width / 2.0 + 0.5, quad_segs=3, cap_style="flat") for e in edges
                if e.kind == "drive" and e.id not in narrow_ids and e.line.length > 1.0]
        if wide:
            zone = zone.difference(unary_union(wide))
        blocked = []
        if parking_rects:
            blocked += [r.buffer(0.5, quad_segs=1) for r in parking_rects]
        for c in net.crossings:
            if c["kind"] in ("zebra", "signal"):
                blocked.append(Point(c["x"], c["n"]).buffer(2.2, quad_segs=2))
        if blocked:
            zone = zone.difference(unary_union(blocked))
        for inset in (0.22, 0.40):
            ring = net.carriageway.buffer(-inset, quad_segs=3, join_style="mitre", mitre_limit=2.0).boundary
            lines = ring.intersection(zone)
            for g in (lines.geoms if hasattr(lines, "geoms") else [lines]):
                if g.geom_type == "LineString" and g.length >= 2.0:
                    paint.strip(g.simplify(0.02), 0.09, YELLOW)
                    stats["yellow_lines_m"] += g.length / 2.0
                elif g.geom_type == "MultiLineString":
                    for h in g.geoms:
                        if h.length >= 2.0:
                            paint.strip(h.simplify(0.02), 0.09, YELLOW)
                            stats["yellow_lines_m"] += h.length / 2.0
    for k in list(stats):
        if isinstance(stats[k], float):
            stats[k] = round(stats[k], 1)
    chunks = paint.chunks()
    stats["triangles"] = int(sum(len(c["index"]) for c in chunks.values()) // 3)     # as laid, after cutting to the ground
    stats["paint_above_ground_m"] = [round(paint.above[0], 4), round(paint.above[1], 4)]
    return chunks, stats
