"""Named places, cordon exits, kerbside parking slots, helipad roofs and two test routes."""
from __future__ import annotations

import heapq
import math

import numpy as np
import shapely
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import unary_union
from shapely.strtree import STRtree

from common import OSM_BBOX, RECT_X, RECT_NN, heading_deg, hash01, ll_to_plan, r2
from roads import BOUNDARY_ROADS, _is_carriage

EXIT_INSET = 15.0
PARK_CLASSES = ("unclassified", "residential", "tertiary", "living_street")
SLOT = {"car": (5.0, 1.9), "van": (5.8, 2.1), "scooter": (0.9, 2.0)}    # along the kerb, across
KERB_GAP = 0.15
CLEAR_MIN = 3.2
JUNCTION_SETBACK = 12.0


def playable_boundary(shift=(0.0, 0.0)) -> Polygon:
    """The OSM request box in the plan frame (a slightly rotated rectangle), kept inside the LiDAR rectangle."""
    w, s, e, n = OSM_BBOX
    corners = [ll_to_plan(s, w), ll_to_plan(s, e), ll_to_plan(n, e), ll_to_plan(n, w)]
    poly = Polygon([(x + shift[0], y + shift[1]) for x, y in corners])
    return poly.intersection(box(RECT_X[0], RECT_NN[0], RECT_X[1], RECT_NN[1]))


def _tangent(line: LineString, s: float):
    a = line.interpolate(max(0.0, s - 0.5))
    b = line.interpolate(min(line.length, s + 0.5))
    dx, dn = b.x - a.x, b.y - a.y
    ln = math.hypot(dx, dn) or 1.0
    return dx / ln, dn / ln


class Placer:
    def __init__(self, net, terrain):
        self.net = net
        self.terrain = terrain
        self.carriage = [e for e in net.edges if _is_carriage(e)]
        self.names_at = {}
        for e in self.carriage:
            if e.name:
                self.names_at.setdefault(e.a, set()).add(e.name)
                self.names_at.setdefault(e.b, set()).add(e.name)

    def junction(self, names_a, names_b):
        pts = [(self.net.nodes[i].x, self.net.nodes[i].n) for i, s in self.names_at.items()
               if (s & set(names_a)) and (s & set(names_b))]
        if not pts:
            return None
        return float(np.mean([p[0] for p in pts])), float(np.mean([p[1] for p in pts]))

    def spot(self, target, names=None, face=None, lane_offset=True):
        """Nearest point of a named carriageway to `target`, facing along the road.

        face: optional (dx, dn) the heading should agree with."""
        tp = Point(target)
        best = None
        for e in self.carriage:
            if names and e.name not in names:
                continue
            if e.kind != "drive" and not names:
                continue
            d = e.line.distance(tp)
            s = e.line.project(tp)
            tx, tn = _tangent(e.line, s)
            if e.oneway == -1:
                tx, tn = -tx, -tn
            penalty = 0.0
            if face is not None:
                dot = tx * face[0] + tn * face[1]
                if e.oneway != 0:
                    if dot < 0.2:
                        penalty = 25.0          # this half runs the other way
                elif dot < 0:
                    tx, tn = -tx, -tn
            if best is None or d + penalty < best[0]:
                best = (d + penalty, e, s, tx, tn)
        if best is None:
            return None
        _d, e, s, tx, tn = best
        p = e.line.interpolate(s)
        x, n = p.x, p.y
        if lane_offset and e.oneway == 0 and e.pair < 0 and e.kind == "drive" and e.width >= 5.0:
            x += -tn * e.width / 4.0        # left of the heading: UK traffic keeps left
            n += tx * e.width / 4.0
        return {"x": r2(x), "y": r2(self.terrain.y1(x, n)), "z": r2(-n), "heading_deg": round(heading_deg(tx, tn), 1),
                "street": e.name, "edge": e.id}


