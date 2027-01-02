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
ROUND_SEGS = 5              # straight pieces in a quarter turn of a rounded corner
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
    bridge: bool = False     # carried over water, a road or a railway
    layer: int = 0
    tunnel: bool = False     # a road tunnel, built here as a street open to the sky
    deck: int = 0            # 0: on the ground. Otherwise the number of the deck surface it lies on (decks.py)
    clearance: float = 0.0   # 5th percentile distance from centreline to a building, metres
    corridor: float = 0.0    # narrowest building-to-building gap after buildings were cut back


@dataclass
class RoadNet:
    nodes: list
    edges: list
    restrictions: list          # dicts
    crossings: list             # dicts {x, n, kind, edge}
    surfaces: object            # Surfaces: the road-level surfaces of any window of the map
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
    """'' to drop the way, otherwise its kind.

    Nothing is built below the ground. A road tunnel that has a name and is a street in its own
    right (Upper Thames Street) is kept and built as a street open to the sky, with the
    buildings over it cut back, because the streets at its two ends only join through it. An
    underpass is dropped: the junction it dives under is there to be driven over instead."""
    t = w.tags
    hw = t.get("highway")
    if t.get("area") == "yes" or hw is None:
        return ""
    if t.get("indoor") == "yes" or hw == "corridor":
        return ""
    name = t.get("name", "")
    if "underpass" in name.lower():
        return ""                                   # the ramps down to it go with it
    if t.get("tunnel") == "yes":
        if hw not in osm_mod.DRIVABLE or hw == "service" or not name:
            return ""
        return "drive"
    try:
        if float(t.get("layer", "0")) < 0:
            return ""
    except ValueError:
        pass
    # A level is said of floors: the deck of a car park, a way through a station. On a street
    # it only says that the street stands higher than the doors beside it, and the street stays.
    lvl = str(t.get("level", "0")).split(";")[0]
    try:
        if float(lvl) != 0.0 and (hw not in osm_mod.DRIVABLE or hw == "service"):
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


CUTTING_LANE = 3.5          # how wide a lane of a road in a cutting is taken to be
CUTTING_MARGIN = 3.0        # and how far past the road its cutting is taken to reach: a wall each side, and the
                            # map's line is not the middle of it to the metre


def cuttings(data) -> list:
    """The strips of the map taken up by roads that were dropped for being below the ground
    and are open to the sky: the ramps down to an underpass, the way down into a basement.
    The survey saw the floor of each, and it is not ground: nothing is built down there, and
    the streets beside it are to stay level."""
    out = []
    for w in data.highways:
        t = w.tags
        hw = t.get("highway")
        if hw not in osm_mod.DRIVABLE or _keep_way(w):
            continue
        if t.get("tunnel", "no") != "no" or t.get("covered", "no") != "no" or t.get("bridge", "no") != "no":
            continue                                  # under cover, or over something: the survey saw that
        try:
            below = float(t.get("layer", "0")) < 0 or float(str(t.get("level", "0")).split(";")[0]) < 0
        except ValueError:
            below = False
        if not below and "underpass" not in t.get("name", "").lower():
            continue
        pts = [data.nodes[i] for i in w.refs if i in data.nodes]
        if len(pts) < 2:
            continue
        lanes = _lanes(t) if "lanes" in t else (1 if hw == "service" or hw.endswith("_link") else 2)
        strip = LineString(pts).buffer(lanes * CUTTING_LANE / 2.0 + CUTTING_MARGIN, quad_segs=2, cap_style="flat")
        if not strip.is_empty:
            out.append(strip)
    return out


def _layer(tags) -> int:
    try:
        return int(float(tags.get("layer", "0")))
    except ValueError:
        return 0


def build_graph(data: osm_mod.OsmData, rect):
    """rect: the part of the plan frame that roads are built in (a shapely box)."""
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
                    bpass=t.get("tunnel") == "building_passage",
                    bridge=t.get("bridge", "no") not in ("no", ""), layer=_layer(t),
                    tunnel=t.get("tunnel") == "yes")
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


