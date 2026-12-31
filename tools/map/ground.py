"""Terrain height, ground surface layers and the draped ground mesh."""
from __future__ import annotations

import math

import mapbox_earcut as earcut
import numpy as np
import shapely
from shapely.geometry import Polygon, box
from shapely.ops import unary_union
from shapely.strtree import STRtree

from common import RECT_X, RECT_NN

CELL = 8.0            # ground is cut on this grid so it follows the terrain
CHUNK_CELLS = 8       # 8 x 8 cells = 64 m chunks
KERB_H = 0.125
KERB_RUN = 0.18       # horizontal run of the chamfered kerb face

KINDS = ["road", "paving", "kerb", "pavement", "plaza", "grass"]
KIND_ID = {k: i for i, k in enumerate(KINDS)}
KIND_LEVEL = {"road": 0.0, "paving": 0.0, "kerb": None, "pavement": 1.0, "plaza": 1.0, "grass": 1.0}
KIND_SURFACE = {"road": "road", "paving": "pavement", "kerb": "pavement", "pavement": "pavement",
                "plaza": "pavement", "grass": "grass"}
# sRGB base colours, the shader adds grain, slab joints and wet gloss
KIND_COLOUR = {
    "road": (0.215, 0.220, 0.232),
    "paving": (0.505, 0.490, 0.465),
    "kerb": (0.640, 0.640, 0.625),
    "pavement": (0.575, 0.570, 0.555),
    "plaza": (0.630, 0.610, 0.575),
    "grass": (0.330, 0.455, 0.250),
}

NX = int(math.ceil((RECT_X[1] - RECT_X[0]) / CELL))     # 133
NZ = int(math.ceil((RECT_NN[1] - RECT_NN[0]) / CELL))   # 125


class Terrain:
    """Ground height: flat triangles on an 8 m grid of smoothed LiDAR terrain (or flat without LiDAR).

    Each cell of the grid is two triangles, split from its south-west corner to its north-east
    one, and the ground is exactly those triangles: the ground mesh is cut along the same
    lines (split_cells) and so are the road markings (slice_triangles), so that every mesh,
    marking and data file agrees to the millimetre. A smooth patch across each cell would
    read the same on gentle made-up slopes, but on real ground a flat triangle of the mesh
    can sit centimetres off it, and paint laid 2 cm above the road ends up under it.
    """

    def __init__(self, lidar=None, sigma: float = 3.5, ground=None):
        """ground: the street-level ground on the LiDAR grid (lidar.street_ground), used in
        place of the terrain model as it comes."""
        self.has_lidar = lidar is not None
        self.grid = np.zeros((NZ + 1, NX + 1), dtype=np.float64)   # [j north-up index, i]
        self.base_elevation = 0.0
        if lidar is not None:
            from scipy import ndimage
            import lidar as lidar_mod

            dtm = ground if ground is not None else lidar_mod.fill_nan_nearest(lidar.dtm.astype(np.float64))
            smooth = ndimage.gaussian_filter(dtm, sigma=sigma, mode="nearest")
            self.base_elevation = float(math.floor(float(smooth.min())))
            h, w = smooth.shape
            xs = RECT_X[0] + np.arange(NX + 1) * CELL
            ns = RECT_NN[0] + np.arange(NZ + 1) * CELL
            # raster cell centres: col c at x = RECT_X[0] + c + 0.5; row r at n = RECT_NN[1] - r - 0.5
            cols = np.clip(xs - RECT_X[0] - 0.5, 0, w - 1)
            rows = np.clip(RECT_NN[1] - ns - 0.5, 0, h - 1)
            cc, rr = np.meshgrid(cols, rows)
            self.grid = ndimage.map_coordinates(smooth, [rr, cc], order=1, mode="nearest") - self.base_elevation

    def y(self, x, n):
        x = np.asarray(x, dtype=np.float64)
        n = np.asarray(n, dtype=np.float64)
        fx = np.clip((x - RECT_X[0]) / CELL, 0.0, NX - 1e-9)
        fn = np.clip((n - RECT_NN[0]) / CELL, 0.0, NZ - 1e-9)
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