def make_places(net, terrain, units):
    pl = Placer(net, terrain)
    out = {}
    notes = []

    def offset(c, direction, dist):
        ln = math.hypot(*direction) or 1.0
        return c[0] + direction[0] / ln * dist, c[1] + direction[1] / ln * dist

    oc = pl.junction(["Oxford Street"], ["Regent Street"])
    cc = pl.junction(["Shaftesbury Avenue"], ["Charing Cross Road"])
    if oc:
        p = pl.spot(offset(oc, (1.0, 0.25), 30.0), ["Oxford Street"], face=(1.0, 0.2))
        if p:
            p["junction_x"], p["junction_z"] = r2(oc[0]), r2(-oc[1])
            out["oxford_circus"] = p
    if cc:
        p = pl.spot(offset(cc, (-0.35, 1.0), 30.0), ["Charing Cross Road"], face=(0.35, -1.0))
        if p:
            p["junction_x"], p["junction_z"] = r2(cc[0]), r2(-cc[1])
            out["cambridge_circus"] = p
    pc_edges = [e for e in net.edges if e.name == "Piccadilly Circus" and e.kind == "drive"]
    if pc_edges:
        e = max(pc_edges, key=lambda q: q.line.length)
        m = e.line.interpolate(0.5, normalized=True)
        p = pl.spot((m.x, m.y), ["Piccadilly Circus"])
        if p:
            cx = float(np.mean([q.line.centroid.x for q in pc_edges]))
            cn = float(np.mean([q.line.centroid.y for q in pc_edges]))
            p["junction_x"], p["junction_z"] = r2(cx), r2(-cn)
            out["piccadilly_circus"] = p
    sg = pl.junction(["Charing Cross Road"], ["Oxford Street", "New Oxford Street", "Tottenham Court Road"])
    if sg:
        p = pl.spot(offset(sg, (0.1, -1.0), 28.0), ["Charing Cross Road"], face=(-0.1, 1.0))
        if p:
            p["junction_x"], p["junction_z"] = r2(sg[0]), r2(-sg[1])
            out["st_giles_circus"] = p
    for key, name in (("soho_square", "Soho Square"), ("golden_square", "Golden Square"),
                      ("old_compton_street", "Old Compton Street")):
        es = [e for e in net.edges if e.name == name and e.kind == "drive"]
        if es:
            cx = float(np.mean([q.line.centroid.x for q in es]))
            cn = float(np.mean([q.line.centroid.y for q in es]))
            e = min(es, key=lambda q: q.line.centroid.distance(Point(cx, cn))) if key == "old_compton_street" \
                else max(es, key=lambda q: q.line.length)
            m = e.line.interpolate(0.5, normalized=True)
            p = pl.spot((m.x, m.y), [name])
            if p:
                out[key] = p
    # the Regent Street curve: where the street runs most east-west, south of the middle
    best = None
    for e in net.edges:
        if e.name != "Regent Street" or e.kind != "drive":
            continue
        for s in np.arange(2.0, e.line.length, 5.0):
            p = e.line.interpolate(float(s))
            if p.y > -150.0 or p.x > 0.0:
                continue
            tx, tn = _tangent(e.line, float(s))
            score = abs(tn) + abs(p.x + 120.0) / 400.0
            if best is None or score < best[0]:
                best = (score, p.x, p.y)
    if best:
        p = pl.spot((best[1], best[2]), ["Regent Street"])
        if p:
            out["regent_street_curve"] = p
    cps = [u for u in units if u.place_key == "centre_point"]
    if cps:
        tower = max(cps, key=lambda u: u.height)
        c = tower.poly.centroid
        p = pl.spot((c.x, c.y))
        if p:
            p["building_x"], p["building_z"] = r2(c.x), r2(-c.y)
            p["building_height"] = r2(tower.height)
            out["centre_point"] = p
    else:
        notes.append("Centre Point building not found by tag")
    for required in ("oxford_circus", "cambridge_circus", "piccadilly_circus", "st_giles_circus",
                     "soho_square", "golden_square", "centre_point"):
        if required not in out:
            notes.append("place %s could not be located" % required)
    return out, notes


