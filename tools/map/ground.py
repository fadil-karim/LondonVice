"""The ground of one tile: what kind of surface lies where, and the mesh laid over the terrain.

A tile's ground is worked out on its own, from shapes that reach a little beyond it, and comes
out the same along an edge as the tile on the other side works it out: nothing here looks
further than a few metres, and every point is rounded to the same 1/1024 m before it is used.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, replace

import mapbox_earcut as earcut
import numpy as np
import shapely
from shapely.geometry import Polygon, box
from shapely.ops import unary_union
from shapely.strtree import STRtree

from common import ORIGIN_E, ORIGIN_N
from terrain import CELL, Terrain

RENDER_CELLS = 32     # 256 m: the ground is drawn in squares this many cells across
SOLID_CELLS = 8       # 64 m: and is solid in squares this many across
GRAIN = 1024.0        # every point of the mesh sits on a grid of 1/1024 m

KERB_H = 0.125
KERB_RUN = 0.18       # horizontal run of the chamfered kerb face

# What a surface looks like, in the order the ground shader knows them by.
KINDS = ["road", "paving", "kerb", "pavement", "plaza", "grass", "stone", "bed", "water", "gravel", "deep"]
KIND_ID = {k: i for i, k in enumerate(KINDS)}
# What it is to drive or walk on. "deep" is the bed of a river or a canal: nobody is meant to be there.
SURFACES = ["road", "pavement", "grass", "shallows", "deep"]
KIND_SURFACE = {"road": "road", "paving": "pavement", "kerb": "pavement", "pavement": "pavement",
                "plaza": "pavement", "grass": "grass", "stone": "pavement", "bed": "shallows",
                "gravel": "grass", "deep": "deep"}
# sRGB base colours, the shader adds grain, slab joints and wet gloss. Also what the flat map is drawn in.
KIND_COLOUR = {
    "road": (0.215, 0.220, 0.232),
    "paving": (0.505, 0.490, 0.465),
    "kerb": (0.640, 0.640, 0.625),
    "pavement": (0.575, 0.570, 0.555),
    "plaza": (0.630, 0.610, 0.575),
    "grass": (0.330, 0.455, 0.250),
    "stone": (0.560, 0.545, 0.510),
    "bed": (0.250, 0.235, 0.190),
    "water": (0.165, 0.250, 0.275),
    "gravel": (0.360, 0.340, 0.310),
    "deep": (0.250, 0.235, 0.190),
}

# Water, by the kind of thing it is. drop: how far below its banks the surface lies. depth: how
# far below the surface the bed lies. A walled water has a parapet along it and a sheer side;
# the others have a shore that slopes in over `run` metres. The river is the one water that is
# level: its surface and its bed are heights above the sea, not depths below its banks.
RIVER_LEVEL = 1.0     # the Thames is tidal; this is about the middle of its range at Westminster
RIVER_BED = -1.5
WATER = {
    "river": {"walled": True, "level": RIVER_LEVEL, "bed": RIVER_BED, "run": 0.0},
    "canal": {"walled": True, "drop": 1.1, "depth": 1.4, "run": 0.0},
    "lake": {"walled": False, "drop": 0.30, "depth": 0.45, "run": 1.6},
    "fountain": {"walled": False, "drop": 0.12, "depth": 0.25, "run": 0.35},
}
WATER_ORDER = ("river", "canal", "lake", "fountain")
WATERSIDE = 2.2       # a road is never nearer water than this: room for its kerb, a pavement and the wall
QUAY = 2.4            # walled water keeps this far from the wall of other water: a way across between them
WALL_H = 1.0          # the parapet along walled water, above the pavement
WALL_W = 0.40
WALL_RUN = 0.05       # how far a wall's face leans
ON_LINE = 0.002       # a point of the mesh this near a line is on it: every point is rounded to about a millimetre,
                      # and a millimetre across a wall's face is a hand's breadth up it
WALL_ZONES = ("top", "inner", "beside", "turn", "high", "step")    # decks._walls: in the order a surface is cut by them
PIT = 0.5             # how far into the ground the sides of the block under a deck's end go


@dataclass
class Part:
    """One kind of surface over one shape. level: metres above whatever `field` names: "" is
    the ground, "sea" is the sea, anything else is whatever build_mesh is given under that
    name, which is a deck. A part with `toward` is a slope: it is at the height of the part
    called `toward` where it touches it, and at its own height `run` metres away from it and
    beyond; or, given `edge`, along that line exactly, however far off it is."""
    kind: str
    geom: object
    level: float
    key: str = ""
    toward: str = ""
    run: float = 0.0
    crisp: bool = False        # a wall: its faces are shaded on their own, not blended into the ground
    field: str = ""
    ghost: bool = False        # not drawn: only there for other parts to slope towards
    edge: object = None        # the line a slope is at its own height along
    under: bool = False        # faces down: the underside of a deck, or a wall seen from under one


def _polys(g):
    if g is None or g.is_empty:
        return []
    if g.geom_type == "Polygon":
        return [g]
    return [p for p in getattr(g, "geoms", []) if p.geom_type == "Polygon" and not p.is_empty]


def _clip(g, x0, n0, x1, n1):
    """The part of a shape inside a rectangle. The quick way refuses some slivers; those go the slow way."""
    try:
        return shapely.clip_by_rect(g, x0, n0, x1, n1)
    except shapely.errors.GEOSException:
        return g.intersection(box(x0, n0, x1, n1))


def _union(items):
    items = [g for g in items if g is not None and not g.is_empty]
    return unary_union(items) if items else Polygon()


def _near(shapes, tree, region):
    if tree is None:
        return []
    return [shapes[int(k)] for k in sorted(int(k) for k in tree.query(region, predicate="intersects"))]


def on_grain(g):
    """A shape with every point moved onto the mesh's 1/1024 m grid, less whatever collapses in
    the move. The shape that comes back is an ordinary one: left as the library makes it, it
    would carry the grid with it, and every later cut of it would be moved onto the grid again,
    by a different amount in each tile that cuts it."""
    return shapely.set_precision(shapely.set_precision(g, 1.0 / GRAIN), 0.0)


class Sources:
    """The mapped shapes a tile's ground is cut from, found quickly for any rectangle."""

    def __init__(self, greens, plazas, waters, water_kinds, rail_land=()):
        self.greens = list(greens)
        self.green_tree = STRtree(self.greens) if self.greens else None
        self.plazas = list(plazas)
        self.plaza_tree = STRtree(self.plazas) if self.plazas else None
        self.rail_land = list(rail_land)
        self.rail_tree = STRtree(self.rail_land) if self.rail_land else None
        self.waters = {}
        for poly, kind in zip(waters, water_kinds):
            self.waters.setdefault(kind if kind in WATER else "lake", []).append(poly)
        self.wet = {}                 # kind -> [{"wet", "inner"} and, for a walled water, {"top", "foot"}]
        self.wet_trees = {}

    def make_wet(self, surfaces, say=None) -> None:
        """Where the water of the whole map lies, once every road has had room for its kerb, a
        pavement and the wall: each stretch of water with the shapes of its wall or its shore.
        Worked out once for the whole map, like the blocks (roads.Surfaces), and for the same
        reason. surfaces: roads.Surfaces with its blocks made."""
        say = say or (lambda _text: None)
        low, tree = surfaces.low_blocks, surfaces.low_tree
        beside = {}

        def waterside(k):
            if k not in beside:
                beside[k] = low[k].buffer(-WATERSIDE, quad_segs=2)
            return beside[k]

        taken = []
        for kind in WATER_ORDER:
            shapes = self.waters.get(kind, [])
            if not shapes or tree is None:
                continue
            spec = WATER[kind]
            taken_tree = STRtree(taken) if taken else None
            recs = []
            for body in _polys(unary_union(shapes)):
                ks = sorted(int(k) for k in tree.query(body, predicate="intersects"))
                if not ks:
                    continue
                wet = body.intersection(_union([waterside(k) for k in ks]))
                if taken_tree is not None and not wet.is_empty:
                    if spec["walled"]:
                        # a dock stops short of the river it opens into: a quay is left where
                        # its gates would be, and each of the two has a wall all the way round
                        there = _union(_near(taken, taken_tree, wet.buffer(QUAY)))
                        wet = wet.difference(there.buffer(QUAY, join_style="mitre", mitre_limit=2.0))
                    else:
                        wet = wet.difference(_union(_near(taken, taken_tree, wet)))
                for piece in _polys(wet):
                    if piece.area < 4.0:
                        continue
                    for w in _polys(on_grain(piece)):
                        if w.area < 4.0:
                            continue
                        if spec["walled"]:
                            top = w.buffer(WALL_W, join_style="mitre", mitre_limit=2.0)
                            rec = {"wet": w, "top": top,
                                   "foot": top.buffer(WALL_RUN, join_style="mitre", mitre_limit=2.0),
                                   "inner": w.buffer(-WALL_RUN, join_style="mitre", mitre_limit=2.0)}
                            taken.append(rec["foot"])
                        else:
                            rec = {"wet": w, "inner": w.buffer(-spec["run"], quad_segs=2)}
                            taken.append(w)
                        recs.append(rec)
            self.wet[kind] = recs
            self.wet_trees[kind] = STRtree([r.get("foot", r["wet"]) for r in recs]) if recs else None
            say("water: %d stretches of %s" % (len(recs), kind))

    def set_wet(self, wet: dict) -> None:
        """What make_wet() worked out, kept from an earlier run."""
        self.wet = wet
        self.wet_trees = {kind: (STRtree([r.get("foot", r["wet"]) for r in recs]) if recs else None)
                          for kind, recs in wet.items()}

    def wet_near(self, kind: str, region) -> list:
        tree = self.wet_trees.get(kind)
        if tree is None:
            return []
        recs = self.wet[kind]
        return [recs[int(k)] for k in sorted(int(k) for k in tree.query(region, predicate="intersects"))]

    def in_river(self, point) -> bool:
        tree = self.wet_trees.get("river")
        return tree is not None and len(tree.query(point, predicate="intersects")) > 0 and \
            any(r["wet"].contains(point) for r in self.wet_near("river", point))