def _polys(g):
    if g is None or g.is_empty:
        return []
    if g.geom_type == "Polygon":
        return [g]
    return [p for p in getattr(g, "geoms", []) if p.geom_type == "Polygon" and not p.is_empty]


def drop_small_holes(g, min_area: float):
    out = []
    for p in _polys(g):
        holes = [h for h in p.interiors if Polygon(h).area >= min_area]
        out.append(Polygon(p.exterior, holes))
    return unary_union(out) if out else Polygon()


def make_layers(low, road, greens, plazas):
    """Split the map rectangle into non-overlapping surface kinds."""
    rect = box(RECT_X[0], RECT_NN[0], RECT_X[1], RECT_NN[1])
    low = low.intersection(rect)
    road = road.intersection(low)
    lowb = low.buffer(KERB_RUN, join_style="mitre", mitre_limit=2.0).intersection(rect)
    kerb = lowb.difference(low)
    high = rect.difference(lowb)
    grass = unary_union(greens).intersection(high) if greens else Polygon()
    plaza = unary_union(plazas).intersection(high).difference(grass) if plazas else Polygon()
    special = unary_union([g for g in (grass, plaza) if not g.is_empty]) if (not grass.is_empty or not plaza.is_empty) else None
    pavement = high.difference(special) if special is not None else high
    return {
        "road": road,
        "paving": low.difference(road),
        "kerb": kerb,
        "pavement": pavement,
        "plaza": plaza,
        "grass": grass,
    }


def split_cells(geom, halves: bool = True):
    """Cut a geometry on the 8 m grid, and each cell along the terrain's split from its south-west
    corner to its north-east one, so that every piece lies in one flat triangle of the ground.
    Returns [(ix, iz, polygon)], iz counted from the south. halves=False leaves cells whole,
    which is all that flat ground needs."""
    out = []

    def keep(g, i0, j0):
        for p in _polys(g):
            if p.area > 1e-5:
                out.append((i0, j0, p))

    def rec(g, i0, i1, j0, j1):
        if g.is_empty:
            return
        if i1 - i0 == 1 and j1 - j0 == 1:
            if not halves:
                keep(g, i0, j0)
                return
            xa, xb = RECT_X[0] + i0 * CELL, RECT_X[0] + i1 * CELL
            na, nb = RECT_NN[0] + j0 * CELL, RECT_NN[0] + j1 * CELL
            for p in _polys(g):
                c = np.asarray(p.exterior.coords)[:, :2]
                side = (c[:, 0] - xa) - (c[:, 1] - na)             # above zero: south-east of the split
                if side.min() >= -1e-9 or side.max() <= 1e-9:
                    keep(p, i0, j0)
                else:
                    keep(p.intersection(Polygon([(xa, na), (xb, na), (xb, nb)])), i0, j0)
                    keep(p.intersection(Polygon([(xa, na), (xb, nb), (xa, nb)])), i0, j0)
            return
        if i1 - i0 >= j1 - j0:
            mid = (i0 + i1) // 2
            xm = RECT_X[0] + mid * CELL
            xa, xb = RECT_X[0] + i0 * CELL, RECT_X[0] + i1 * CELL
            na, nb = RECT_NN[0] + j0 * CELL, RECT_NN[0] + j1 * CELL
            rec(g.intersection(box(xa, na, xm, nb)), i0, mid, j0, j1)
            rec(g.intersection(box(xm, na, xb, nb)), mid, i1, j0, j1)
        else:
            mid = (j0 + j1) // 2
            nm = RECT_NN[0] + mid * CELL
            xa, xb = RECT_X[0] + i0 * CELL, RECT_X[0] + i1 * CELL
            na, nb = RECT_NN[0] + j0 * CELL, RECT_NN[0] + j1 * CELL
            rec(g.intersection(box(xa, na, xb, nm)), i0, i1, j0, mid)
            rec(g.intersection(box(xa, nm, xb, nb)), i0, i1, mid, j1)

    rec(geom, 0, NX, 0, NZ)
    return out


