"""One tile of the map, built on its own and written to its own file.

Everything a tile needs comes from things that are the same whichever tile asks: the street
network, the terrain grid, the buildings with their heights. So the tiles can be built in any
order, a few at a time, and one can be rebuilt without touching its neighbours.

What is in a tile file (tilefile.py says how it is laid out):

  every tile
    heights    f32 (65, 65)    ground height at the 8 m grid points; [b, a] is b north, a east of
                               the tile's south-west corner. Near a bridge's end this is the
                               ground as it is held up to the bridge: a street or a stretch of
                               water that passes under there has a lower ground of its own,
                               which is in the ground's mesh and nowhere else
    heights_far f32 (65, 65)   only in a tile the river runs through: the same, with the river's
                               own level where the river is, for drawing the ground from far off
    far        bytes           128 x 128 RGB8 picture of the ground, 4 m a pixel, row 0 northmost:
                               what the ground looks like from too far away to be drawn in full
    b_*                        the buildings the tile owns (buildings.records)
    d_*                        only in a tile a bridge crosses: the decks, laid out as the ground
                               is below (d_pos, d_attr, d_index, d_chunks, d_solid)
    data       json            labels for the corner map; in a playable tile also parking slots
                               and the cordon's exits
  a playable tile as well
    g_pos      f32 (v, 3)      the ground's points, x y z in the world, all chunks end to end
    g_attr     i8 (v, 4)       normal x and z in 127ths, the kind of surface, 1 if it faces down
    g_index    u32 (3 t)       triangles, numbered within their chunk
    g_chunks   i32 (c, 6)      chunk: cell east, cell north (256 m squares counted from the grid's
                               zero), first point, points, first index, indices
    g_solid    i32 (s, 6)      what is solid: chunk, cell east, cell north (64 m squares), surface,
                               first triangle in the chunk, triangles
    w_pos, w_index             the water's surface, one mesh
    m_*                        road paint, with its height at every point (markings.Paint.arrays)
"""
from __future__ import annotations

import hashlib
import math
import time

import numpy as np
import shapely
from scipy.spatial import cKDTree
from shapely.geometry import box
from shapely.ops import unary_union
from shapely.strtree import STRtree

import buildings as buildings_mod
import decks as decks_mod
import ground as ground_mod
import markings as markings_mod
import places as places_mod
import tilefile
from common import ORIGIN_E, ORIGIN_N, TILE, tile_name, tile_rect
from terrain import CELL

FAR_PX = 128              # the far picture is this many pixels across
FAR_FROM = 512            # and is made by shrinking one of this many
VERSION = 1


class Context:
    """What every tile is built from."""

    def __init__(self, area, out_dir, terrain, net, look, ground_sources, stock, decks, boundary,
                 keep_clear, exits, labels, stone_tree=None, wet_tree=None, keep_out=()):
        self.area = area
        self.out_dir = out_dir
        self.terrain = terrain                # the terrain's own grid: the lower of the two grounds near a bridge's end
        self.ground = decks.ground(terrain)   # what things stand on
        decks.ground_fields(terrain)          # ... and as its mesh is built: made here, once, for every worker
        self.net = net
        self.look = look
        self.ground_sources = ground_sources
        self.stock = stock
        self.decks = decks
        self.boundary = boundary
        self.park_zone = boundary.buffer(-6.0)
        self.keep_clear = keep_clear          # [(x, n, radius)]
        self.keep_out = list(keep_out)        # outlines nothing is parked in: the closures
        self.exits = exits                    # {tile: [exit]}
        self.labels = labels                  # {tile: [label]}
        self.stone_tree = stone_tree
        self.wet_tree = wet_tree


CTX: Context | None = None


def heights_of(terrain, rect) -> np.ndarray:
    x0, n0, _x1, _n1 = rect
    a0 = int(round((x0 + ORIGIN_E) / CELL)) - terrain.a0
    b0 = int(round((n0 + ORIGIN_N) / CELL)) - terrain.b0
    n = int(round(TILE / CELL)) + 1
    return terrain.grid[b0:b0 + n, a0:a0 + n].astype(np.float32)