def make_parts(rect, surfaces: dict, sources: Sources, pits=(), walls=None):
    """Split a rectangle (x0, n0, x1, n1) into surfaces that do not overlap.

    surfaces: what roads.Surfaces.window() returned for a window that holds the rectangle.
    pits: the shapes under decks that lie on the ground or nearly. There is no ground there:
    the deck stands on a block of its own.
    walls: where the ground drops from one of its two levels to the other near a bridge's end
    (decks.Decks.walls_near): shapes by name. The drop and the walls along it are in the
    ground's own heights (decks.Ground); the shapes are only where the mesh has to be cut.
    Every shape that goes in is one worked out for the whole map, and is only cut here, along
    straight lines, so that the tile next door cuts the very same shape along the same line.
    Returns (the ground's parts, the water's parts)."""
    x0, n0, x1, n1 = rect
    region = box(*rect)
    reach = box(x0 - 8.0, n0 - 8.0, x1 + 8.0, n1 + 8.0)

    def cut(shapes):
        out = []
        for g in shapes:
            if g.is_empty or not g.intersects(reach):
                continue
            c = g.intersection(reach)
            if not c.is_empty:
                out.append(c)
        return out

    between_roads = _union(cut(surfaces["road_blocks"]))
    low_blocks = cut(surfaces["low_blocks"])
    between_low = _union(low_blocks)
    road = region.difference(between_roads)
    # only the blocks a pedestrianised street was cut from have any road-level paving in them
    cut_from = cut(surfaces["cut_blocks"])
    paving = _union(cut_from).difference(between_low).intersection(region) if cut_from else Polygon()
    parts = [Part("road", road, 0.0, key="low"), Part("paving", paving, 0.0, key="low")]
    water_parts = []
    if low_blocks:
        inside_kerb = _union(cut(surfaces["inside_kerb"]))
        parts.append(Part("kerb", between_low.difference(inside_kerb).intersection(region), KERB_H, toward="low", run=KERB_RUN))
        dry = inside_kerb.intersection(region)

        for kind in WATER_ORDER:
            recs = sources.wet_near(kind, reach)
            if not recs:
                continue
            spec = WATER[kind]
            level = "level" in spec
            field = "sea" if level else ""
            surface = spec["level"] if level else KERB_H - spec["drop"]
            bed = spec["bed"] if level else KERB_H - spec["drop"] - spec["depth"]
            wet = _union(cut([r["wet"] for r in recs])).intersection(region)
            inner = _union(cut([r["inner"] for r in recs])).intersection(region)
            if wet.is_empty:
                continue
            if spec["walled"]:
                top = _union(cut([r["top"] for r in recs]))
                foot = _union(cut([r["foot"] for r in recs]))
                key = "top_" + kind
                parts.append(Part("stone", top.difference(wet).intersection(dry), KERB_H + WALL_H, key=key, crisp=True))
                parts.append(Part("stone", foot.difference(top).intersection(dry), KERB_H, toward=key, run=WALL_RUN, crisp=True))
                parts.append(Part("stone", wet.difference(inner), bed, toward=key, run=WALL_RUN, crisp=True, field=field))
                parts.append(Part("deep", inner, bed, key="bed_" + kind, field=field))
                dry = dry.difference(foot)
            else:
                key = "bed_" + kind
                # the shore is the bank's height all along the water's outline, not only where
                # the bed happens to be a shore's width away, which at a corner it is not
                outline = shapely.union_all([r["wet"].boundary for r in recs])
                parts.append(Part("bed", inner, bed, key=key, field=field))
                parts.append(Part("bed", wet.difference(inner), KERB_H, toward=key, run=spec["run"], edge=outline))
                dry = dry.difference(wet)
            water_parts.append(Part("water", wet, surface, key="water_" + kind, field=field))

        greens = _near(sources.greens, sources.green_tree, region)
        grass = _union([_clip(g, *reach.bounds) for g in greens]).intersection(dry) if greens else Polygon()
        plazas = _near(sources.plazas, sources.plaza_tree, region)
        plaza = _union([_clip(g, *reach.bounds) for g in plazas]).intersection(dry).difference(grass) \
            if plazas else Polygon()
        rails = _near(sources.rail_land, sources.rail_tree, region)
        gravel = Polygon()
        if rails:
            gravel = _union([_clip(g, *reach.bounds) for g in rails]).intersection(dry)
            for other in (grass, plaza):
                if not other.is_empty and not gravel.is_empty:
                    gravel = gravel.difference(other)
        pavement = dry
        for other in (grass, plaza, gravel):
            if not other.is_empty:
                pavement = pavement.difference(other)
        parts.append(Part("pavement", pavement, KERB_H))
        parts.append(Part("plaza", plaza, KERB_H))
        parts.append(Part("grass", grass, KERB_H))
        parts.append(Part("gravel", gravel, KERB_H))

    if walls:
        parts = _walled(parts, {name: g.intersection(region) for name, g in walls.items()
                                if not g.is_empty and g.intersects(region)})
    pit = _union(cut(pits)) if len(pits) else Polygon()
    if not pit.is_empty:
        for part in parts:
            if not part.geom.is_empty:
                part.geom = part.geom.difference(pit)
    return [p for p in parts if not p.geom.is_empty], water_parts


