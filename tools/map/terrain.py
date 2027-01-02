"""The height of the ground: one grid of heights 8 m apart for the whole map.

The survey is turned into street-level ground a block at a time (lidar.street_ground),
smoothed, and read off at grid points that sit on whole multiples of 8 m of the British
National Grid. Every tile reads its heights from this one grid, so two tiles always agree
about the height of the ground where they meet.
"""
from __future__ import annotations

import math
from pathlib import Path

import numpy as np
import shapely
from shapely.geometry import box
from shapely.strtree import STRtree

import lidar as lidar_mod
from common import ORIGIN_E, ORIGIN_N

CELL = 8.0            # metres between grid points
SMOOTH = 3.5          # metres: the survey is smoothed by this much before it is read off
BLOCK = 1024.0        # metres: the survey is worked through in squares this size ...
BLOCK_MARGIN = 256.0  # ... each with this much more round it, so its edges come out right


class Terrain:
    """Ground height: flat triangles on an 8 m grid of smoothed street-level ground.

    Each cell of the grid is two triangles, split from its south-west corner to its north-east
    one, and the ground is exactly those triangles: the ground mesh is cut along the same
    lines (ground.split_cells) and so are the road markings (ground.slice_triangles), so that
    every mesh, marking and data file agrees to the millimetre. A smooth patch across each
    cell would read the same on gentle slopes, but on real ground a flat triangle of the mesh
    can sit centimetres off it, and paint laid 2 cm above the road ends up under it.

    grid[b - b0, a - a0] is the height, in metres above sea level, at easting 8 a, northing 8 b.
    """

    has_lidar = True
    base_elevation = 0.0

    def __init__(self, a0: int, b0: int, grid: np.ndarray):
        self.a0, self.b0 = int(a0), int(b0)
        self.grid = np.asarray(grid, dtype=np.float64)
        self.nb, self.na = self.grid.shape

    def y(self, x, n):
        x = np.asarray(x, dtype=np.float64)
        n = np.asarray(n, dtype=np.float64)
        fx = np.clip((x + ORIGIN_E) / CELL - self.a0, 0.0, self.na - 1 - 1e-9)
        fn = np.clip((n + ORIGIN_N) / CELL - self.b0, 0.0, self.nb - 1 - 1e-9)
        i = np.floor(fx).astype(int)
        j = np.floor(fn).astype(int)
        tx = fx - i
        tn = fn - j
        g = self.grid
        sw, se, nw, ne = g[j, i], g[j, i + 1], g[j + 1, i], g[j + 1, i + 1]
        return np.where(tx >= tn,
                        sw + tx * (se - sw) + tn * (ne - se),        # the triangle south-east of the split
                        sw + tn * (nw - sw) + tx * (ne - nw))        # the one north-west of it

    def y1(self, x: float, n: float) -> float:
        return float(self.y(np.array([x]), np.array([n]))[0])

    def window(self, x0: float, n0: float, x1: float, n1: float, pad: int = 1) -> "Terrain":
        """The part of the grid that covers a rectangle of the plan frame, with `pad` points to spare."""
        a_lo = max(self.a0, int(math.floor((x0 + ORIGIN_E) / CELL)) - pad)
        b_lo = max(self.b0, int(math.floor((n0 + ORIGIN_N) / CELL)) - pad)
        a_hi = min(self.a0 + self.na, int(math.ceil((x1 + ORIGIN_E) / CELL)) + pad + 1)
        b_hi = min(self.b0 + self.nb, int(math.ceil((n1 + ORIGIN_N) / CELL)) + pad + 1)
        return Terrain(a_lo, b_lo, self.grid[b_lo - self.b0:b_hi - self.b0, a_lo - self.a0:a_hi - self.a0].copy())

    def save(self, path: Path) -> None:
        np.savez_compressed(path, a0=self.a0, b0=self.b0, grid=self.grid.astype(np.float32))

    @staticmethod
    def load(path: Path) -> "Terrain":
        z = np.load(path)
        return Terrain(int(z["a0"]), int(z["b0"]), z["grid"])