# Where the ground changes from one flat triangle to the next: three families of lines, CELL apart.
CREASES = (
    (np.array([1.0, 0.0]), RECT_X[0]),                           # lines of constant x
    (np.array([0.0, 1.0]), RECT_NN[0]),                          # lines of constant n
    (np.array([1.0, -1.0]), RECT_X[0] - RECT_NN[0]),             # the split in each cell: x - n constant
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
                above = ss > 0
                alone_above = above.sum(axis=1) == 1
                k = np.where(alone_above, np.argmax(above, axis=1), np.argmax(~above, axis=1))
                rows = np.arange(len(tt))
                a, b, c = tt[rows, k], tt[rows, (k + 1) % 3], tt[rows, (k + 2) % 3]
                sa, sb, sc = ss[rows, k], ss[rows, (k + 1) % 3], ss[rows, (k + 2) % 3]
                p = a + (b - a) * (sa / (sa - sb))[:, None]
                q = a + (c - a) * (sa / (sa - sc))[:, None]
                pieces += [np.stack([a, p, q], axis=1), np.stack([p, b, c], axis=1), np.stack([p, c, q], axis=1)]
            todo = np.concatenate(pieces)
            area2 = (todo[:, 1, 0] - todo[:, 0, 0]) * (todo[:, 2, 1] - todo[:, 0, 1]) \
                - (todo[:, 1, 1] - todo[:, 0, 1]) * (todo[:, 2, 0] - todo[:, 0, 0])
            todo = todo[np.abs(area2) > 1e-10]
        tris = np.concatenate(done) if done else tris
    return tris


def triangulate(poly: Polygon):
    """Polygon with holes -> (verts (k,2) float64, tris (m,3) int). Triangles are clockwise in plan
    (x east, n north), which is the front face for a surface seen from above in Godot."""
    rings = [np.asarray(poly.exterior.coords)[:-1, :2]]
    rings += [np.asarray(h.coords)[:-1, :2] for h in poly.interiors]
    rings = [r for r in rings if len(r) >= 3]
    if not rings:
        return np.zeros((0, 2)), np.zeros((0, 3), dtype=np.int64)
    verts = np.concatenate(rings).astype(np.float64)
    ends = np.cumsum([len(r) for r in rings]).astype(np.uint32)
    idx = earcut.triangulate_float64(verts, ends).reshape(-1, 3).astype(np.int64)
    if len(idx) == 0:
        return verts, idx
    a, b, c = verts[idx[:, 0]], verts[idx[:, 1]], verts[idx[:, 2]]
    area2 = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    keep = np.abs(area2) > 1e-9
    idx = idx[keep]
    area2 = area2[keep]
    ccw = area2 > 0
    idx[ccw] = idx[ccw][:, ::-1]
    return verts, idx


def build_mesh(layers: dict, terrain: Terrain, low):
    """Returns per-chunk render arrays and per-chunk/per-surface collision triangles."""
    tri_xn = []      # (m, 3, 2)
    tri_kind = []
    tri_cell = []    # (m, 2) ix, iz
    low_pieces = []
    for kind in KINDS:
        geom = layers.get(kind)
        if geom is None or geom.is_empty:
            continue
        for ix, iz, piece in split_cells(geom, halves=terrain.has_lidar):
            verts, idx = triangulate(piece)
            if len(idx) == 0:
                continue
            tri_xn.append(verts[idx])
            tri_kind.append(np.full(len(idx), KIND_ID[kind], dtype=np.int32))
            tri_cell.append(np.tile(np.array([[ix, iz]], dtype=np.int32), (len(idx), 1)))
            if kind in ("road", "paving"):
                low_pieces.append(piece)
    tri_xn = np.concatenate(tri_xn)
    tri_kind = np.concatenate(tri_kind)
    tri_cell = np.concatenate(tri_cell)

    flat = tri_xn.reshape(-1, 2)
    kind_v = np.repeat(tri_kind, 3)
    level = np.zeros(len(flat))
    for kind in KINDS:
        lv = KIND_LEVEL[kind]
        if lv is not None:
            level[kind_v == KIND_ID[kind]] = lv
    kerb_sel = np.where(kind_v == KIND_ID["kerb"])[0]
    if len(kerb_sel) and low_pieces:
        tree = STRtree(low_pieces)
        pts = shapely.points(flat[kerb_sel, 0], flat[kerb_sel, 1])
        _i, dist = tree.query_nearest(pts, return_distance=True, all_matches=False)
        level[kerb_sel] = np.clip(np.asarray(dist) / KERB_RUN, 0.0, 1.0)
    y = terrain.y(flat[:, 0], flat[:, 1]) + level * KERB_H

    pos = np.stack([flat[:, 0], y, -flat[:, 1]], axis=1)      # Godot frame: x, y, z = -n
    # smooth normals over vertices welded by plan position (millimetre grid)
    key = (np.round(flat[:, 0] * 1000).astype(np.int64) << 32) ^ (np.round(flat[:, 1] * 1000).astype(np.int64) & 0xFFFFFFFF)
    _u, inv = np.unique(key, return_inverse=True)
    p3 = pos.reshape(-1, 3, 3)
    fn = np.cross(p3[:, 2] - p3[:, 0], p3[:, 1] - p3[:, 0])     # up-facing for clockwise-in-plan triangles
    acc = np.zeros((len(_u), 3))
    np.add.at(acc, inv, np.repeat(fn, 3, axis=0))
    ln = np.linalg.norm(acc, axis=1, keepdims=True)
    ln[ln < 1e-12] = 1.0
    normal = (acc / ln)[inv]

    chunks = {}
    chunk_of_tri = tri_cell // CHUNK_CELLS
    order = np.lexsort((chunk_of_tri[:, 1], chunk_of_tri[:, 0]))
    cx_s = chunk_of_tri[order]
    bounds = np.where(np.any(np.diff(cx_s, axis=0) != 0, axis=1))[0] + 1
    for seg in np.split(order, bounds):
        cx, cz = int(chunk_of_tri[seg[0], 0]), int(chunk_of_tri[seg[0], 1])
        vsel = (seg[:, None] * 3 + np.arange(3)[None, :]).reshape(-1)
        vkey = key[vsel] * 8 + kind_v[vsel]
        uniq, first, inverse = np.unique(vkey, return_index=True, return_inverse=True)
        src = vsel[first]
        k = kind_v[src]
        colours = np.array([KIND_COLOUR[KINDS[i]] for i in range(len(KINDS))])[k]
        render = {
            "pos": pos[src].astype(np.float32),
            "normal": normal[src].astype(np.float32),
            "uv": np.stack([k.astype(np.float32), np.zeros(len(k), dtype=np.float32)], axis=1),
            "colour": np.concatenate([colours, np.ones((len(k), 1))], axis=1).astype(np.float32),
            "index": inverse.astype(np.uint32),
        }
        coll = {}
        tk = tri_kind[seg]
        for surface in ("road", "pavement", "grass"):
            ids = [KIND_ID[kd] for kd in KINDS if KIND_SURFACE[kd] == surface]
            m = np.isin(tk, ids)
            if m.any():
                coll[surface] = p3[seg[m]].reshape(-1, 3).astype(np.float32)
        chunks[(cx, cz)] = {"render": render, "collision": coll, "tris": int(len(seg))}
    stats = {
        "triangles": int(len(tri_kind)),
        "chunks": len(chunks),
        "by_kind": {k: int((tri_kind == KIND_ID[k]).sum()) for k in KINDS},
    }
    return chunks, stats