def _walled(parts: list, shapes: dict) -> list:
    """The ground's parts cut along the lines the ground drops on near a bridge's end.

    The ground there is one surface with a sheer drop in it, and a wall along the top of the
    drop where it is a tall one: all of that is in its heights. What is left to do here is to
    cut every surface along the lines those heights bend on, so that the mesh has points where
    the ground has corners, and to call the pieces what they are: a wall's top and faces are
    stone, a step is whatever was there, stood on end. A piece keeps its part's key, level
    and slope, so that a kerb is still a kerb up the face of a step."""
    zones = [(name, shapes[name]) for name in WALL_ZONES if name in shapes and not shapes[name].is_empty]
    if not zones:
        return parts
    whole = _union([g for _name, g in zones])
    by_key = {p.key: p for p in parts if p.key}
    out = []
    for part in parts:
        base = by_key.get(part.toward) if part.toward else None
        on_ground = part.field == "" or (base is not None and base.field == "")
        if part.geom.is_empty or not on_ground or not part.geom.intersects(whole):
            out.append(part)
            continue
        rest = part.geom
        for name, zone in zones:
            piece = rest.intersection(zone)
            if piece.is_empty:
                continue
            rest = rest.difference(zone)
            if _polys(piece):
                out.append(replace(part, geom=piece, kind=part.kind if name == "step" else "stone", crisp=True))
        part.geom = rest
        out.append(part)
    return out


