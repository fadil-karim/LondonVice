"""Road graph, carriageway widths and the road-level surface polygons."""
from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np
import shapely
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import unary_union
from shapely.strtree import STRtree

import re

import osm as osm_mod
from common import RECT_X, RECT_NN


# The game shows street names and nothing else. Most named ways are streets, but an access
# road is sometimes named after the building it serves (a block of flats, a hotel, a
# theatre's stage door). Those names are left out, like the shop and venue names.
_STREET_ENDING = re.compile(
    r"(street|road|lane|place|court|square|mews|passage|row|yard|avenue|circus|gardens|walk|"
    r"alley|buildings|arcade|market|hill|way|close|terrace|gate|crescent|bridge|path|parade|"
    r"end|fields|churchyard|haymarket|piccadilly|pall mall|strand)$", re.IGNORECASE)


def street_name(tags: dict) -> str:
    """The name to carry into the game for a way with these OSM tags, or ""."""
    name = tags.get("name", "") if "highway" in tags else ""
    if name and tags.get("highway") == "service" and not _STREET_ENDING.search(name.strip()):
        return ""
    return name

PAVEMENT_MIN = 1.2          # pavement kept between kerb and building line where the gap allows
DRIVE_MIN_HALF = 1.5        # narrowest carriageway half-width we will build
PED_MIN_HALF = 1.25
PED_SIDE_MARGIN = 2.0       # raised margin left each side of a pedestrianised street
PED_MAX_WIDTH = 10.0
KERB_RADIUS = 3.0           # fillet radius at junction corners
BUILDING_GAP = 0.3          # buildings are cut back to carriageway + this

# Carriageway width is driven by the real gap between the building lines
# (London pavements take roughly a fifth of the gap each), kept inside a
# sensible range for the road class. (min, max) in metres.
STREET_SHARE = 0.58
CLASS_RANGE_TWO_WAY = {
    "motorway": (11.0, 16.0), "trunk": (10.0, 15.0), "primary": (9.0, 14.0), "secondary": (8.0, 11.0),
    "tertiary": (6.5, 9.0), "unclassified": (5.0, 7.5), "residential": (5.0, 7.5),
    "living_street": (4.5, 6.0), "service": (3.5, 5.5),
}
CLASS_RANGE_ONE_WAY = {
    "motorway": (7.0, 12.0), "trunk": (7.0, 12.0), "primary": (6.5, 12.0), "secondary": (6.0, 10.0),
    "tertiary": (5.0, 8.0), "unclassified": (4.5, 6.5), "residential": (4.5, 6.5),
    "living_street": (4.0, 5.5), "service": (3.2, 5.0),
}
LINK_RANGE_TWO_WAY = (5.0, 8.0)
LINK_RANGE_ONE_WAY = (4.5, 7.0)
BOUNDARY_ROADS = ("Oxford Street", "Regent Street", "Shaftesbury Avenue", "Charing Cross Road")


@dataclass
class Node:
    id: int
    x: float
    n: float
    signal: bool = False
    osm_id: int = 0
    edges: list = field(default_factory=list)   # edge ids


@dataclass
class Edge:
    id: int
    a: int
    b: int
    name: str
    cls: str
    kind: str            # "drive" | "ped" | "foot"
    oneway: int          # 0 two-way, 1 a->b only, -1 b->a only
    lanes: int
    maxspeed_mph: int
    bus_only: bool
    drivable: bool       # legal for ordinary motor traffic
    line: LineString     # plan frame
    width: float = 0.0   # carriageway width as built (0 for footways)
    wanted_width: float = 0.0
    tag_width: float | None = None
    passage: bool = False
    way_id: int = 0
    was_cls: str = ""        # was:highway=* on a pedestrianised former road
    dual: bool = False       # dual_carriageway=yes
    pair: int = -1           # the opposite half of a dual carriageway, if any
    pair_gap: float = 0.0    # typical distance between the two centrelines
    bpass: bool = False      # tunnel=building_passage
    clearance: float = 0.0   # 5th percentile distance from centreline to a building, metres
    corridor: float = 0.0    # narrowest building-to-building gap after buildings were cut back