def make_exits(net, terrain, boundary: Polygon):
    ring = boundary.buffer(-2.0).exterior
    inside = boundary.buffer(-2.0)
    carriage_deg = {nd.id: sum(1 for i in nd.edges if net.edges[i].kind in ("drive", "ped")) for nd in net.nodes}

    def walk_in(e, s, sign):
        """EXIT_INSET metres back into the map from distance s on edge e (sign: +1 if the way leaves towards b).
        Stops short of a junction so the exit stays on its own street. Returns (edge, distance, outward sign)."""
        left = EXIT_INSET
        for _ in range(8):
            avail = s if sign > 0 else e.line.length - s
            if avail >= left:
                return e, s - sign * left, sign
            nid = e.a if sign > 0 else e.b
            onward = [net.edges[i] for i in net.nodes[nid].edges
                      if i != e.id and net.edges[i].kind in ("drive", "ped")]
            if carriage_deg[nid] != 2 or len(onward) != 1:
                back = min(4.0, avail / 2.0)             # stay on the exit street, just clear of the junction
                return e, (back if sign > 0 else e.line.length - back), sign
            left -= avail
            nxt = onward[0]
            if nxt.b == nid:
                e, s, sign = nxt, nxt.line.length, 1.0
            else:
                e, s, sign = nxt, 0.0, -1.0
        return e, s, sign

    raw = []
    for e in net.edges:
        if not _is_carriage(e) and e.kind != "ped":
            continue
        if not e.line.intersects(ring):
            continue
        hits = e.line.intersection(ring)
        pts = [g for g in (hits.geoms if hasattr(hits, "geoms") else [hits]) if g.geom_type == "Point"]
        found = []
        for hp in pts:
            s = e.line.project(hp)
            ahead = e.line.interpolate(min(e.line.length, s + 1.5))
            behind = e.line.interpolate(max(0.0, s - 1.5))
            if inside.contains(behind) and not inside.contains(ahead):
                found.append((s, 1.0))       # the way leaves the map in its own direction
            elif inside.contains(ahead) and not inside.contains(behind):
                found.append((s, -1.0))
        found.sort()
        # a way that only clips a corner of the map (in and straight out again) is not an exit
        drop = set()
        for (s0, g0), (s1, g1) in zip(found[:-1], found[1:]):
            if g0 < 0 and g1 > 0 and s1 - s0 < 40.0:
                drop.update([s0, s1])
        for s, sign in found:
            if s in drop:
                continue
            e2, s_in, sign2 = walk_in(e, s, sign)
            p = e2.line.interpolate(s_in)
            tx, tn = _tangent(e2.line, s_in)
            tx, tn = tx * sign2, tn * sign2
            raw.append({"x": p.x, "n": p.y, "dx": tx, "dn": tn, "width": e2.width, "name": e2.name or e.name,
                        "kind": "road" if e.kind == "drive" else "pedestrian",
                        "street_width": min(40.0, max(e2.width + 2.4, 2.0 * e2.clearance)) if e2.clearance > 0
                        else e2.width + 2.4})
    # one barrier per street: merge the two halves of a dual carriageway
    merged = []
    used = [False] * len(raw)
    for i, a in enumerate(raw):
        if used[i]:
            continue
        group = [a]
        used[i] = True
        for j in range(i + 1, len(raw)):
            b = raw[j]
            if used[j]:
                continue
            same_name = (a["name"] == b["name"]) or not a["name"] or not b["name"]
            if same_name and math.hypot(a["x"] - b["x"], a["n"] - b["n"]) < 24.0 \
                    and (a["dx"] * b["dx"] + a["dn"] * b["dn"]) > 0.8:
                group.append(b)
                used[j] = True
        if len(group) == 1:
            merged.append(a)
            continue
        cx = float(np.mean([g["x"] for g in group]))
        cn = float(np.mean([g["n"] for g in group]))
        dx = float(np.mean([g["dx"] for g in group]))
        dn = float(np.mean([g["dn"] for g in group]))
        ln = math.hypot(dx, dn) or 1.0
        dx, dn = dx / ln, dn / ln
        lat = [((g["x"] - cx) * -dn + (g["n"] - cn) * dx) for g in group]
        lo = min(l - g["width"] / 2.0 for l, g in zip(lat, group))
        hi = max(l + g["width"] / 2.0 for l, g in zip(lat, group))
        mid = (lo + hi) / 2.0
        merged.append({"x": cx + -dn * mid, "n": cn + dx * mid, "dx": dx, "dn": dn, "width": hi - lo,
                       "name": next((g["name"] for g in group if g["name"]), ""),
                       "kind": "road" if any(g["kind"] == "road" for g in group) else "pedestrian",
                       "street_width": max(g["street_width"] for g in group) + (hi - lo) - max(g["width"] for g in group)})
    out = []
    for m in merged:
        out.append({"x": r2(m["x"]), "y": r2(terrain.y1(m["x"], m["n"])), "z": r2(-m["n"]),
                    "dir_x": round(m["dx"], 4), "dir_z": round(-m["dn"], 4), "width": r2(m["width"]),
                    "name": m["name"], "kind": m["kind"], "street_width": r2(m["street_width"])})
    out.sort(key=lambda q: (q["name"], q["x"], q["z"]))
    return out