# ---- cutting along the lines the terrain bends on ---------------------------------------------

def _east(a: int) -> float:
    return a * CELL - ORIGIN_E


def _north(b: int) -> float:
    return b * CELL - ORIGIN_N


def cells_of(rect) -> tuple:
    """(a0, a1, b0, b1): the cells, counted from the grid's own zero, that cover a rectangle."""
    x0, n0, x1, n1 = rect
    return (int(math.floor((x0 + ORIGIN_E) / CELL + 1e-9)), int(math.ceil((x1 + ORIGIN_E) / CELL - 1e-9)),
            int(math.floor((n0 + ORIGIN_N) / CELL + 1e-9)), int(math.ceil((n1 + ORIGIN_N) / CELL - 1e-9)))


def split_cells(geom, cells: tuple):
    """Cut a shape on the 8 m grid, and each cell along the terrain's split from its south-west
    corner to its north-east one, so that every piece lies in one flat triangle of the ground.
    Returns [(a, b, polygon)]: the cell's number east and north, counted from the grid's zero.
    Only the cells in `cells` (a0, a1, b0, b1) are looked at."""
    out = []

    def keep(g, a, b):
        for p in _polys(g):
            if p.area > CRUMB:
                out.append((a, b, p))

    def rec(g, a0, a1, b0, b1):
        if g.is_empty:
            return
        if a1 - a0 == 1 and b1 - b0 == 1:
            xa, xb, na, nb = _east(a0), _east(a1), _north(b0), _north(b1)
            for p in _polys(g):
                c = np.asarray(p.exterior.coords)[:, :2]
                side = (c[:, 0] - xa) - (c[:, 1] - na)             # above zero: south-east of the split
                if side.min() >= -1e-9 or side.max() <= 1e-9:
                    keep(p, a0, b0)
                else:
                    keep(p.intersection(Polygon([(xa, na), (xb, na), (xb, nb)])), a0, b0)
                    keep(p.intersection(Polygon([(xa, na), (xb, nb), (xa, nb)])), a0, b0)
            return
        if a1 - a0 >= b1 - b0:
            mid = (a0 + a1) // 2
            rec(g.intersection(box(_east(a0), _north(b0), _east(mid), _north(b1))), a0, mid, b0, b1)
            rec(g.intersection(box(_east(mid), _north(b0), _east(a1), _north(b1))), mid, a1, b0, b1)
        else:
            mid = (b0 + b1) // 2
            rec(g.intersection(box(_east(a0), _north(b0), _east(a1), _north(mid))), a0, a1, b0, mid)
            rec(g.intersection(box(_east(a0), _north(mid), _east(a1), _north(b1))), a0, a1, mid, b1)

    a0, a1, b0, b1 = cells
    for poly in _polys(geom):
        # each piece is only cut by the cells it reaches, which for most pieces is a handful
        pa0, pa1, pb0, pb1 = cells_of(poly.bounds)
        pa0, pa1, pb0, pb1 = max(pa0, a0), min(pa1, a1), max(pb0, b0), min(pb1, b1)
        if pa0 >= pa1 or pb0 >= pb1:
            continue
        rec(poly.intersection(box(_east(pa0), _north(pb0), _east(pa1), _north(pb1))), pa0, pa1, pb0, pb1)
    return out