class Sources:
    """What the ground is read against: streets and buildings, each found quickly for any rectangle."""

    def __init__(self, store, streets, footprints, carried=(), supports=()):
        """streets: a function from a rectangle (x0, n0, x1, n1) to the strips of road in it.
        carried: shapes over which the survey's ground is never believed, because what it saw
        there is water, or is held up by a structure: rivers and lakes, bridges, railways.
        supports: where the ground is held up to the end of a bridge (decks.Decks.supports):
        each a shape, points along the road in it and the road's height at each."""
        self.store = store
        self.streets = streets
        self.footprints = list(footprints)
        self.foot_tree = STRtree(self.footprints) if self.footprints else None
        self.carried = list(carried)
        self.carried_tree = STRtree(self.carried) if self.carried else None
        self.supports = list(supports)
        self.support_tree = STRtree([s["poly"] for s in self.supports]) if self.supports else None

    def held_up(self, rect, win):
        """The heights the ground is held to over a window of the survey, NaN elsewhere; None if there are none."""
        if self.support_tree is None:
            return None
        from scipy.spatial import cKDTree

        found = sorted(int(k) for k in self.support_tree.query(rect, predicate="intersects"))
        if not found:
            return None
        # a place under more than one of them takes the height of whichever has a reading nearest it
        out = np.full((win.H, win.W), np.nan)
        best = np.full((win.H, win.W), np.inf)
        for k in found:
            sup = self.supports[k]
            rows, cols = np.nonzero(win.rasterize([sup["poly"]]) > 0)
            if not len(rows):
                continue
            x = win.west + cols + 0.5 - ORIGIN_E
            n = win.north - rows - 0.5 - ORIGIN_N
            dist, near = cKDTree(sup["xy"]).query(np.stack([x, n], axis=1))
            nearer = dist < best[rows, cols]
            out[rows[nearer], cols[nearer]] = sup["p"][near[nearer]]
            best[rows[nearer], cols[nearer]] = dist[nearer]
        return out

    def buildings(self, rect):
        if self.foot_tree is None:
            return []
        return [self.footprints[int(k)] for k in self.foot_tree.query(rect)]

    def not_ground(self, rect):
        if self.carried_tree is None:
            return []
        return [self.carried[int(k)] for k in self.carried_tree.query(rect)]


def carried_shapes(waters, bridges, rails, edges, cuttings=()) -> list:
    """What Sources calls carried, from the map: water with a little of its banks, the mapped
    outline of each bridge, every track that is not in a tunnel, every road on a bridge, and
    the cutting of every road that was dropped for being below the ground (roads.cuttings)."""
    out = [g for g in shapely.buffer(np.array(list(waters), dtype=object), 2.0, quad_segs=2)] if len(waters) else []
    out += list(bridges)
    out += [line.buffer(4.0, quad_segs=2, cap_style="flat") for line, how in rails if how != "tunnel"]
    out += [e.line.buffer(max(e.width, 3.0) / 2.0 + 1.5, quad_segs=2, cap_style="flat")
            for e in edges if e.bridge and e.kind != "foot"]
    out += list(cuttings)
    return [g for g in out if not g.is_empty]


_SOURCES: Sources | None = None


def _block(job):
    """One square of the map: returns (a0, b0, heights at the grid points it owns, counts)."""
    from scipy import ndimage

    x0, n0, x1, n1 = job
    src = _SOURCES
    m = BLOCK_MARGIN
    rect = box(x0 - m, n0 - m, x1 + m, n1 + m)
    win = src.store.window(x0 - m, n0 - m, x1 + m, n1 + m)
    carried = src.not_ground(rect)
    leave_out = win.rasterize(carried) > 0 if carried else None
    ground, stats = lidar_mod.street_ground(win, src.streets(rect.bounds), src.buildings(rect), leave_out,
                                            pinned=src.held_up(rect, win))
    smooth = ndimage.gaussian_filter(ground, sigma=SMOOTH, mode="nearest")
    a0 = int(round((x0 + ORIGIN_E) / CELL))
    b0 = int(round((n0 + ORIGIN_N) / CELL))
    na = int(round((x1 - x0) / CELL))
    nb = int(round((n1 - n0) / CELL))
    east = (a0 + np.arange(na)) * CELL
    north = (b0 + np.arange(nb)) * CELL
    # raster cell centres: column c at easting west + c + 0.5, row r at northing north - r - 0.5
    cols = np.clip(east - win.west - 0.5, 0, win.W - 1)
    rows = np.clip(win.north - north - 0.5, 0, win.H - 1)
    cc, rr = np.meshgrid(cols, rows)
    heights = ndimage.map_coordinates(smooth, [rr, cc], order=1, mode="nearest")
    stats["coverage"] = round(win.coverage, 4)
    return a0, b0, heights.astype(np.float32), stats