def make_parking(net, terrain, boundary: Polygon):
    """Kerbside slots on the inner streets. Returns (slots, rectangles)."""
    road = net.carriageway
    shapely.prepare(road)
    inner = boundary.buffer(-6.0)
    shapely.prepare(inner)
    cross_by_edge = {}
    for c in net.crossings:
        cross_by_edge.setdefault(c["edge"], []).append(c)
    carriage_deg = {nd.id: sum(1 for i in nd.edges if net.edges[i].kind in ("drive", "ped")) for nd in net.nodes}
    slots, rects = [], []
    for e in net.edges:
        if e.kind != "drive" or e.cls not in PARK_CLASSES or e.name in BOUNDARY_ROADS or e.pair >= 0 or e.passage:
            continue
        if e.line.length < 16.0:
            continue
        half = e.width / 2.0
        both = e.width - 2.0 * (KERB_GAP + SLOT["car"][1]) >= CLEAR_MIN + 1.6 and e.oneway == 0
        one = e.width - (KERB_GAP + SLOT["car"][1]) >= CLEAR_MIN
        if not one:
            continue
        pick = 1 if hash01(e.name or e.id, "side") < 0.5 else -1
        sides = [1, -1] if both else [pick]

        def setback(nid):
            if net.nodes[nid].signal or carriage_deg[nid] >= 3 or carriage_deg[nid] == 1:
                return JUNCTION_SETBACK
            return 1.0
        s_lo, s_hi = setback(e.a), e.line.length - setback(e.b)
        banned = []
        for c in cross_by_edge.get(e.id, []):
            cs = e.line.project(Point(c["x"], c["n"]))
            r = JUNCTION_SETBACK
            banned.append((cs - r, cs + r))
        for side in sides:
            s = s_lo + 2.0 * hash01(e.id, side, "start")
            run_left = 0
            run_kind = "car"
            i = 0
            while s < s_hi:
                if run_left == 0:
                    r = hash01(e.id, side, i, "run")
                    if i > 0:
                        s += 5.0 + 9.0 * hash01(e.id, side, i, "gap")
                    run_kind = "scooter" if r < 0.10 else "car"
                    run_left = (4 + int(hash01(e.id, side, i, "n") * 4)) if run_kind == "scooter" \
                        else (2 + int(hash01(e.id, side, i, "n") * 6))
                kind = run_kind
                if kind == "car" and hash01(e.id, side, i, "van") < 0.14:
                    kind = "van"
                length, width = SLOT[kind]
                s_mid = s + length / 2.0
                i += 1
                run_left -= 1
                if s + length > s_hi:
                    break
                if any(lo < s_mid + length / 2.0 and s_mid - length / 2.0 < hi for lo, hi in banned):
                    s += length + 0.6
                    run_left = 0
                    continue
                p = e.line.interpolate(s_mid)
                tx, tn = _tangent(e.line, s_mid)
                t0 = _tangent(e.line, s)
                t1 = _tangent(e.line, s + length)
                if t0[0] * t1[0] + t0[1] * t1[1] < math.cos(math.radians(10.0)):
                    s += length + 0.6
                    continue
                lx, ln_ = -tn * side, tx * side                       # towards this kerb
                off = half - KERB_GAP - width / 2.0
                cx, cn = p.x + lx * off, p.y + ln_ * off
                hx, hn = (tx, tn)
                if e.oneway == -1 or (e.oneway == 0 and side == -1):
                    hx, hn = -tx, -tn                                 # traffic on this kerb runs b -> a
                if kind == "scooter":
                    fx, fn = -lx, -ln_                                # rear wheel to the kerb, nose to the road
                    rect = Polygon([(cx + tx * a * length / 2 + lx * b * width / 2,
                                     cn + tn * a * length / 2 + ln_ * b * width / 2)
                                    for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
                else:
                    fx, fn = hx, hn
                    rect = Polygon([(cx + tx * a * length / 2 + lx * b * width / 2,
                                     cn + tn * a * length / 2 + ln_ * b * width / 2)
                                    for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
                if road.contains(rect.buffer(-0.04)) and inner.contains(Point(cx, cn)):
                    slots.append({"x": r2(cx), "y": r2(terrain.y1(cx, cn)), "z": r2(-cn),
                                  "heading_deg": round(heading_deg(fx, fn), 1), "kind": kind,
                                  "street": e.name, "edge": e.id})
                    rects.append(rect)
                s += length + (0.15 if kind == "scooter" else 0.6)
    # drop slots that collide with one another (inside corners, parallel edges)
    if rects:
        tree = STRtree(rects)
        keep = [True] * len(rects)
        for i, r in enumerate(rects):
            if not keep[i]:
                continue
            for j in tree.query(r):
                j = int(j)
                if j > i and keep[j] and rects[j].intersection(r).area > 0.05:
                    keep[j] = False
        slots = [s for s, k in zip(slots, keep) if k]
        rects = [r for r, k in zip(rects, keep) if k]
    return slots, rects


def make_helipads(units, terrain, boundary: Polygon, lidar=None, want: int = 7):
    """Flat roofs big enough for a 10 m rotor with margin, spread out, at varied heights. Plus Centre Point."""
    inner = boundary.buffer(-45.0)
    cand = []
    for u in units:
        if u.min_height > 0.0 or u.poly.area < 220.0:
            continue
        circle = shapely.maximum_inscribed_circle(u.poly, tolerance=0.5)
        cc = list(circle.coords)
        radius = math.hypot(cc[1][0] - cc[0][0], cc[1][1] - cc[0][1])
        cx, cn = cc[0]
        flat = None
        if lidar is not None:
            r0, c0 = int(lidar.row_of(cn)), int(lidar.col_of(cx))
            win = lidar.dsm[max(0, r0 - 6):r0 + 7, max(0, c0 - 6):c0 + 7]
            if win.size and not np.isnan(win).all():
                flat = float(np.nanpercentile(win, 90) - np.nanpercentile(win, 10))
        cand.append({"u": u, "x": cx, "n": cn, "r": radius, "flat": flat})
    chosen = []
    cp = [c for c in cand if c["u"].place_key == "centre_point"]
    if not cp:
        cp_units = [u for u in units if u.place_key == "centre_point"]
        if cp_units:
            u = max(cp_units, key=lambda q: q.height)
            circle = shapely.maximum_inscribed_circle(u.poly, tolerance=0.5)
            cc = list(circle.coords)
            cp = [{"u": u, "x": cc[0][0], "n": cc[0][1], "r": math.hypot(cc[1][0] - cc[0][0], cc[1][1] - cc[0][1]),
                   "flat": None}]
    if cp:
        best = max(cp, key=lambda c: c["u"].height)
        best["key"] = "centre_point"
        chosen.append(best)
    pool = [c for c in cand if c["r"] >= 8.5 and 12.0 <= c["u"].height <= 90.0 and inner.contains(Point(c["x"], c["n"]))
            and c["u"].place_key != "centre_point" and (c["flat"] is None or c["flat"] < 0.9)]
    while pool and len(chosen) < want + (1 if cp else 0):
        def score(c):
            if not chosen:
                return -math.hypot(c["x"], c["n"])
            dmin = min(math.hypot(c["x"] - o["x"], c["n"] - o["n"]) for o in chosen)
            hmin = min(abs(c["u"].height - o["u"].height) for o in chosen)
            return min(dmin, 420.0) / 420.0 + 0.5 * min(hmin, 12.0) / 12.0 + 0.1 * min(c["r"], 14.0) / 14.0
        best = max(pool, key=score)
        chosen.append(best)
        pool = [c for c in pool if math.hypot(c["x"] - best["x"], c["n"] - best["n"]) > 150.0]
    out = []
    for c in chosen:
        u = c["u"]
        item = {"x": r2(c["x"]), "y": r2(u.base_y + u.height), "z": r2(-c["n"]),
                "radius": r2(max(5.5, min(c["r"] - 1.0, 9.0))), "height_above_ground": r2(u.height),
                "roof_clear_radius": r2(c["r"])}
        if c.get("key"):
            item["key"] = c["key"]
        if c["flat"] is not None:
            item["lidar_roughness_m"] = r2(c["flat"])
        out.append(item)
    return out


def _dijkstra(net, start_nodes, goal_nodes, cost_fn, directed: bool, restrictions=None):
    """Edge-based shortest path. Returns list of (edge id, forward bool)."""
    edges, nodes = net.edges, net.nodes
    banned, only = set(), {}
    if restrictions:
        for r in restrictions:
            if r["type"].startswith("no_"):
                banned.add((r["from_edge"], r["via_node"], r["to_edge"]))
            elif r["type"].startswith("only_"):
                only.setdefault((r["from_edge"], r["via_node"]), set()).add(r["to_edge"])
    heap = []
    best = {}
    prev = {}
    for sn in start_nodes:
        heapq.heappush(heap, (0.0, sn, -1))
        best[(sn, -1)] = 0.0
    goal = set(goal_nodes)
    end_state = None
    while heap:
        d, n, came = heapq.heappop(heap)
        if best.get((n, came), 1e18) < d - 1e-9:
            continue
        if n in goal:
            end_state = (n, came)
            break
        for eid in nodes[n].edges:
            e = edges[eid]
            c = cost_fn(e)
            if c is None:
                continue
            fwd = e.a == n
            if e.a == e.b:
                continue
            if directed and ((fwd and e.oneway == -1) or ((not fwd) and e.oneway == 1)):
                continue
            if came >= 0:
                if eid == came:
                    continue
                if (came, n, eid) in banned:
                    continue
                if (came, n) in only and eid not in only[(came, n)]:
                    continue
            m = e.b if fwd else e.a
            nd = d + c
            if nd < best.get((m, eid), 1e18):
                best[(m, eid)] = nd
                prev[(m, eid)] = (n, came, fwd)
                heapq.heappush(heap, (nd, m, eid))
    if end_state is None:
        return None
    path = []
    st = end_state
    while st[1] != -1:
        n, came, fwd = prev[st]
        path.append((st[1], fwd))
        st = (n, came)
    path.reverse()
    return path


def _path_points(net, terrain, path):
    pts = []
    for eid, fwd in path:
        c = list(net.edges[eid].line.coords)
        if not fwd:
            c.reverse()
        for p in c:
            if not pts or math.hypot(p[0] - pts[-1][0], p[1] - pts[-1][1]) > 0.01:
                pts.append((p[0], p[1]))
    return pts


def make_routes(net, terrain, places):
    """Two ways from Oxford Circus to Cambridge Circus, for the collision sweep and later for the auto-driver."""
    out = {}
    if "oxford_circus" not in places or "cambridge_circus" not in places:
        return out
    oc = (places["oxford_circus"]["junction_x"], -places["oxford_circus"]["junction_z"])
    cc = (places["cambridge_circus"]["junction_x"], -places["cambridge_circus"]["junction_z"])

    def near(c, radius, kinds):
        ids = []
        for nd in net.nodes:
            if math.hypot(nd.x - c[0], nd.n - c[1]) <= radius and any(net.edges[i].kind in kinds for i in nd.edges):
                ids.append(nd.id)
        return ids

    preferred = ("Oxford Street", "New Oxford Street", "Charing Cross Road")

    def cost_boundary(e):
        if not _is_carriage(e):
            return None
        return e.line.length * (1.0 if e.name in preferred else 12.0)

    def cost_inner(e):
        if e.kind != "drive" or not e.drivable or e.bus_only:
            return None
        return e.line.length * (6.0 if e.name in BOUNDARY_ROADS else 1.0)

    a = _dijkstra(net, near(oc, 18.0, ("drive", "ped")), near(cc, 14.0, ("drive",)), cost_boundary, directed=False)
    b = _dijkstra(net, near(oc, 18.0, ("drive",)), near(cc, 14.0, ("drive",)), cost_inner, directed=True,
                  restrictions=net.restrictions)
    for key, path, note in (("boundary", a, "Oxford Street then Charing Cross Road, ignoring one-way rules"),
                            ("inner_legal", b, "through the middle of Soho obeying one-way streets and turn bans")):
        if not path:
            continue
        pts = _path_points(net, terrain, path)
        ys = terrain.y(np.array([p[0] for p in pts]), np.array([p[1] for p in pts]))
        length = float(sum(math.hypot(q[0] - p[0], q[1] - p[1]) for p, q in zip(pts[:-1], pts[1:])))
        names = []
        for eid, _f in path:
            nm = net.edges[eid].name
            if nm and (not names or names[-1] != nm):
                names.append(nm)
        out[key] = {"note": note, "length_m": round(length, 1), "streets": names,
                    "edges": [eid for eid, _f in path],
                    "pts": [[r2(p[0]), r2(y), r2(-p[1])] for p, y in zip(pts, ys)]}
    return out