# Where the ground changes from one flat triangle to the next: three families of lines, CELL apart.
CREASES = (
    (np.array([1.0, 0.0]), -ORIGIN_E),                           # lines of constant x
    (np.array([0.0, 1.0]), -ORIGIN_N),                           # lines of constant n
    (np.array([1.0, -1.0]), ORIGIN_N - ORIGIN_E),                # the split in each cell: x - n constant
)


def split_line(points: np.ndarray) -> np.ndarray:
    """A line (k, 2) in plan with a point added wherever it passes from one flat triangle of the
    ground to the next, so that a ribbon laid along it bends where the ground does."""
    p = np.asarray(points, dtype=np.float64)
    out = [p[:1]]
    for a, b in zip(p[:-1], p[1:]):
        ts = []
        for along, origin in CREASES:
            ua, ub = float(a @ along) - origin, float(b @ along) - origin
            if abs(ub - ua) < 1e-9:
                continue
            lines = np.arange(math.floor(min(ua, ub) / CELL) + 1, math.ceil(max(ua, ub) / CELL)) * CELL
            ts.extend(((lines - ua) / (ub - ua)).tolist())
        last = 0.0
        length = float(np.hypot(*(b - a)))
        for t in sorted(ts):
            if (t - last) * length > 0.02 and (1.0 - t) * length > 0.02:      # no slivers
                out.append((a + (b - a) * t)[None])
                last = t
        out.append(b[None])
    return np.concatenate(out)


def slice_triangles(tris: np.ndarray) -> np.ndarray:
    """Cut triangles (m, 3, 2) in plan along the grid lines and the terrain's split in every cell,
    so that each one that comes out lies in one flat triangle of the ground. Winding is kept."""
    eps = 1e-7
    tris = np.asarray(tris, dtype=np.float64).reshape(-1, 3, 2)
    for along, origin in CREASES:
        done = []
        todo = tris
        while len(todo):
            u = todo @ along - origin                             # (m, 3)
            lo, hi = u.min(axis=1), u.max(axis=1)
            first = np.floor((lo + eps) / CELL)
            crosses = np.floor((hi - eps) / CELL) > first
            done.append(todo[~crosses])
            t, u = todo[crosses], u[crosses]
            if not len(t):
                break
            s = u - ((first[crosses] + 1.0) * CELL)[:, None]      # signed distance of each corner from the cut
            on = np.abs(s) <= eps
            # a corner on the cut, the other two either side of it: two triangles through that corner
            through = on.any(axis=1)
            pieces = []
            if through.any():
                tt, ss = t[through], s[through]
                k = np.argmax(on[through], axis=1)
                rows = np.arange(len(tt))
                a, b, c = tt[rows, k], tt[rows, (k + 1) % 3], tt[rows, (k + 2) % 3]
                sb, sc = ss[rows, (k + 1) % 3], ss[rows, (k + 2) % 3]
                p = b + (c - b) * (sb / (sb - sc))[:, None]
                pieces += [np.stack([a, b, p], axis=1), np.stack([a, p, c], axis=1)]
            # one corner alone on its side: a triangle off that corner and a four-sided rest
            rest = ~through
            if rest.any():
                tt, ss = t[rest], s[rest]
                pos = ss > 0
                alone = np.where(pos.sum(axis=1) == 1, np.argmax(pos, axis=1), np.argmax(~pos, axis=1))
                rows = np.arange(len(tt))
                a, b, c = tt[rows, alone], tt[rows, (alone + 1) % 3], tt[rows, (alone + 2) % 3]
                sa, sb, sc = ss[rows, alone], ss[rows, (alone + 1) % 3], ss[rows, (alone + 2) % 3]
                pab = a + (b - a) * (sa / (sa - sb))[:, None]
                pca = a + (c - a) * (sa / (sa - sc))[:, None]
                pieces += [np.stack([a, pab, pca], axis=1), np.stack([pab, b, c], axis=1), np.stack([pab, c, pca], axis=1)]
            todo = np.concatenate(pieces) if pieces else np.zeros((0, 3, 2))
        tris = np.concatenate(done) if done else np.zeros((0, 3, 2))
        e1, e2 = tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0]
        tris = tris[np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) > 1e-9]
    return tris


CRUMB = 1e-8          # m2: a piece smaller than this is lost in the rounding anyway. Anything bigger is kept,
                      # however small: the corner a kerb cuts off a cell is a hole in the road if it is dropped


def snap(v):
    """Whole numbers of 1/1024 m, which is what every point of the mesh is rounded to."""
    return np.round(np.asarray(v, dtype=np.float64) * GRAIN).astype(np.int64)