@dataclass
class RoadNet:
    nodes: list
    edges: list
    restrictions: list          # dicts
    crossings: list             # dicts {x, n, kind, edge}
    carriageway: Polygon        # road-level asphalt (drivable roads), plan frame
    ped_level: Polygon          # road-level paving (pedestrianised streets), not overlapping carriageway
    low: Polygon                # union of the two
    clamps: list                # notes for the report
    way_edges: dict             # osm way id -> [edge ids]
    osm_to_node: dict           # osm node id -> node id


def _oneway(tags) -> int:
    v = tags.get("oneway", "")
    if v in ("yes", "1", "true"):
        return 1
    if v in ("-1", "reverse"):
        return -1
    if tags.get("junction") in ("roundabout", "circular"):
        return 1
    return 0


def _maxspeed(tags) -> int:
    v = (tags.get("maxspeed") or "").strip().lower()
    if not v:
        return 20
    try:
        if "mph" in v:
            return int(round(float(v.replace("mph", "").strip())))
        return int(round(float(v) * 0.621371))
    except ValueError:
        return 20


def _lanes(tags) -> int:
    try:
        return max(1, int(float(str(tags.get("lanes", "0")).split(";")[0])))
    except ValueError:
        return 0


def _keep_way(w) -> str:
    """'' to drop the way, otherwise its kind."""
    t = w.tags
    hw = t.get("highway")
    if t.get("area") == "yes" or hw is None:
        return ""
    if t.get("tunnel") == "yes" or t.get("indoor") == "yes" or t.get("highway") == "corridor":
        return ""
    try:
        if float(t.get("layer", "0")) < 0:
            return ""
    except ValueError:
        pass
    lvl = str(t.get("level", "0")).split(";")[0]
    try:
        if float(lvl) != 0.0:
            return ""
    except ValueError:
        pass
    if hw in osm_mod.DRIVABLE:
        return "drive"
    if hw == "pedestrian":
        return "ped"
    if hw in ("footway", "path", "cycleway", "steps"):
        if t.get("footway") in ("sidewalk", "crossing", "traffic_island", "link") or t.get("cycleway") == "crossing":
            return ""
        if t.get("path") in ("sidewalk", "crossing"):
            return ""
        return "foot"
    return ""


