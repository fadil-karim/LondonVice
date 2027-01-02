"""Buildings: footprints -> units with heights -> wall and roof meshes."""
from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np
import shapely
from shapely.geometry import Point, Polygon, box
from shapely.geometry.polygon import orient
from shapely.ops import unary_union
from shapely.strtree import STRtree

import ground as ground_mod
from common import ORIGIN_E, ORIGIN_N, TILE, hash01, tile_of

LEVEL_HEIGHT = 3.5          # metres per floor when only a floor count is known
DEFAULT_HEIGHT = 14.0       # last resort
ROOF_PERCENTILE = 75        # of the LiDAR surface inside the footprint: the main roof, not the plant on it
SURVEY_CAME_FIRST = 0.5     # a survey roof under this share of what the map states was flown before the building
STATED_AT_LEAST = 10.0      # ... if the map states at least this many metres
PIECE_UNDER_ANOTHER = 1.5   # a piece of a building the survey makes this many times the map's height
PIECE_UNDER_BY = 6.0        # ... and this many metres more, has another piece over it
COVERED = 0.6               # a unit with this share of it under parts that hang over it is kept under them
SOLID = 128.0               # buildings are solid in squares this size
PASSAGE_CLEARANCE = 4.5     # parts that start higher than this stay as bridges over the road

# sRGB wall colours
PALETTE = {
    "stock_brick": (0.585, 0.495, 0.365),
    "red_brick": (0.500, 0.275, 0.215),
    "portland": (0.790, 0.770, 0.705),
    "stucco": (0.850, 0.825, 0.760),
    "concrete": (0.610, 0.610, 0.590),
    "glass": (0.215, 0.265, 0.305),
}
WEIGHTS = [("stock_brick", 0.30), ("red_brick", 0.22), ("portland", 0.16), ("stucco", 0.16),
           ("concrete", 0.08), ("glass", 0.08)]


@dataclass
class Unit:
    key: str
    poly: Polygon
    height: float = 0.0
    min_height: float = 0.0
    levels: float | None = None
    tag_height: float | None = None
    source: str = ""
    material: str = ""
    kind: str = "yes"
    has_shop: bool = False
    place_key: str = ""
    is_part: bool = False
    base_y: float = 0.0
    bottom_y: float = 0.0
    lidar_height: float | None = None
    own_height: bool = False        # a part whose height the map states for the part itself
    in_parts: bool = False          # one piece of a building the map gives in parts
    survey_flat: bool = False       # the survey looked here and found nothing standing
    ceiling: float | None = None    # the underside of the parts that cover most of it from above


def _polys(g):
    return ground_mod._polys(g)


def make_units(buildings) -> list[Unit]:
    """Outlines, with building:part shapes used where they describe the building better."""
    outlines = [b for b in buildings if not b.is_part]
    parts = [b for b in buildings if b.is_part]
    used = set()
    units: list[Unit] = []
    part_pts = [p.poly.representative_point() for p in parts]
    tree = STRtree(part_pts) if parts else None
    for b in outlines:
        mine = []
        if tree is not None:
            for j in tree.query(b.poly, predicate="contains"):
                j = int(j)
                if j not in used and parts[j].poly.intersection(b.poly).area > 0.6 * parts[j].poly.area:
                    mine.append(j)
        if not mine:
            units.append(Unit(key=b.id, poly=b.poly, levels=b.levels, tag_height=b.height, min_height=b.min_height,
                              material=b.material, kind=b.kind, has_shop=b.has_shop, place_key=b.place_key))
            continue
        covered = []
        for j in mine:
            used.add(j)
            p = parts[j]
            covered.append(p.poly)
            units.append(Unit(key=p.id, poly=p.poly,
                              levels=p.levels if p.levels is not None else (b.levels if p.height is None else None),
                              tag_height=p.height if p.height is not None else (b.height if p.levels is None else None),
                              min_height=p.min_height, material=p.material or b.material, kind=b.kind,
                              has_shop=b.has_shop, place_key=b.place_key, is_part=True,
                              own_height=p.height is not None, in_parts=True))
        rest = b.poly.difference(unary_union(covered).buffer(0.05))
        for i, piece in enumerate(_polys(rest)):
            if piece.area >= 6.0 and not piece.buffer(-0.5).is_empty:
                units.append(Unit(key="%s_rest%d" % (b.id, i), poly=piece, levels=b.levels, tag_height=b.height,
                                  material=b.material, kind=b.kind, has_shop=b.has_shop, place_key="",
                                  in_parts=True))
    for j, p in enumerate(parts):
        if j not in used:
            units.append(Unit(key=p.id, poly=p.poly, levels=p.levels, tag_height=p.height, min_height=p.min_height,
                              material=p.material, kind=p.kind, has_shop=p.has_shop, place_key=p.place_key,
                              is_part=True, own_height=p.height is not None, in_parts=True))
    return units