def far_picture(rect, parts, water_parts) -> bytes:
    """The ground as a small picture, in the colours the ground is drawn in."""
    from PIL import Image, ImageDraw

    x0, _n0, _x1, n1 = rect
    scale = FAR_FROM / TILE
    img = Image.new("RGB", (FAR_FROM, FAR_FROM), tuple(int(round(255 * c)) for c in ground_mod.KIND_COLOUR["pavement"]))
    for part in list(parts) + list(water_parts):
        if part.kind in ("kerb", "stone") or part.geom.is_empty:
            continue
        mask = Image.new("L", (FAR_FROM, FAR_FROM), 0)
        dr = ImageDraw.Draw(mask)
        for g in ground_mod._polys(part.geom):
            dr.polygon([((x - x0) * scale, (n1 - n) * scale) for x, n in g.exterior.coords], fill=255)
            for hole in g.interiors:
                dr.polygon([((x - x0) * scale, (n1 - n) * scale) for x, n in hole.coords], fill=0)
        colour = tuple(int(round(255 * c)) for c in ground_mod.KIND_COLOUR[part.kind])
        img.paste(colour, mask=mask)
    return img.resize((FAR_PX, FAR_PX), Image.BOX).tobytes()


def _edge_marks(chunks, rect) -> dict:
    """The mesh's points along each edge of the tile: where they are (in 1/1024 m), a fingerprint
    of that, and one of where they are together with how they are shaded and what they are made of."""
    out = {}
    for name, rows in ground_mod.edge_points(chunks, rect).items():
        where = np.unique(rows[:, :3], axis=0)
        out[name] = {"n": int(len(where)), "pts": where.astype(np.int32).tolist(),
                     "where": hashlib.sha1(np.ascontiguousarray(where).tobytes()).hexdigest(),
                     "all": hashlib.sha1(np.ascontiguousarray(rows).tobytes()).hexdigest()}
    return out


def _write_mesh(w, prefix: str, chunks) -> None:
    """A mesh made by ground.build_mesh, as the five sections the game reads it from."""
    table, solid = [], []
    v_at = i_at = 0
    for number, c in enumerate(chunks):
        table.append((c["cell"][0], c["cell"][1], v_at, len(c["pos"]), i_at, len(c["index"])))
        for cell_e, cell_n, surface, first, count in c["solid"]:
            solid.append((number, cell_e, cell_n, ground_mod.SURFACES.index(surface), first, count))
        v_at += len(c["pos"])
        i_at += len(c["index"])
    w.array(prefix + "pos", np.concatenate([c["pos"] for c in chunks]) if chunks else np.zeros((0, 3)), "f32")
    w.array(prefix + "attr", np.concatenate([c["attr"] for c in chunks]) if chunks else np.zeros((0, 4)), "i8")
    w.array(prefix + "index", np.concatenate([c["index"] for c in chunks]) if chunks else np.zeros(0), "u32")
    w.array(prefix + "chunks", np.array(table, dtype=np.int32).reshape(-1, 6), "i32")
    w.array(prefix + "solid", np.array(solid, dtype=np.int32).reshape(-1, 6), "i32")