def build_graph(data: osm_mod.OsmData):
    rect = box(RECT_X[0], RECT_NN[0], RECT_X[1], RECT_NN[1])
    kept = []
    for w in data.highways:
        kind = _keep_way(w)
        if kind and len(w.refs) >= 2 and all(r in data.nodes for r in w.refs):
            kept.append((w, kind))
    kept.sort(key=lambda wk: wk[0].id)

    use = {}
    for w, _kind in kept:
        for i, r in enumerate(w.refs):
            use[r] = use.get(r, 0) + (2 if i in (0, len(w.refs) - 1) else 1)
    drive_nodes = set()
    for w, kind in kept:
        if kind == "drive":
            drive_nodes.update(w.refs)
    signal_nodes = {nid for nid, t in data.node_tags.items()
                    if t.get("highway") == "traffic_signals" and nid in drive_nodes}

    nodes: list[Node] = []
    edges: list[Edge] = []
    osm_to_node: dict[int, int] = {}
    way_edges: dict[int, list[int]] = {}

    def node_for(osm_id: int | None, x: float, n: float) -> int:
        if osm_id is not None and osm_id in osm_to_node:
            return osm_to_node[osm_id]
        nd = Node(len(nodes), x, n, signal=(osm_id in signal_nodes) if osm_id is not None else False,
                  osm_id=osm_id or 0)
        nodes.append(nd)
        if osm_id is not None:
            osm_to_node[osm_id] = nd.id
        return nd.id

    for w, kind in kept:
        t = w.tags
        refs = w.refs
        cut = [0]
        for i in range(1, len(refs) - 1):
            if use.get(refs[i], 0) >= 2 or refs[i] in signal_nodes:
                cut.append(i)
        cut.append(len(refs) - 1)
        access_no = t.get("access") in ("no", "private") or t.get("motor_vehicle") in ("no", "private") \
            or t.get("vehicle") in ("no", "private") or t.get("motorcar") in ("no", "private")
        bus = t.get("bus") in ("yes", "designated") or t.get("psv") in ("yes", "designated") \
            or t.get("highway") == "busway"
        for i0, i1 in zip(cut[:-1], cut[1:]):
            pts = [data.nodes[r] for r in refs[i0:i1 + 1]]
            # drop repeated points
            clean = [pts[0]]
            for p in pts[1:]:
                if (p[0] - clean[-1][0]) ** 2 + (p[1] - clean[-1][1]) ** 2 > 1e-6:
                    clean.append(p)
            if len(clean) < 2:
                continue
            line = LineString(clean)
            a_osm, b_osm = refs[i0], refs[i1]
            parts = [line]
            if not rect.contains(line):
                inter = line.intersection(rect)
                if inter.is_empty:
                    continue
                parts = [g for g in (inter.geoms if hasattr(inter, "geoms") else [inter])
                         if g.geom_type == "LineString" and g.length > 0.5]
            for part in parts:
                if line.project(Point(part.coords[0])) > line.project(Point(part.coords[-1])):
                    part = LineString(list(part.coords)[::-1])       # clipping must not turn a one-way round
                pa, pb = part.coords[0], part.coords[-1]
                a_id = node_for(a_osm if pa == clean[0] else None, pa[0], pa[1])
                b_id = node_for(b_osm if pb == clean[-1] else None, pb[0], pb[1])
                e = Edge(
                    id=len(edges), a=a_id, b=b_id,
                    name=street_name(t),
                    cls=t.get("highway"), kind=kind, oneway=_oneway(t) if kind != "foot" else 0,
                    lanes=_lanes(t), maxspeed_mph=_maxspeed(t),
                    bus_only=bool(kind == "drive" and access_no and bus),
                    drivable=bool(kind == "drive" and not access_no),
                    line=part, tag_width=osm_mod._num(t.get("width")),
                    passage=t.get("tunnel") == "building_passage" or t.get("covered") in ("yes", "arcade", "colonnade"),
                    way_id=w.id, was_cls=t.get("was:highway", ""), dual=t.get("dual_carriageway") == "yes",
                    bpass=t.get("tunnel") == "building_passage")
                edges.append(e)
                nodes[a_id].edges.append(e.id)
                nodes[b_id].edges.append(e.id)
                way_edges.setdefault(w.id, []).append(e.id)
    return nodes, edges, way_edges, osm_to_node


def _samples(line: LineString, step: float = 2.0):
    n = max(2, int(math.ceil(line.length / step)) + 1)
    d = np.linspace(0.0, line.length, n)
    return shapely.line_interpolate_point(line, d), d


def _is_carriage(e) -> bool:
    """Built like a carriageway: a road, or a pedestrianised former road."""
    return e.kind == "drive" or (e.kind == "ped" and e.was_cls in osm_mod.DRIVABLE)


def find_pairs(edges):
    """Dual carriageways are mapped as two one-way lines a few metres apart. Find each half's partner."""
    cand = [e for e in edges if _is_carriage(e) and (e.oneway != 0 or e.dual)]
    if not cand:
        return
    tree = STRtree([e.line for e in cand])
    for e in cand:
        pts, d = _samples(e.line, 3.0)
        if len(pts) < 2:
            continue
        ahead = shapely.line_interpolate_point(e.line, np.minimum(d + 0.5, e.line.length))
        back = shapely.line_interpolate_point(e.line, np.maximum(d - 0.5, 0.0))
        tx = shapely.get_x(ahead) - shapely.get_x(back)
        tn = shapely.get_y(ahead) - shapely.get_y(back)
        best, best_share, best_gap = -1, 0.0, 0.0
        for j in tree.query(e.line.buffer(14.0)):
            c = cand[int(j)]
            if c.id == e.id or (e.name and c.name and e.name != c.name):
                continue
            dist = shapely.distance(pts, c.line)
            proj = shapely.line_locate_point(c.line, pts)
            ca = shapely.line_interpolate_point(c.line, np.minimum(proj + 0.5, c.line.length))
            cb = shapely.line_interpolate_point(c.line, np.maximum(proj - 0.5, 0.0))
            cx = shapely.get_x(ca) - shapely.get_x(cb)
            cn = shapely.get_y(ca) - shapely.get_y(cb)
            dot = (tx * cx + tn * cn) / np.maximum(np.hypot(tx, tn) * np.hypot(cx, cn), 1e-9)
            if e.oneway != 0 and c.oneway != 0:
                # both directed: must run against each other (way direction x oneway sign) ...
                ok_dir = (dot * e.oneway * c.oneway) < -0.6
                # ... and, as traffic keeps left, the other half lies to the right of the direction of travel
                near = shapely.line_interpolate_point(c.line, proj)
                side = (tx * (shapely.get_y(near) - shapely.get_y(pts))
                        - tn * (shapely.get_x(near) - shapely.get_x(pts))) * e.oneway
                ok_dir = ok_dir & (side < 0)
            else:
                ok_dir = np.abs(dot) > 0.6
            ok = ok_dir & (dist >= 2.0) & (dist <= 14.0)
            share = float(ok.mean())
            if share > best_share:
                best, best_share = c.id, share
                best_gap = float(np.median(dist[ok])) if ok.any() else 0.0
        if best >= 0 and best_share >= 0.5:
            e.pair, e.pair_gap = best, best_gap