class Floating:
    """The parts of buildings that start above the ground, found by place: what the survey
    sees in place of whatever is under them."""

    def __init__(self, units):
        self.units = [u for u in units if u.min_height > 0.0]
        self.tree = STRtree([u.poly for u in self.units]) if self.units else None

    def over(self, u: Unit) -> list:
        """The parts that are above this unit wherever they are over it."""
        if self.tree is None:
            return []
        out = []
        for j in sorted(int(j) for j in self.tree.query(u.poly, predicate="intersects")):
            v = self.units[j]
            if v is u or v.min_height <= u.min_height + 0.5:
                continue
            if u.tag_height is not None and v.min_height < u.tag_height - 1.0:
                continue                      # by the map's own word it starts inside this one, not over it
            out.append(v)
        return out


def lidar_heights(units, lidar, terrain, floating: Floating | None = None) -> None:
    """Roof height from the surface model, a robust percentile inside the footprint, above the
    ground the building will stand on. That is the game's own ground and not the terrain model
    under the footprint, which is a guess wherever a roof was in the way; measured from the
    game's ground the roof comes out at its real level. lidar: a window of the survey that
    holds every one of the units.

    The survey sees the topmost thing at a place, so where a part of a building hangs over a
    unit the unit is measured only where it is open to the sky; and one that is mostly covered
    can be no higher than what covers it (Unit.ceiling)."""
    from PIL import Image, ImageDraw

    h, w = lidar.dsm.shape
    for u in units:
        inner = u.poly.buffer(-1.0)
        target = inner if (not inner.is_empty and inner.area > 6.0) else u.poly
        above = floating.over(u) if floating is not None else []
        if above:
            cover = unary_union([v.poly for v in above])
            if cover.intersection(u.poly).area >= COVERED * u.poly.area:
                u.ceiling = min(v.min_height for v in above)
            target = target.difference(cover.buffer(1.0, quad_segs=2))
            if target.is_empty or target.area < 3.0:
                continue
        minx, minn, maxx, maxn = target.bounds
        c0 = max(0, int(lidar.col_of(minx)))
        c1 = min(w, int(lidar.col_of(maxx)) + 1)
        r0 = max(0, int(lidar.row_of(maxn)))
        r1 = min(h, int(lidar.row_of(minn)) + 1)
        if c1 <= c0 or r1 <= r0:
            continue
        img = Image.new("L", (c1 - c0, r1 - r0), 0)
        dr = ImageDraw.Draw(img)
        x0 = lidar.west - ORIGIN_E + c0
        n1 = lidar.north - ORIGIN_N - r0
        for g in _polys(target):
            dr.polygon([(x - x0, n1 - n) for x, n in g.exterior.coords], fill=1)
            for hole in g.interiors:
                dr.polygon([(x - x0, n1 - n) for x, n in hole.coords], fill=0)
        mask = np.asarray(img) > 0
        vals = lidar.dsm[r0:r1, c0:c1][mask]
        ok = ~np.isnan(vals)
        if ok.sum() < 3:
            continue
        top = float(np.percentile(vals[ok], ROOF_PERCENTILE))
        ext = np.asarray(max(_polys(u.poly), key=lambda g: g.area).exterior.coords)[:-1]
        base = float(np.mean(terrain.y(ext[:, 0], ext[:, 1]))) + ground_mod.KERB_H
        if top - base >= 2.5:
            u.lidar_height = top - base
        else:
            u.survey_flat = True


_SURVEY = None