def assign_widths(edges, buildings_polys):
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
        # a road in a tunnel or on a bridge is as wide as its class and lanes say: the buildings
        # that stand over it, or under it, say nothing about it, and are cut back to it
        carried = e.tunnel or e.bridge or e.layer >= 1
        e.clearance = clear
        if _is_carriage(e):
            cls = e.cls if e.kind == "drive" else e.was_cls
            one = e.oneway != 0
            if cls.endswith("_link"):
                lo, hi = LINK_RANGE_ONE_WAY if one else LINK_RANGE_TWO_WAY
            else:
                lo, hi = (CLASS_RANGE_ONE_WAY if one else CLASS_RANGE_TWO_WAY).get(cls, (4.5, 6.5))
            if e.tag_width and 2.4 <= e.tag_width <= 30.0:
                want = e.tag_width
            elif e.pair >= 0:
                want = e.lanes * 3.25 + 0.5 if e.lanes else 4.0
                want = max(want, e.pair_gap + 0.4)      # the two halves must meet in the middle
            elif carried:
                want = min(max(e.lanes * 3.25 + 0.5, lo), hi) if e.lanes else (lo + hi) / 2.0
            else:
                want = STREET_SHARE * 2.0 * clear if len(outside) else lo
                if e.lanes:
                    want = min(max(want, e.lanes * 3.0), e.lanes * 3.75 + 2.5)
                want = min(max(want, lo), hi)
            e.wanted_width = want
            half = want / 2.0
            if carried:
                e.clearance = max(clear, half + PAVEMENT_MIN)
            elif len(outside):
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


DISC_SIDES = 24


def _disc(x: float, n: float, radius: float) -> Polygon:
    """A round end for the roads that meet at a junction: a 24-sided shape drawn round the
    circle, its corners at the same compass points wherever it is. Two roads of one width that
    meet at a point get the very same shape, so joining them leaves no splinters."""
    k = np.arange(DISC_SIDES) * (2.0 * math.pi / DISC_SIDES)
    r = radius / math.cos(math.pi / DISC_SIDES)
    return Polygon(np.stack([x + r * np.cos(k), n + r * np.sin(k)], axis=1))


def _edge_areas(edges, nodes) -> list:
    """The strip of each edge, square at both ends, and one round end for each width at each
    junction. A dead end stays square."""
    out = []
    ends = set()
    for e in edges:
        half = e.width / 2.0
        # sharp joins: a bend in the middle line makes one corner in each side, not a fan of them
        out.append(e.line.buffer(half, cap_style="flat", join_style="mitre", mitre_limit=1.6))
        for nid, at in ((e.a, e.line.coords[0]), (e.b, e.line.coords[-1])):
            dead = sum(1 for _ in nodes[nid].edges) == 1 and nodes[nid].osm_id != 0
            key = (nid, round(half, 3))
            if not dead and key not in ends:
                ends.add(key)
                out.append(_disc(at[0], at[1], half))
    return out


SMALL_HOLE = 30.0          # an island in the road smaller than this, in square metres, is paved over
WINDOW_MARGIN = 64.0       # a tile is handed the blocks this far beyond it
GRAIN = 1.0 / 1024.0       # the grid every point of a block is put on, the same one the ground's mesh uses


def on_grain(geoms):
    """Shapes with every point moved onto the 1/1024 m grid, and anything that collapses in the
    move (a splinter, a spike with no width) taken away. Returns an array like the one given."""
    # the second call only takes the grid off the shapes again: see ground.on_grain
    return shapely.set_precision(shapely.set_precision(np.asarray(geoms, dtype=object), GRAIN), 0.0)