def assign_widths(edges, buildings_polys, ped_area_union):
    """Decide the carriageway width of every drive/ped edge from the real building gap, class and tags."""
    clamps = []
    big = [p for p in buildings_polys if p.area >= 12.0]
    tree = STRtree(big)
    find_pairs(edges)
    for e in edges:
        if e.kind == "foot":
            continue
        pts, _d = _samples(e.line)
        _idx, dist = tree.query_nearest(pts, return_distance=True, all_matches=False)
        dist = np.asarray(dist, dtype=float)
        outside = dist[dist > 0.05]
        if e.passage and len(outside) >= 3:
            # ignore the mouth of the passage, where the wall is right beside the centreline
            outside = outside[outside > 1.6] if (outside > 1.6).sum() >= 2 else outside
        clear = float(np.percentile(outside, 5)) if len(outside) else 0.0
        e.clearance = clear
        if _is_carriage(e):
            cls = e.cls if e.kind == "drive" else e.was_cls
            if e.tag_width and 2.4 <= e.tag_width <= 30.0:
                want = e.tag_width
            elif e.pair >= 0:
                want = e.lanes * 3.25 + 0.5 if e.lanes else 4.0
                want = max(want, e.pair_gap + 0.4)      # the two halves must meet in the middle
            else:
                one = e.oneway != 0
                if cls.endswith("_link"):
                    lo, hi = LINK_RANGE_ONE_WAY if one else LINK_RANGE_TWO_WAY
                else:
                    lo, hi = (CLASS_RANGE_ONE_WAY if one else CLASS_RANGE_TWO_WAY).get(cls, (4.5, 6.5))
                want = STREET_SHARE * 2.0 * clear if len(outside) else lo
                if e.lanes:
                    want = min(max(want, e.lanes * 3.0), e.lanes * 3.75 + 2.5)
                want = min(max(want, lo), hi)
            e.wanted_width = want
            half = want / 2.0
            if len(outside):
                half = min(half, clear - PAVEMENT_MIN)
            else:
                half = min(half, 1.7)            # wholly inside a building: a passage
            if half < DRIVE_MIN_HALF:
                if len(outside):
                    clamps.append({"edge": e.id, "name": e.name, "class": e.cls,
                                   "note": "only %.1f m from centreline to the nearest wall: road built at the "
                                           "%.1f m minimum and the buildings trimmed back" % (clear, DRIVE_MIN_HALF * 2)})
                half = DRIVE_MIN_HALF
            e.width = round(half * 2.0, 2)
        else:  # pedestrianised lane: road-level paving, most of the gap between the buildings
            if e.tag_width and 2.4 <= e.tag_width <= 30.0:
                half = e.tag_width / 2.0
            elif len(outside):
                half = min(PED_MAX_WIDTH / 2.0, clear - PED_SIDE_MARGIN)
            else:
                half = 1.5
            half = max(half, PED_MIN_HALF)
            if len(outside):
                half = min(half, max(PED_MIN_HALF, clear - 0.6))
            e.wanted_width = half * 2.0
            e.width = round(half * 2.0, 2)
    return clamps