def _survey_group(group):
    store, terrain, units, floating = _SURVEY
    mine = [units[k] for k in group]
    bounds = np.array([u.poly.bounds for u in mine])
    win = store.window(bounds[:, 0].min() - 2, bounds[:, 1].min() - 2, bounds[:, 2].max() + 2, bounds[:, 3].max() + 2)
    lidar_heights(mine, win, terrain, floating)
    return [(k, units[k].lidar_height, units[k].survey_flat, units[k].ceiling) for k in group]


def survey_heights(units, store, terrain, workers: int = 4) -> None:
    """lidar_heights for the whole map: the units are taken a tile's worth at a time, so that no
    more of the survey is open at once than a tile and the buildings that hang over its edge."""
    global _SURVEY
    import multiprocessing

    groups = {}
    for k, u in enumerate(units):
        c = u.poly.representative_point()
        groups.setdefault(tile_of(c.x, c.y), []).append(k)
    _SURVEY = (store, terrain, units, Floating(units))
    try:
        jobs = list(groups.values())
        if workers > 1 and len(jobs) > 1:
            with multiprocessing.get_context("fork").Pool(workers) as pool:
                for result in pool.imap_unordered(_survey_group, jobs, chunksize=4):
                    for k, h, flat, ceiling in result:
                        units[k].lidar_height, units[k].survey_flat, units[k].ceiling = h, flat, ceiling
        else:
            for job in jobs:
                _survey_group(job)
    finally:
        _SURVEY = None


def _map_knows_better(u: Unit) -> bool:
    """True where the map's height for a piece of a building is believed over the survey's.

    The survey sees only the topmost thing at a place. In a building the map gives piece by
    piece, a piece with another over it comes out as tall as that one: every floor of a tower
    mapped floor by floor, the pier under a bridge's tower, a bridge's roadway under its
    walkways. So a piece that starts above the ground keeps the two heights the map gives
    it, and a piece the survey makes far taller than the map does is taken to be under
    something."""
    if u.lidar_height is None or u.tag_height is None or not (2.0 < u.tag_height < 400.0):
        return False
    if u.own_height and u.min_height > 0.0:
        return True
    return u.in_parts and u.lidar_height > PIECE_UNDER_ANOTHER * u.tag_height \
        and u.lidar_height - u.tag_height >= PIECE_UNDER_BY


def assign_heights(units) -> dict:
    """Settle each unit's height from what is known of it: the survey (survey_heights, run
    first), a stated height, a count of floors, or the buildings round about."""
    counts = {"lidar": 0, "tag_height": 0, "levels": 0, "neighbourhood": 0, "built_since_the_survey": 0,
              "pieces_the_map_knows_better": 0, "left_over_with_nothing_there": 0, "kept_under_what_is_over_them": 0}
    known_xy, known_h = [], []
    pending = []
    for u in units:
        if u.in_parts and not u.is_part and u.survey_flat:
            # What is left of an outline once its parts are taken out of it, where the survey
            # found open ground: the outline was drawn round more than the building.
            u.height, u.source = 0.0, "nothing_there"
            counts["left_over_with_nothing_there"] += 1
            continue
        if _map_knows_better(u):
            u.lidar_height = None
            counts["pieces_the_map_knows_better"] += 1
        if u.lidar_height is not None:
            # The survey is a few years old. Where it found a building site, or the building
            # before this one, and the map states something far taller, the map is the newer.
            stated = u.tag_height if (u.tag_height is not None and 2.0 < u.tag_height < 400.0) else \
                (u.levels * LEVEL_HEIGHT if (u.levels is not None and u.levels >= 1) else None)
            if stated is not None and stated >= STATED_AT_LEAST and u.lidar_height < SURVEY_CAME_FIRST * stated:
                u.lidar_height = None
                counts["built_since_the_survey"] += 1
        if u.lidar_height is not None:
            u.height, u.source = u.lidar_height, "lidar"
        elif u.tag_height is not None and 2.0 < u.tag_height < 400.0:
            u.height, u.source = u.tag_height, "tag_height"
        elif u.levels is not None and u.levels >= 1:
            u.height, u.source = u.levels * LEVEL_HEIGHT, "levels"
        else:
            pending.append(u)
            continue
        c = u.poly.representative_point()
        known_xy.append((c.x, c.y))
        known_h.append(u.height)
        counts[u.source] += 1
    if pending:
        from scipy.spatial import cKDTree

        kd = cKDTree(np.array(known_xy)) if known_xy else None
        kh = np.array(known_h)
        for u in pending:
            c = u.poly.representative_point()
            h = DEFAULT_HEIGHT
            if kd is not None:
                near = kd.query_ball_point([c.x, c.y], 60.0)
                if len(near) >= 3:
                    h = float(np.median(np.minimum(kh[near], 40.0)))
            u.height, u.source = h, "neighbourhood"
            counts["neighbourhood"] += 1
    for u in units:
        if u.ceiling is not None and u.min_height <= 0.0 and u.height > u.ceiling:
            u.height = max(u.ceiling, 2.5)
            counts["kept_under_what_is_over_them"] += 1
        if u.min_height >= u.height:
            u.min_height = 0.0                # the two heights make no sense together: it stands on the ground
    return counts