def triangulate(poly: Polygon):
    """Ear-clip one polygon. Returns (verts (k, 2) in plan, triangles (m, 3)), wound clockwise
    in plan (x east, n north), which is the front face for a surface seen from above in Godot.
    Each ring is started from its lowest point, so that the same shape is always cut into the
    same triangles however it was arrived at."""
    rings = []
    for ring in [poly.exterior] + list(poly.interiors):
        r = np.asarray(ring.coords)[:-1, :2]
        if len(r) >= 3:
            q = snap(r)
            first = int(np.lexsort((q[:, 1], q[:, 0]))[0])
            rings.append(np.roll(r, -first, axis=0))
    if not rings:
        return np.zeros((0, 2)), np.zeros((0, 3), dtype=np.int64)
    verts = np.concatenate(rings).astype(np.float64)
    ends = np.cumsum([len(r) for r in rings]).astype(np.uint32)
    idx = earcut.triangulate_float64(verts, ends).reshape(-1, 3).astype(np.int64)
    if len(idx) == 0:
        return verts, idx
    idx, area2 = _with_area(verts, _conform(verts, idx))
    whole = float(poly.area)
    if abs(0.5 * float(np.abs(area2).sum()) - whole) > 1e-7:
        # Ear-clipping gives up on a corner that is all but flat and leaves a sliver out, which
        # in the face of a kerb or of a wall is a slit. The slow way does not.
        again = _triangulate_slowly(poly, verts)
        if again is not None and abs(0.5 * float(np.abs(again[1]).sum()) - whole) < abs(0.5 * float(np.abs(area2).sum()) - whole):
            idx, area2 = again
    ccw = area2 > 0
    idx[ccw] = idx[ccw][:, ::-1]
    return verts, idx


def _conform(verts, idx):
    """Triangles with no point of the outline part-way along an edge of any of them.

    Ear-clipping joins two points of an outline straight through a third that lies in line
    with them, and hands the three back as a triangle with no area. On flat ground that
    matters to nobody. In the face of a kerb or of a wall the third point is at a height of
    its own, and the edge through it leaves a slit. So the triangle on the other side of
    such an edge is cut in two at the point, and the one with no area goes."""
    a, b, c = verts[idx[:, 0]], verts[idx[:, 1]], verts[idx[:, 2]]
    flat = np.abs((b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])) <= 1e-9
    if not flat.any():
        return idx
    tris = [tuple(int(v) for v in t) for t in idx]
    alive = [True] * len(tris)
    todo = [int(k) for k in np.nonzero(flat)[0]]

    def no_area(t):
        p, q, r = verts[t[0]], verts[t[1]], verts[t[2]]
        return abs((q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])) <= 1e-9

    turns = 0
    while todo and turns < 8 * len(verts) + 32:
        turns += 1
        k = todo.pop()
        if not alive[k]:
            continue
        t = tris[k]
        alive[k] = False
        # the point in the middle is the one opposite the longest side
        far = [float(np.hypot(*(verts[t[(i + 1) % 3]] - verts[t[(i + 2) % 3]]))) for i in range(3)]
        m = int(np.argmax(far))
        mid, e0, e1 = t[m], t[(m + 1) % 3], t[(m + 2) % 3]
        if min(float(np.hypot(*(verts[mid] - verts[e0]))), float(np.hypot(*(verts[mid] - verts[e1])))) <= 1e-9:
            continue                                   # two of its points are one point: nothing is part-way along anything
        for j, u in enumerate(tris):
            if j == k or not alive[j] or e0 not in u or e1 not in u:
                continue
            at = u.index(e0)
            if u[(at + 1) % 3] == e1:
                other = u[(at + 2) % 3]
                new = [(e0, mid, other), (mid, e1, other)]
            else:
                other = u[(at + 1) % 3]
                new = [(e1, mid, other), (mid, e0, other)]
            alive[j] = False
            for nt in new:
                tris.append(nt)
                alive.append(True)
                if no_area(nt):
                    todo.append(len(tris) - 1)
            break
    return np.array([t for t, ok in zip(tris, alive) if ok], dtype=np.int64).reshape(-1, 3)


def _with_area(verts, idx):
    a, b, c = verts[idx[:, 0]], verts[idx[:, 1]], verts[idx[:, 2]]
    area2 = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    keep = np.abs(area2) > 1e-9
    return idx[keep], area2[keep]


def _triangulate_slowly(poly: Polygon, verts: np.ndarray):
    """A polygon's triangles from the geometry library, which takes its time over the corners
    ear-clipping trips on, as (triangles by the numbers of verts, twice their areas); None if
    it has none to give. Its triangles use the polygon's own points and no others."""
    try:
        found = shapely.get_parts(shapely.constrained_delaunay_triangles(poly))
    except shapely.errors.GEOSException:
        return None
    if not len(found):
        return None
    number = {}
    for k, v in enumerate(verts):
        number.setdefault((float(v[0]), float(v[1])), k)
    idx = []
    for t in found:
        c = shapely.get_coordinates(t)[:3]
        try:
            idx.append([number[(float(q[0]), float(q[1]))] for q in c])
        except KeyError:
            return None
    return _with_area(verts, np.array(idx, dtype=np.int64))