def _polys(g):
    if g.is_empty:
        return []
    if g.geom_type == "Polygon":
        return [g]
    return [p for p in getattr(g, "geoms", []) if p.geom_type == "Polygon" and not p.is_empty]


def _fill_small_holes(g, min_area):
    out = []
    for p in _polys(g):
        out.append(Polygon(p.exterior, [h for h in p.interiors if Polygon(h).area >= min_area]))
    return unary_union(out) if out else Polygon()


def clean_poly(g, min_area=0.05):
    ps = [p for p in _polys(g) if p.area >= min_area]
    return unary_union(ps) if ps else Polygon()


def _edge_area(e, nodes):
    """Buffered centreline: round where it meets other roads, square at a dead end."""
    half = e.width / 2.0
    carriage_deg = lambda nid: sum(1 for _ in nodes[nid].edges)
    dead_a = carriage_deg(e.a) == 1 and nodes[e.a].osm_id != 0
    dead_b = carriage_deg(e.b) == 1 and nodes[e.b].osm_id != 0
    if not dead_a and not dead_b:
        return e.line.buffer(half, quad_segs=6)
    parts = [e.line.buffer(half, quad_segs=6, cap_style="flat")]
    if not dead_a:
        parts.append(Point(e.line.coords[0]).buffer(half, quad_segs=6))
    if not dead_b:
        parts.append(Point(e.line.coords[-1]).buffer(half, quad_segs=6))
    return unary_union(parts)


def build_surfaces(nodes, edges, buildings_union, ped_area_union):
    """Road-level polygons: asphalt carriageway and pedestrianised paving."""
    rect = box(RECT_X[0], RECT_NN[0], RECT_X[1], RECT_NN[1])
    drive_parts = [_edge_area(e, nodes) for e in edges if e.kind == "drive"]
    ped_parts = []
    for e in edges:
        if e.kind != "ped":
            continue
        area = _edge_area(e, nodes)
        if ped_area_union is not None and not ped_area_union.is_empty and not _is_carriage(e):
            line = e.line.difference(ped_area_union.buffer(-1.0))
            if line.is_empty or line.length < 1.0:
                continue
            area = line.buffer(e.width / 2.0, quad_segs=6)
        ped_parts.append(area)
    road = unary_union(drive_parts) if drive_parts else Polygon()
    ped = unary_union(ped_parts) if ped_parts else Polygon()

    keep_out = buildings_union.buffer(1.0, quad_segs=2) if buildings_union is not None else Polygon()

    def close(g):
        if g.is_empty:
            return g
        closed = g.buffer(KERB_RADIUS, quad_segs=8).buffer(-KERB_RADIUS, quad_segs=8)
        extra = closed.difference(g).difference(keep_out)
        # keep only real fillets, not hairline differences from the round trip
        extra = clean_poly(extra.buffer(-0.02).buffer(0.02), 0.02)
        return unary_union([g, extra])

    road_c = close(road)
    low_c = close(unary_union([road_c, ped]))
    road_c = clean_poly(road_c.intersection(rect).simplify(0.03, preserve_topology=True))
    low_c = clean_poly(low_c.intersection(rect).simplify(0.03, preserve_topology=True))
    low = _fill_small_holes(unary_union([low_c, road_c]), 30.0)
    road_c = _fill_small_holes(road_c, 30.0).intersection(low)
    road_c = clean_poly(road_c, 2.0)
    ped_level = clean_poly(low.difference(road_c), 1.0)
    low = unary_union([road_c, ped_level])
    return road_c, ped_level, low


FOOT_PASSAGE_HALF = 1.1


def foot_passage_cut(net, footprints):
    """Named alleys and mapped building passages on foot: a 2.2 m slot the buildings are cut back to,
    so a motorbike can use them later. Returns a (multi)polygon or None."""
    lines = [e.line for e in net.edges if e.kind == "foot" and e.cls != "steps" and (e.name or e.bpass)]
    if not lines:
        return None
    return unary_union([ln.buffer(FOOT_PASSAGE_HALF, quad_segs=3, cap_style="flat") for ln in lines])