class Stock:
    """Every building of the map as units with their heights, found quickly by place."""

    def __init__(self, units, foot_cuts=None):
        self.units = units
        self.tree = STRtree([u.poly for u in units]) if units else None
        self.owner = []
        for u in units:
            c = u.poly.representative_point()
            self.owner.append(tile_of(c.x, c.y))
        self.foot_cuts = list(foot_cuts or [])
        self.foot_tree = STRtree(self.foot_cuts) if self.foot_cuts else None

    def near(self, rect) -> list:
        if self.tree is None:
            return []
        return [int(k) for k in self.tree.query(box(*rect), predicate="intersects")]


OVER_WATER = 6.5            # walls of a building that stands in water go this far below its banks


def cut_units(stock: Stock, numbers, surfaces, decks=None) -> dict:
    """Keep buildings off everything at road level, with a small gap, and out from under the
    bridges. Returns {unit number: [its pieces]}. Each building is cut against shapes worked
    out for the whole map, so it comes out the same whichever tile asks."""
    out = {}
    for k in numbers:
        u = stock.units[k]
        if u.height <= 0.0:
            out[k] = []                       # nothing stands there
            continue
        poly = u.poly
        if u.min_height < PASSAGE_CLEARANCE:
            inside = surfaces.kept_clear_of_roads(poly)
            if not inside:
                poly = Polygon()
            elif not any(g.contains(poly) for g in inside):
                poly = unary_union([poly.intersection(g) for g in inside])
            if not poly.is_empty and stock.foot_tree is not None:
                cuts = [stock.foot_cuts[int(j)] for j in stock.foot_tree.query(poly, predicate="intersects")]
                if cuts:
                    poly = poly.difference(unary_union(cuts))
        if decks is not None and not poly.is_empty:
            poly = decks.clear_of(k, poly)
        pieces = []
        for p in _polys(poly):
            if p.area < 4.0 or p.buffer(-0.35).is_empty:
                continue
            p = p.simplify(0.05, preserve_topology=True)
            if not p.is_empty and p.geom_type == "Polygon":
                pieces.append(orient(p, 1.0))
        out[k] = pieces
    return out


def choose_material(u: Unit, near_stone: bool) -> str:
    m = u.material
    if "glass" in m or "metal" in m or "steel" in m:
        return "glass"
    if "brick" in m:
        return "red_brick" if ("red" in m or hash01(u.key, "b") < 0.4) else "stock_brick"
    if "stone" in m or "limestone" in m or "sandstone" in m or "marble" in m:
        return "portland"
    if "concrete" in m:
        return "concrete"
    if "plaster" in m or "stucco" in m or "render" in m:
        return "stucco"
    if near_stone:
        return "portland"
    r = hash01(u.key, "m")
    if u.height > 40.0:
        return "glass" if r < 0.6 else "concrete"
    acc = 0.0
    for name, wgt in WEIGHTS:
        acc += wgt
        if r < acc:
            return name
    return "stock_brick"


UNIT_FIELDS = 16     # floats in a unit's row of the table, see records()