def build_tile(tile) -> dict:
    """Builds one tile and writes its file. Returns what the build's report wants to know."""
    ctx = CTX
    t0 = time.time()
    i, j = tile
    rect = tile_rect(i, j)
    x0, n0, x1, n1 = rect
    play = ctx.area.is_play(i, j)
    terrain = ctx.terrain
    ground = ctx.ground
    surf = ctx.net.surfaces.window(rect)
    wide = (x0 - CELL, n0 - CELL, x1 + CELL, n1 + CELL)
    over = ctx.decks.near(wide)
    parts, water_parts = ground_mod.make_parts(wide if play else rect, surf, ctx.ground_sources,
                                               pits=ctx.decks.pits_near(wide),
                                               walls=ctx.decks.walls_near(wide) if play else None)
    stats = {"tile": [i, j], "play": play}

    w = tilefile.Writer({"v": VERSION, "i": i, "j": j, "play": play, "x0": x0, "z0": -n1, "size": TILE})
    heights = heights_of(ctx.decks.far_ground(terrain), rect)
    w.array("heights", heights, "f32")
    river = [r["wet"] for r in ctx.ground_sources.wet_near("river", box(*wide))]
    if river:
        east = x0 + np.arange(heights.shape[1]) * CELL
        north = n0 + np.arange(heights.shape[0]) * CELL
        ee, nn = np.meshgrid(east, north)
        wet = shapely.contains_xy(unary_union(river), ee.ravel(), nn.ravel()).reshape(heights.shape)
        if wet.any():
            w.array("heights_far", np.where(wet, ground_mod.RIVER_LEVEL, heights), "f32")
    w.blob("far", far_picture(rect, parts, water_parts))

    # ---- buildings ----------------------------------------------------------------------------
    stock = ctx.stock
    own = [k for k in stock.near(rect) if stock.owner[k] == (i, j)]
    pieces = buildings_mod.cut_units(stock, own, ctx.net.surfaces, ctx.decks)
    if own:
        b = np.array([stock.units[k].poly.bounds for k in own])
        reach = (b[:, 0].min() - 2.0, b[:, 1].min() - 2.0, b[:, 2].max() + 2.0, b[:, 3].max() + 2.0)
        for k in stock.near(reach):
            if k not in pieces:
                # a neighbour is only there to say which of this tile's walls are party walls
                pieces[k] = ground_mod._polys(stock.units[k].poly)
    rec = buildings_mod.records(stock, pieces, (i, j), ground, ctx.stone_tree, ctx.wet_tree)
    w.array("b_units", rec["units"], "f32")
    w.array("b_spans", rec["spans"], "i32")
    w.array("b_cells", rec["cells"], "i32")
    w.array("b_walls", rec["walls"], "f32")
    w.array("b_roof_xz", rec["roof_xz"], "f32")
    w.array("b_roof_tri", rec["roof_tri"], "u32")
    w.array("b_chunks", np.array(rec["chunks"], dtype=np.int32).reshape(-1, 4), "i32")
    stats["buildings"] = rec["stats"]

    # ---- the decks of the bridges that cross it -----------------------------------------------
    if over:
        d_parts = [part for d in over for part in decks_mod.parts(d, wide)]
        d_chunks, d_stats = ground_mod.build_mesh(d_parts, ctx.decks.fields(terrain, over), rect) if d_parts else ([], {})
        if d_chunks:
            _write_mesh(w, "d_", d_chunks)
            stats["decks"] = d_stats
            stats["deck_edges"] = _edge_marks(d_chunks, rect)

    data = {"labels": ctx.labels.get((i, j), [])}
    if play:
        # ---- ground ---------------------------------------------------------------------------
        chunks, g_stats = ground_mod.build_mesh(parts, ctx.decks.ground_fields(terrain), rect)
        _write_mesh(w, "g_", chunks)
        stats["ground"] = g_stats
        stats["edges"] = _edge_marks(chunks, rect)

        # ---- water ----------------------------------------------------------------------------
        w_pos, w_index = [], []
        at = 0
        if water_parts:
            w_chunks, _ws = ground_mod.build_mesh(water_parts, ground, rect)
            for c in w_chunks:
                w_pos.append(c["pos"])
                w_index.append(c["index"] + at)
                at += len(c["pos"])
        w.array("w_pos", np.concatenate(w_pos) if w_pos else np.zeros((0, 3)), "f32")
        w.array("w_index", np.concatenate(w_index) if w_index else np.zeros(0), "u32")
        stats["water_triangles"] = int(sum(len(k) for k in w_index) // 3)

        # ---- parking, paint -------------------------------------------------------------------
        reach = places_mod.PARK_REACH + 60.0
        clear = [c for c in ctx.keep_clear
                 if x0 - reach < c[0] < x1 + reach and n0 - reach < c[1] < n1 + reach]
        near = box(x0 - reach, n0 - reach, x1 + reach, n1 + reach)
        out = [g for g in ctx.keep_out if g.intersects(near)]
        slots, slot_rects = places_mod.make_parking(ctx.look, ground, rect, surf, ctx.park_zone, clear, out)
        paint, m_stats = markings_mod.build(ctx.look, rect, surf, ctx.decks.along(ground, over), slot_rects)
        for name, kind in (("line_pts", "f32"), ("line_n", "i32"), ("line_w", "f32"), ("line_c", "u8"),
                           ("tri_pts", "f32"), ("tri_c", "u8")):
            w.array("m_" + name, paint[name], kind)
        stats["markings"] = m_stats
        data["parking"] = slots
        data["exits"] = ctx.exits.get((i, j), [])
        stats["parking"] = len(slots)
        stats["exits"] = len(data["exits"])
    w.json("data", data)
    stats["bytes"] = w.save(ctx.out_dir / "tiles" / (tile_name(i, j) + ".tile"))
    stats["seconds"] = round(time.time() - t0, 2)
    return stats


NEAR_ENOUGH = 0.01        # two tiles whose points along a shared edge are this near each other leave nothing to see


def check_seams(area, results: dict, blocks=()) -> dict:
    """Two tiles that share an edge should have the same points along it, or there is a crack to
    see through. results: {tile: what build_tile returned}. An edge is the same on both sides,
    or near enough (every point of one within a centimetre of a point of the other), or cracked.
    blocks: the shapes where a bridge's end stands on a block of its own and there is no ground
    (decks.Decks.pits). Such a block can end along the edge of a tile, and then the ground has
    points along the edge on one side only: those are not a crack."""
    blocks = [b for b in blocks if not b.is_empty]
    block_tree = STRtree(blocks) if blocks else None

    def unexplained(pts, dist) -> float:
        """How far the worst point is from any point of the other side, leaving out the points
        that lie on the edge of a bridge's block."""
        far = np.where(dist > NEAR_ENOUGH)[0]
        if not len(far):
            return float(dist.max()) if len(dist) else 0.0
        if block_tree is None:
            return float(dist.max())
        here = shapely.points(pts[far, 0], -pts[far, 2])
        _k, d = block_tree.query_nearest(here, return_distance=True, all_matches=False, max_distance=0.01)
        on_block = np.zeros(len(far), dtype=bool)
        on_block[_k[0]] = True
        rest = dist.copy()
        rest[far[on_block]] = 0.0
        return float(rest.max())

    out = {}
    for key, what in (("edges", "ground"), ("deck_edges", "decks")):
        pairs = same = beside = 0
        near, cracked, shaded = [], [], []
        for (i, j), r in results.items():
            if key not in r:
                continue
            for other, mine, theirs in (((i + 1, j), "e", "w"), ((i, j + 1), "n", "s")):
                o = results.get(other)
                if o is None or key not in o:
                    continue
                a, b = r[key][mine], o[key][theirs]
                if not a["n"] and not b["n"]:
                    continue
                pairs += 1
                if a["where"] == b["where"]:
                    same += 1
                    if a["all"] != b["all"]:
                        shaded.append([[i, j], list(other)])
                    continue
                pa = np.array(a.get("pts") or [], dtype=np.float64).reshape(-1, 3) / ground_mod.GRAIN
                pb = np.array(b.get("pts") or [], dtype=np.float64).reshape(-1, 3) / ground_mod.GRAIN
                if a["n"] and b["n"] and (not len(pa) or not len(pb)):
                    worst = float("inf")            # one of the two was built in an earlier run
                else:
                    da = cKDTree(pb).query(pa)[0] if len(pb) else np.full(len(pa), np.inf)
                    db = cKDTree(pa).query(pb)[0] if len(pa) else np.full(len(pb), np.inf)
                    raw = max(float(da.max()) if len(da) else 0.0, float(db.max()) if len(db) else 0.0)
                    worst = max(unexplained(pa, da), unexplained(pb, db))
                    if raw > NEAR_ENOUGH >= worst:
                        beside += 1
                row = {"tiles": [[i, j], list(other)], "points": [a["n"], b["n"]],
                       "furthest_apart_m": round(worst, 4) if np.isfinite(worst) else None}
                (near if worst <= NEAR_ENOUGH else cracked).append(row)
        out[what] = {"edges_compared": pairs, "edges_the_same": same, "edges_near_enough": len(near),
                     "of_those_edges_along_a_bridges_block": beside,
                     "furthest_apart_of_those_m": max([r["furthest_apart_m"] for r in near], default=0.0),
                     "edges_with_a_crack": cracked,
                     "edges_shaded_or_surfaced_differently": len(shaded), "examples_of_those": shaded[:12]}
    return out


def slim(stats: dict) -> dict:
    """What build_tile returned, without the points along the edges: what is kept between runs."""
    out = dict(stats)
    for key in ("edges", "deck_edges"):
        if key in out:
            out[key] = {name: {k: v[k] for k in ("n", "where", "all")} for name, v in out[key].items()}
    return out