def turn_restrictions(data: osm_mod.OsmData, nodes, edges, way_edges, osm_to_node):
    """Turn restrictions with a via node, tied to graph edges. Returns (records, {reason: count})."""
    out = []
    skipped = {}

    def skip(reason):
        skipped[reason] = skipped.get(reason, 0) + 1

    for _rid, members, t in data.relations:
        if not t.get("type", "").startswith("restriction"):
            continue
        kind = t.get("restriction") or t.get("restriction:motorcar") or ""
        frm = [ref for typ, ref, role in members if typ == "way" and role == "from"]
        to = [ref for typ, ref, role in members if typ == "way" and role == "to"]
        via = [(typ, ref) for typ, ref, role in members if role == "via"]
        if not kind or not frm or not to:
            skip("incomplete relation")
            continue
        if len(via) != 1:
            skip("no single via member")
            continue
        if via[0][0] != "node":
            skip("via is a way (needs three edges, not representable here)")
            continue
        if via[0][1] not in osm_to_node:
            skip("via node is not a junction of roads in the map")
            continue
        vn = osm_to_node[via[0][1]]
        fes = [eid for fw in frm for eid in way_edges.get(fw, []) if vn in (edges[eid].a, edges[eid].b)]
        tes = [eid for tw in to for eid in way_edges.get(tw, []) if vn in (edges[eid].a, edges[eid].b)]
        if not fes or not tes:
            skip("a member way is not in the map")
            continue
        made = False
        for fe in fes:
            ef = edges[fe]
            # the from-edge must be able to arrive at the via node
            if (ef.b == vn and ef.oneway == -1) or (ef.a == vn and ef.oneway == 1):
                continue
            for te in tes:
                et = edges[te]
                if te == fe and kind != "no_u_turn":
                    continue
                if (et.a == vn and et.oneway == -1) or (et.b == vn and et.oneway == 1):
                    continue
                out.append({"from_edge": fe, "via_node": vn, "to_edge": te, "type": kind})
                made = True
        if not made:
            skip("already impossible because of the one-way directions")
    return out, skipped


CROSSING_KIND = {"traffic_signals": "signal", "marked": "zebra", "zebra": "zebra",
                 "uncontrolled": "zebra", "unmarked": "unmarked", "informal": "unmarked", "no": ""}


def crossings(data: osm_mod.OsmData, edges):
    """Crossing nodes that sit on a drive edge, with the edge they belong to."""
    rect = box(RECT_X[0], RECT_NN[0], RECT_X[1], RECT_NN[1])
    drive = [e for e in edges if e.kind == "drive"]
    tree = STRtree([e.line for e in drive])
    out = []
    for nid, t in data.node_tags.items():
        if t.get("highway") != "crossing":
            continue
        x, n = data.nodes[nid]
        p = Point(x, n)
        if not rect.contains(p):
            continue
        idx, dist = tree.query_nearest(p, return_distance=True, all_matches=False)
        if len(idx) == 0 or dist[0] > 0.5:
            continue
        kind = CROSSING_KIND.get(t.get("crossing", ""), "unmarked")
        if t.get("crossing:markings") in ("zebra", "lines", "yes", "ladder") and kind == "unmarked":
            kind = "zebra"
        if not kind:
            continue
        out.append({"x": x, "n": n, "kind": kind, "edge": drive[int(idx[0])].id})
    return out


def build(data: osm_mod.OsmData, footprints) -> RoadNet:
    nodes, edges, way_edges, osm_to_node = build_graph(data)
    b_union = unary_union([p for p in footprints if p.area >= 12.0])
    ped_union = unary_union(data.ped_areas) if data.ped_areas else None
    clamps = assign_widths(edges, footprints, ped_union)
    road, ped_level, low = build_surfaces(nodes, edges, b_union, ped_union)
    restr, skipped = turn_restrictions(data, nodes, edges, way_edges, osm_to_node)
    if skipped:
        clamps.append({"note": "%d turn restriction relations are not in roads.json" % sum(skipped.values()),
                       "reasons": skipped})
    cross = crossings(data, edges)
    return RoadNet(nodes, edges, restr, cross, road, ped_level, low, clamps, way_edges, osm_to_node)