class Surfaces:
    """What is at road level, for the whole map: the strip of every road, and the blocks left
    standing between them.

    The blocks are worked out once, for the whole map, and a tile is handed the ones near it
    whole. Rounding a corner or setting a kerb back is done by a routine that first tidies the
    outline it is given, by an amount that depends on where the outline starts and ends, so a
    block cut off at the edge of a tile came out a few millimetres different from the same
    block cut off at the edge of the next one, and the two tiles did not meet. Handing each
    tile the same whole shape is what makes them agree along their shared edge.
    """

    def __init__(self, nodes, edges, footprints, ped_areas):
        self.nodes = nodes
        self.edges = edges
        self.ped_areas = list(ped_areas)
        self.keep = [p for p in footprints if p.area >= 12.0]
        self.keep_tree = STRtree(self.keep) if self.keep else None
        self.drive, self.ped = self._strips(())
        self.drive_tree = STRtree(self.drive) if self.drive else None
        self.ped_tree = STRtree(self.ped) if self.ped else None
        self.road_blocks, self.low_blocks = [], []
        self.low_parent, self.cut = [], set()
        self.inside_kerb, self.inside_gap = [], []
        self.road_tree = self.low_tree = None
        self.low_strips, self.low_strip_tree = [], None      # the strips that are on the ground, not on a deck

    def _strips(self, left_out) -> tuple:
        """(the strips of the roads, the strips of the pedestrianised streets), without the
        edges whose numbers are in left_out."""
        edges, nodes = self.edges, self.nodes
        drive = _edge_areas([e for e in edges if e.kind == "drive" and e.id not in left_out], nodes)
        cores = [g for g in (p.buffer(-1.0) for p in self.ped_areas) if not g.is_empty]
        core_tree = STRtree(cores) if cores else None
        whole, cut = [], []
        for e in edges:
            if e.kind != "ped" or e.id in left_out:
                continue
            # a pedestrianised way that only crosses a mapped square gets no strip of its own there
            if core_tree is not None and not _is_carriage(e):
                hit = [cores[int(k)] for k in core_tree.query(e.line, predicate="intersects")]
                if hit:
                    line = e.line.difference(unary_union(hit))
                    if not line.is_empty and line.length >= 1.0:
                        cut.append(line.buffer(e.width / 2.0, quad_segs=6))
                    continue
            whole.append(e)
        return drive, _edge_areas(whole, nodes) + cut

    @staticmethod
    def _near(tree, items, shape):
        if tree is None:
            return []
        return [items[int(k)] for k in sorted(int(k) for k in tree.query(shape, predicate="intersects"))]

    def rough(self, rect) -> list:
        """Every strip of road or pedestrianised street that touches a rectangle, as it comes,
        bridges and all."""
        window = box(*rect)
        return self._near(self.drive_tree, self.drive, window) + self._near(self.ped_tree, self.ped, window)

    def _round(self, blocks, window, beside=None):
        """Blocks with their corners rounded to KERB_RADIUS, but not where a building stands, and
        with the small ones that lie wholly inside the window taken away. beside: only the
        corners that touch this shape are rounded; the rest have been rounded before, and doing
        it again would shave a splinter off every one of them."""
        if not blocks:
            return []
        arr = np.array(blocks, dtype=object)
        opened = shapely.buffer(shapely.buffer(arr, -KERB_RADIUS, quad_segs=ROUND_SEGS), KERB_RADIUS, quad_segs=ROUND_SEGS)
        cut = shapely.difference(arr, opened)                       # what rounding takes off each block
        edge = window.boundary
        out = []
        for block, off in zip(blocks, cut):
            if not off.is_empty:
                # a corner is taken off whole, exactly as the rounding left it; a hairline is
                # not a corner, and stays
                bits = [b for b in _polys(off) if b.area >= 0.02 and not b.buffer(-0.02).is_empty]
                if beside is not None:
                    bits = [b for b in bits if b.distance(beside) < 0.05]
                off = unary_union(bits) if bits else Polygon()
            if not off.is_empty and self.keep_tree is not None:
                stands = self._near(self.keep_tree, self.keep, off)
                if stands:
                    off = off.difference(unary_union(stands).buffer(1.0, quad_segs=2))
            rest = block if off.is_empty else block.difference(off)
            for part in _polys(rest):
                if part.area >= SMALL_HOLE or part.intersects(edge):
                    out.append(part)
        return out

    def make_blocks(self, rect, decked=(), stubs=(), say=None) -> None:
        """Work out the blocks of the whole map. rect: (x0, n0, x1, n1), everything that is
        built. decked: the numbers of the edges that are carried on a deck and so leave the
        ground under them as it is. stubs: strips of road on the ground along those edges, where
        a bridge's own line leaves a junction before its deck begins (decks.Decks.stubs)."""
        import time

        from ground import KERB_RUN

        say = say or (lambda _text: None)
        t = time.time()
        left_out = set(decked)
        drive, ped = self._strips(left_out)
        self.low_strips = drive + ped
        self.low_strip_tree = STRtree(self.low_strips) if self.low_strips else None
        x0, n0, x1, n1 = rect
        whole = box(x0 - 8.0, n0 - 8.0, x1 + 8.0, n1 + 8.0)
        road = unary_union(drive + list(stubs)) if drive or len(stubs) else Polygon()
        blocks = self._round(_polys(whole.difference(road)), whole)
        blocks = [p for g in on_grain(blocks) for p in _polys(g) if p.area >= 0.5]
        say("blocks: %d between the roads in %.0f s" % (len(blocks), time.time() - t))
        t = time.time()
        ped_tree = STRtree(ped) if ped else None
        low, parent, cut = [], [], set()
        for k, block in enumerate(blocks):
            near = self._near(ped_tree, ped, block)
            if not near:
                low.append(block)
                parent.append(k)
                continue
            paved = unary_union(near)
            pieces = self._round(_polys(block.difference(paved)), whole, beside=paved)
            cut.add(k)
            for g in on_grain(pieces) if pieces else []:
                for piece in _polys(g):
                    if piece.area >= 0.5:
                        low.append(piece)
                        parent.append(k)
        self.road_blocks, self.low_blocks, self.low_parent, self.cut = blocks, low, parent, cut
        arr = np.array(low, dtype=object)
        # the kerb's inner line, and the line buildings are kept behind: worked out for each
        # block whole, so that every tile that sees the block sees the same lines
        self.inside_kerb = list(on_grain(shapely.buffer(arr, -KERB_RUN, join_style="mitre", mitre_limit=2.0))) \
            if len(low) else []
        self.inside_gap = list(shapely.buffer(arr, -BUILDING_GAP, quad_segs=2)) if len(low) else []
        self.road_tree = STRtree(blocks) if blocks else None
        self.low_tree = STRtree(low) if low else None
        say("blocks: %d once the pedestrianised streets are cut from them, in %.0f s" % (len(low), time.time() - t))

    def blocks_state(self) -> dict:
        """What make_blocks() worked out, to keep between runs."""
        return {k: getattr(self, k) for k in ("road_blocks", "low_blocks", "low_parent", "cut", "inside_kerb",
                                              "inside_gap", "low_strips")}

    def set_blocks(self, state: dict) -> None:
        for k, v in state.items():
            setattr(self, k, v)
        self.road_tree = STRtree(self.road_blocks) if self.road_blocks else None
        self.low_tree = STRtree(self.low_blocks) if self.low_blocks else None
        self.low_strip_tree = STRtree(self.low_strips) if self.low_strips else None

    def window(self, rect) -> dict:
        """What a tile needs of the blocks. rect: (x0, n0, x1, n1). Returns the blocks left
        standing between the carriageways ("road_blocks"), those of them a pedestrianised
        street was cut from ("cut_blocks"), the blocks left between everything at road level
        ("low_blocks") with the kerb's inner line of each ("inside_kerb"), and the window
        itself, which is rect with WINDOW_MARGIN added all round. What is not in a block is
        road, or road-level paving. The blocks are whole: they are not cut off at the window."""
        x0, n0, x1, n1 = rect
        m = WINDOW_MARGIN
        window = box(x0 - m, n0 - m, x1 + m, n1 + m)
        rk = sorted(int(k) for k in self.road_tree.query(window, predicate="intersects")) if self.road_tree else []
        lk = sorted(int(k) for k in self.low_tree.query(window, predicate="intersects")) if self.low_tree else []
        return {"window": window,
                "road_blocks": [self.road_blocks[k] for k in rk],
                "cut_blocks": [self.road_blocks[k] for k in rk if k in self.cut],
                "low_blocks": [self.low_blocks[k] for k in lk],
                "inside_kerb": [self.inside_kerb[k] for k in lk]}

    def kept_clear_of_roads(self, shape) -> list:
        """The blocks that touch a shape, each drawn in by the gap buildings keep from the road."""
        if self.low_tree is None:
            return []
        out = []
        for k in sorted(int(k) for k in self.low_tree.query(shape, predicate="intersects")):
            g = self.inside_gap[k]
            if not g.is_empty:
                out.append(g)
        return out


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