def records(stock: Stock, pieces: dict, tile: tuple, terrain, stone_tree=None, wet_tree=None) -> dict:
    """The buildings a tile owns, as tables the game turns into walls and roofs when it loads the
    tile. pieces: cut_units() for every unit near the tile; those of other tiles are only there
    to say which walls are party walls.

    units   float32 (u, 16): base y, bottom y, top y, width of a bay, height, ground floor height,
            floor height, seed, style (0 plain, 0.5 shop front, 1 glass), wall r g b, roof r g b,
            1 if the unit starts above the ground and so has an underside
    spans   int32 (u, 6): first wall, walls, first roof point, roof points, first roof triangle, triangles
    cells   int32 (u, 2): which 128 m square the unit is solid in, counted from the grid's zero
    walls   float32 (w, 7): ax, az, bx, bz (world), u at a, u at b, kind (0 windows, 1 blank)
    roof_xz float32 (p, 2) and roof_tri uint32 (t, 3), numbered within the unit
    stone_tree: streets whose buildings are faced in pale stone. wet_tree: deep water.
    """
    all_polys, all_owner = [], []
    for k, ps in pieces.items():
        for p in ps:
            all_polys.append(p)
            all_owner.append(k)
    tree = STRtree(all_polys) if all_polys else None
    rows, spans, cells, walls, roof_xz, roof_tri, outlines = [], [], [], [], [], [], []
    n_walls = n_roof_pts = n_roof_tris = 0
    mine = sorted(k for k in pieces if stock.owner[k] == tile)
    entries = []
    for k in mine:
        for number, poly in enumerate(pieces[k]):
            c = poly.representative_point()
            cell = (int(math.floor((c.x + ORIGIN_E) / SOLID)), int(math.floor((c.y + ORIGIN_N) / SOLID)))
            render = (int(math.floor((c.x + ORIGIN_E) / (TILE / 2))), int(math.floor((c.y + ORIGIN_N) / (TILE / 2))))
            entries.append((render, cell, k, number, poly))
    entries.sort(key=lambda e: (e[0], e[1], e[2], e[3]))
    render_ranges = []
    for render, cell, k, number, poly in entries:
        u = stock.units[k]
        key = u.key if number == 0 else "%s_%d" % (u.key, number)
        seed = hash01(key, "seed")
        near_stone = False
        if stone_tree is not None:
            _i, dist = stone_tree.query_nearest(poly, return_distance=True, all_matches=False)
            near_stone = len(dist) > 0 and float(dist[0]) < 16.0
        probe = Unit(**{**u.__dict__})
        probe.key = key
        mat = choose_material(probe, near_stone)
        jitter = 0.90 + 0.20 * hash01(key, "j")
        tint = np.array([1.0 + 0.04 * (hash01(key, "r") - 0.5), 1.0, 1.0 + 0.05 * (hash01(key, "bl") - 0.5)])
        wall_rgb = np.clip(np.array(PALETTE[mat]) * jitter * tint, 0.0, 1.0)
        if mat == "glass":
            style = 1.0
            bay = 1.5 + 0.3 * round(hash01(key, "bay") * 2)
        else:
            shop = u.has_shop or hash01(key, "shop") < 0.6
            style = 0.5 if shop else 0.0
            bay = 2.6 + 1.4 * hash01(key, "bay")
        height = max(u.height - u.min_height, 2.5)
        gf = 4.2 if style == 0.5 else (4.6 if style == 1.0 else 3.5)
        if u.min_height > 0.0:
            gf = 0.0
        if height < gf + 0.9 + 2.4:
            gf = max(2.4, height - 0.9) if u.min_height <= 0.0 else 0.0
            fh = 3.2
        else:
            n_up = max(1, round((height - gf - 0.9) / 3.3))
            fh = (height - gf - 0.9) / n_up
        roof_v = 0.24 + 0.14 * hash01(key, "roof")
        if hash01(key, "gravel") < 0.2:
            roof_v += 0.16

        ext = np.asarray(poly.exterior.coords)[:, :2]
        ty = terrain.y(ext[:, 0], ext[:, 1])
        base_y = float(np.mean(ty)) + ground_mod.KERB_H
        bottom_y = float(np.min(ty)) - 1.0
        if wet_tree is not None and len(wet_tree.query(poly, predicate="intersects")):
            bottom_y = float(np.min(ty)) - OVER_WATER       # a pier, a boat: down to the bed
        y_low = base_y + u.min_height if u.min_height > 0.0 else bottom_y
        y_top = base_y + u.height

        first_wall = n_walls
        run_no = 0
        for ring in [poly.exterior] + list(poly.interiors):
            c2 = np.asarray(ring.coords)[:, :2]
            d = c2[1:] - c2[:-1]
            ln = np.hypot(d[:, 0], d[:, 1])
            idx = np.where(ln > 1e-6)[0]
            n = len(idx)
            if n == 0:
                continue
            p0, p1 = c2[:-1][idx], c2[1:][idx]
            dd = d[idx] / ln[idx][:, None]
            lens = ln[idx]
            # party walls: an edge whose outside is inside another building gets no windows
            mid = (p0 + p1) * 0.5 + np.stack([dd[:, 1], -dd[:, 0]], axis=1) * 0.5
            is_blank = np.zeros(n, dtype=bool)
            if tree is not None:
                hit = tree.query(shapely.points(mid[:, 0], mid[:, 1]), predicate="within")
                for e_i, p_i in zip(hit[0], hit[1]):
                    if all_polys[int(p_i)] is not poly:
                        is_blank[int(e_i)] = True
            # break the ring into runs at corners sharper than 30 degrees
            prev = np.roll(dd, 1, axis=0)
            turn = np.arctan2(dd[:, 0] * prev[:, 1] - dd[:, 1] * prev[:, 0], (dd * prev).sum(axis=1))
            brk = np.abs(turn) > math.radians(30.0)       # brk[i]: corner at the start of edge i
            start = int(np.argmax(brk)) if brk.any() else 0
            order = [(start + i) % n for i in range(n)]
            runs, cur = [], []
            for i in order:
                if cur and brk[i]:
                    runs.append(cur)
                    cur = []
                cur.append(i)
            if cur:
                runs.append(cur)
            for run in runs:
                run_no += 1
                total = float(lens[run].sum())
                n_bays = max(1, int(round(total / bay)))
                scale = (n_bays * bay) / total if total > 1e-6 else 1.0
                windows = total >= 1.3
                along = 0.0
                u_off = run_no * 64.0 * bay
                for i in run:
                    length = float(lens[i])
                    kind = 0.0 if (windows and not is_blank[i]) else 1.0
                    walls.append((p0[i][0], -p0[i][1], p1[i][0], -p1[i][1],
                                  u_off + along * scale, u_off + (along + length) * scale, kind))
                    along += length
                    n_walls += 1

        verts, tris = ground_mod.triangulate(poly)
        roof_xz.append(np.stack([verts[:, 0], -verts[:, 1]], axis=1))
        roof_tri.append(tris)
        rows.append((base_y, y_low, y_top, bay, height, gf, fh, seed, style, wall_rgb[0], wall_rgb[1], wall_rgb[2],
                     roof_v, roof_v, roof_v * 1.04, 1.0 if u.min_height > 0.0 else 0.0))
        spans.append((first_wall, n_walls - first_wall, n_roof_pts, len(verts), n_roof_tris, len(tris)))
        cells.append(cell)
        outlines.append((poly, u.height))
        if not render_ranges or render_ranges[-1][0] != render:
            render_ranges.append([render, len(rows) - 1, 0])
        render_ranges[-1][2] += 1
        n_roof_pts += len(verts)
        n_roof_tris += len(tris)
    return {
        "units": np.array(rows, dtype=np.float32).reshape(-1, UNIT_FIELDS),
        "spans": np.array(spans, dtype=np.int32).reshape(-1, 6),
        "cells": np.array(cells, dtype=np.int32).reshape(-1, 2),
        "walls": np.array(walls, dtype=np.float32).reshape(-1, 7),
        "roof_xz": (np.concatenate(roof_xz) if roof_xz else np.zeros((0, 2))).astype(np.float32),
        "roof_tri": (np.concatenate(roof_tri) if roof_tri else np.zeros((0, 3))).astype(np.uint32),
        "chunks": [(r[0][0], r[0][1], r[1], r[2]) for r in render_ranges],
        "outlines": outlines,
        "stats": {"units": len(rows), "wall_triangles": 2 * n_walls, "roof_triangles": n_roof_tris},
    }