def build_mesh(parts: list, fields, tile_rect: tuple):
    """The mesh of a tile's ground, of its water, or of the decks that cross it.

    parts must cover the tile and one cell more all round: the triangles beyond the tile are
    only there so that the shading along its edge comes out as the next tile's does.
    fields: what heights are measured from, by name: {"": the terrain, "a deck's name": that
    deck's surface}. A Terrain on its own stands for {"": it}.
    Returns (chunks, stats). A chunk is one square of RENDER_CELLS cells:
        pos    float32 (k, 3)   Godot frame: x east, y up, z south
        attr   int8 (k, 4)      the normal's x and z in 127ths, the kind of surface, 1 if it faces down
        index  uint32 (3 m)
        solid  [(cell east, cell north, surface, first triangle, triangles)] for collision,
               one for each square of SOLID_CELLS cells and each surface in it
    """
    if not isinstance(fields, dict):
        fields = {"": fields}

    def height(field: str, x, n):
        if field == "sea":
            return np.zeros(len(x))
        return fields[field].y(x, n)

    a0, a1, b0, b1 = cells_of(tile_rect)
    cells = (a0 - 1, a1 + 1, b0 - 1, b1 + 1)
    by_key = {p.key: p for p in parts if p.key}
    tri_xn, tri_kind, tri_cell, tri_part = [], [], [], []
    pieces_of = {}
    for number, part in enumerate(parts):
        for a, b, piece in split_cells(part.geom, cells):
            if part.key:
                pieces_of.setdefault(part.key, []).append(piece)
            if part.ghost:
                continue
            verts, idx = triangulate(piece)
            if len(idx) == 0:
                continue
            if part.under:
                idx = idx[:, ::-1]
            tri_xn.append(verts[idx])
            tri_kind.append(np.full(len(idx), KIND_ID[part.kind], dtype=np.int32))
            tri_part.append(np.full(len(idx), number, dtype=np.int32))
            tri_cell.append(np.tile(np.array([[a, b]], dtype=np.int32), (len(idx), 1)))
    if not tri_xn:
        return [], {"triangles": 0, "vertices": 0, "by_kind": {}}
    tri_xn = np.concatenate(tri_xn)
    tri_kind = np.concatenate(tri_kind)
    tri_cell = np.concatenate(tri_cell)
    tri_part = np.concatenate(tri_part)

    q = snap(tri_xn.reshape(-1, 2))                     # (3 m, 2) whole numbers of 1/1024 m
    flat = q / GRAIN
    part_v = np.repeat(tri_part, 3)
    kind_v = np.repeat(tri_kind, 3)
    y = np.zeros(len(flat))
    crisp = np.zeros(len(flat), dtype=bool)
    under = np.zeros(len(flat), dtype=bool)
    for number, part in enumerate(parts):
        sel = np.where(part_v == number)[0]
        if not len(sel):
            continue
        crisp[sel] = part.crisp
        under[sel] = part.under
        own = height(part.field, flat[sel, 0], flat[sel, 1]) + part.level
        base = by_key.get(part.toward) if part.toward else None
        touching = pieces_of.get(part.toward, []) if part.toward else []
        if base is not None and touching:
            tree = STRtree(touching)
            here = shapely.points(flat[sel, 0], flat[sel, 1])
            _i, dist = tree.query_nearest(here, return_distance=True, all_matches=False)
            if part.edge is None:
                t = np.clip((np.asarray(dist) - ON_LINE) / (part.run - 2.0 * ON_LINE), 0.0, 1.0)
            else:
                near = np.maximum(np.asarray(dist) - ON_LINE, 0.0)
                far = np.maximum(shapely.distance(here, part.edge) - ON_LINE, 0.0)
                t = np.where(near + far > 0.0, near / np.maximum(near + far, 1e-9), 0.5)
            there = height(base.field, flat[sel, 0], flat[sel, 1]) + base.level
            own = there + (own - there) * t
        y[sel] = own
    y = np.round(y * GRAIN) / GRAIN
    pos = np.stack([flat[:, 0], y, -flat[:, 1]], axis=1)      # Godot frame: x, y, z = -n

    # Normals: every corner of a triangle adds the triangle's own normal, weighted by the angle
    # it makes there, so the sum does not depend on how a flat shape was cut into triangles.
    # Points at the same place share a normal, except that a wall keeps its own.
    p3 = pos.reshape(-1, 3, 3)
    fn = np.cross(p3[:, 2] - p3[:, 0], p3[:, 1] - p3[:, 0])     # up-facing for clockwise-in-plan triangles
    fn /= np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-12)
    weight = np.zeros((len(p3), 3))
    for k in range(3):
        u = p3[:, (k + 1) % 3] - p3[:, k]
        v = p3[:, (k + 2) % 3] - p3[:, k]
        cos = np.einsum("ij,ij->i", u, v) / np.maximum(np.linalg.norm(u, axis=1) * np.linalg.norm(v, axis=1), 1e-12)
        weight[:, k] = np.arccos(np.clip(cos, -1.0, 1.0))
    place = ((q[:, 0] & 0xFFFFFFF) << 29) ^ ((q[:, 1] & 0xFFFFFFF) << 1) ^ crisp.astype(np.int64) \
        ^ (under.astype(np.int64) << 58)
    _u, inv = np.unique(place, return_inverse=True)
    acc = np.zeros((len(_u), 3))
    np.add.at(acc, inv, (fn[:, None, :] * weight[:, :, None]).reshape(-1, 3))
    acc /= np.maximum(np.linalg.norm(acc, axis=1, keepdims=True), 1e-12)
    normal = acc[inv]

    own = (tri_cell[:, 0] >= a0) & (tri_cell[:, 0] < a1) & (tri_cell[:, 1] >= b0) & (tri_cell[:, 1] < b1)
    surface_of_kind = np.array([SURFACES.index(KIND_SURFACE[k]) if k in KIND_SURFACE else -1 for k in KINDS])
    tri_surface = surface_of_kind[tri_kind]
    render = tri_cell // RENDER_CELLS
    solid = tri_cell // SOLID_CELLS
    chosen = np.where(own)[0]
    order = chosen[np.lexsort((tri_surface[chosen], solid[chosen, 1], solid[chosen, 0], render[chosen, 1], render[chosen, 0]))]
    chunks = []
    r_sorted = render[order]
    cuts = np.where(np.any(np.diff(r_sorted, axis=0) != 0, axis=1))[0] + 1
    for seg in np.split(order, cuts):
        if not len(seg):
            continue
        vsel = (seg[:, None] * 3 + np.arange(3)[None, :]).reshape(-1)
        qy = np.round(y[vsel] * GRAIN).astype(np.int64)
        vkey = np.stack([q[vsel, 0], q[vsel, 1], qy, kind_v[vsel].astype(np.int64) + 64 * under[vsel]], axis=1)
        _uniq, first, inverse = np.unique(vkey, axis=0, return_index=True, return_inverse=True)
        src = vsel[first]
        nrm = normal[src]
        attr = np.zeros((len(src), 4), dtype=np.int8)
        attr[:, 0] = np.clip(np.round(nrm[:, 0] * 127.0), -127, 127)
        attr[:, 1] = np.clip(np.round(nrm[:, 2] * 127.0), -127, 127)
        attr[:, 2] = kind_v[src]
        attr[:, 3] = nrm[:, 1] < 0.0
        groups = []
        s_sorted = np.concatenate([solid[seg], tri_surface[seg][:, None]], axis=1)
        s_cuts = np.concatenate([[0], np.where(np.any(np.diff(s_sorted, axis=0) != 0, axis=1))[0] + 1, [len(seg)]])
        for g0, g1 in zip(s_cuts[:-1], s_cuts[1:]):
            surface = int(s_sorted[g0, 2])
            if surface >= 0:
                groups.append((int(s_sorted[g0, 0]), int(s_sorted[g0, 1]), SURFACES[surface], int(g0), int(g1 - g0)))
        chunks.append({
            "cell": (int(render[seg[0], 0]), int(render[seg[0], 1])),
            "pos": pos[src].astype(np.float32),
            "attr": attr,
            "index": inverse.reshape(-1).astype(np.uint32),
            "solid": groups,
        })
    stats = {
        "triangles": int(own.sum()),
        "vertices": int(sum(len(c["pos"]) for c in chunks)),
        "by_kind": {k: int((tri_kind[own] == KIND_ID[k]).sum()) for k in KINDS if (tri_kind[own] == KIND_ID[k]).any()},
    }
    return chunks, stats


def edge_points(chunks: list, tile_rect: tuple) -> dict:
    """The points of a tile's mesh that lie on each of its four edges, for checking that the tile
    on the other side has exactly the same ones. Returns {"w"|"e"|"s"|"n": sorted int64 (k, 5)}:
    position in 1/1024 m (x, y, z), the normal's two numbers rolled into one, and the kind."""
    x0, n0, x1, n1 = tile_rect
    out = {}
    pos = np.concatenate([c["pos"] for c in chunks]) if chunks else np.zeros((0, 3), dtype=np.float32)
    attr = np.concatenate([c["attr"] for c in chunks]) if chunks else np.zeros((0, 4), dtype=np.int8)
    qp = np.round(pos.astype(np.float64) * GRAIN).astype(np.int64)
    rows = np.concatenate([qp, attr[:, :1].astype(np.int64) * 1000 + attr[:, 1:2].astype(np.int64),
                           attr[:, 2:3].astype(np.int64)], axis=1)
    for name, column, value in (("w", 0, x0), ("e", 0, x1), ("s", 2, -n0), ("n", 2, -n1)):
        sel = rows[rows[:, column] == int(round(value * GRAIN))]
        out[name] = np.unique(sel, axis=0)
    return out