def crossings(data: osm_mod.OsmData, edges, rect):
    """Crossing nodes that sit on a drive edge, with the edge they belong to."""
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


def fill_lanes(edges) -> None:
    """Lane counts for the edges the map does not give one for."""
    for e in edges:
        if e.kind == "foot":
            e.lanes = 0
        elif not e.lanes:
            if e.oneway != 0:
                e.lanes = 2 if e.width >= 6.4 else 1
            else:
                e.lanes = 2 if e.width >= 5.4 else 1


class Lookup:
    """The road network, found quickly by place: what a tile needs of it to lay its paint,
    its parked vehicles and its street names."""

    def __init__(self, net: RoadNet, node_tags: dict | None = None):
        self.net = net
        self.nodes = net.nodes
        self.edges = net.edges
        self.node_tags = node_tags or {}
        self.edge_tree = STRtree([e.line for e in net.edges]) if net.edges else None
        self.halves = [e for e in net.edges if e.kind == "drive" and e.pair >= 0]
        self.half_tree = STRtree([e.line for e in self.halves]) if self.halves else None
        self.marked = [c for c in net.crossings if c["kind"] in ("zebra", "signal")]
        self.marked_tree = STRtree([Point(c["x"], c["n"]) for c in self.marked]) if self.marked else None
        self.cross_by_edge = {}
        for c in net.crossings:
            self.cross_by_edge.setdefault(c["edge"], []).append(c)
        self.carriage_deg = [sum(1 for i in nd.edges if net.edges[i].kind in ("drive", "ped")) for nd in net.nodes]

    def edges_near(self, rect, margin: float = 0.0) -> list:
        """The edges that come within `margin` of a rectangle (x0, n0, x1, n1), lowest number first."""
        if self.edge_tree is None:
            return []
        x0, n0, x1, n1 = rect
        found = self.edge_tree.query(box(x0 - margin, n0 - margin, x1 + margin, n1 + margin), predicate="intersects")
        return [self.edges[int(k)] for k in sorted(int(k) for k in found)]

    def crossings_near(self, rect, margin: float = 0.0) -> list:
        if self.marked_tree is None:
            return []
        x0, n0, x1, n1 = rect
        found = self.marked_tree.query(box(x0 - margin, n0 - margin, x1 + margin, n1 + margin), predicate="intersects")
        return [self.marked[int(k)] for k in sorted(int(k) for k in found)]

    def marked_near_point(self, x: float, n: float, reach: float) -> bool:
        if self.marked_tree is None:
            return False
        return len(self.marked_tree.query(Point(x, n).buffer(reach, quad_segs=2), predicate="intersects")) > 0