def blocks_of(rect: tuple) -> list:
    """The squares that cover a rectangle of the plan frame, each (x0, n0, x1, n1). They sit on
    the same lines whatever the rectangle, so a later pass can redo some and keep the rest."""
    x0, n0, x1, n1 = rect
    e0 = math.floor((x0 + ORIGIN_E) / BLOCK)
    e1 = math.ceil((x1 + ORIGIN_E + CELL) / BLOCK)
    s0 = math.floor((n0 + ORIGIN_N) / BLOCK)
    s1 = math.ceil((n1 + ORIGIN_N + CELL) / BLOCK)
    return [(i * BLOCK - ORIGIN_E, j * BLOCK - ORIGIN_N, (i + 1) * BLOCK - ORIGIN_E, (j + 1) * BLOCK - ORIGIN_N)
            for j in range(s0, s1) for i in range(e0, e1)]


def build(sources: Sources, rect: tuple, workers: int = 4, log=None, first=None):
    """The grid for a rectangle of the plan frame (x0, n0, x1, n1). first: the same grid worked
    out before there were supports; only the squares that a support touches are done again."""
    global _SOURCES
    import multiprocessing

    jobs = blocks_of(rect)
    a_lo = min(int(round((j[0] + ORIGIN_E) / CELL)) for j in jobs)
    b_lo = min(int(round((j[1] + ORIGIN_N) / CELL)) for j in jobs)
    a_hi = max(int(round((j[2] + ORIGIN_E) / CELL)) for j in jobs)
    b_hi = max(int(round((j[3] + ORIGIN_N) / CELL)) for j in jobs)
    grid = np.zeros((b_hi - b_lo, a_hi - a_lo), dtype=np.float64)
    if first is not None:
        if (first.a0, first.b0, first.grid.shape) != (a_lo, b_lo, grid.shape):
            raise ValueError("the first ground does not cover the same squares")
        grid[:] = first.grid
        reach = 40.0          # how far a support changes the ground round it, smoothing and all
        jobs = [j for j in jobs if sources.support_tree is not None and len(sources.support_tree.query(
            box(j[0] - reach, j[1] - reach, j[2] + reach, j[3] + reach), predicate="intersects"))]
        if not jobs:
            return Terrain(a_lo, b_lo, grid), {"blocks": 0}
    _SOURCES = sources
    totals = {}
    done = 0
    try:
        if workers > 1 and len(jobs) > 1:
            with multiprocessing.get_context("fork").Pool(workers) as pool:
                results = pool.imap_unordered(_block, jobs)
                for a0, b0, heights, stats in results:
                    grid[b0 - b_lo:b0 - b_lo + heights.shape[0], a0 - a_lo:a0 - a_lo + heights.shape[1]] = heights
                    _add(totals, stats)
                    done += 1
                    if log and done % 20 == 0:
                        log("terrain: %d of %d blocks" % (done, len(jobs)))
        else:
            for job in jobs:
                a0, b0, heights, stats = _block(job)
                grid[b0 - b_lo:b0 - b_lo + heights.shape[0], a0 - a_lo:a0 - a_lo + heights.shape[1]] = heights
                _add(totals, stats)
    finally:
        _SOURCES = None
    totals["blocks"] = len(jobs)
    return Terrain(a_lo, b_lo, grid), totals


def _add(totals: dict, stats: dict) -> None:
    for key, value in stats.items():
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            continue
        if key in ("deepest_pit_filled_m", "highest_bump_levelled_m"):
            totals[key] = max(totals.get(key, 0.0), value)
        elif key in ("share_believed", "coverage"):
            totals.setdefault(key + "_sum", 0.0)
            totals[key + "_sum"] += value
        else:
            totals[key] = totals.get(key, 0) + value