def build(data: osm_mod.OsmData, footprints, rect, log=None) -> RoadNet:
    """rect: (x0, n0, x1, n1), the part of the plan frame that roads are built in."""
    import time

    say = log or (lambda _text: None)
    t = time.time()
    rect = box(*rect)
    nodes, edges, way_edges, osm_to_node = build_graph(data, rect)
    say("roads: graph of %d nodes and %d edges in %.1f s" % (len(nodes), len(edges), time.time() - t))
    t = time.time()
    near = [p for p in footprints if p.area >= 12.0 and p.intersects(rect)]
    clamps = assign_widths(edges, footprints)
    fill_lanes(edges)
    say("roads: widths in %.1f s" % (time.time() - t))
    t = time.time()
    surfaces = Surfaces(nodes, edges, near, [p for p in data.ped_areas if p.intersects(rect)])
    say("roads: %d strips of road ready in %.1f s" % (len(surfaces.drive) + len(surfaces.ped), time.time() - t))
    restr, skipped = turn_restrictions(data, nodes, edges, way_edges, osm_to_node)
    if skipped:
        clamps.append({"note": "%d turn restriction relations are not in the road data" % sum(skipped.values()),
                       "reasons": skipped})
    cross = crossings(data, edges, rect)
    return RoadNet(nodes, edges, restr, cross, surfaces, clamps, way_edges, osm_to_node)
