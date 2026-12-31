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
from common import RECT_X, RECT_NN, hash01

LEVEL_HEIGHT = 3.5          # metres per floor when only a floor count is known
DEFAULT_HEIGHT = 14.0       # last resort
ROOF_PERCENTILE = 75        # of the LiDAR surface inside the footprint: the main roof, not the plant on it
SURVEY_CAME_FIRST = 0.5     # a survey roof under this share of what the map states was flown before the building
STATED_AT_LEAST = 10.0      # ... if the map states at least this many metres
CHUNK = 128.0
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
                              has_shop=b.has_shop, place_key=b.place_key, is_part=True))
        rest = b.poly.difference(unary_union(covered).buffer(0.05))
        for i, piece in enumerate(_polys(rest)):
            if piece.area >= 6.0 and not piece.buffer(-0.5).is_empty:
                units.append(Unit(key="%s_rest%d" % (b.id, i), poly=piece, levels=b.levels, tag_height=b.height,
                                  material=b.material, kind=b.kind, has_shop=b.has_shop, place_key=""))
    for j, p in enumerate(parts):
        if j not in used:
            units.append(Unit(key=p.id, poly=p.poly, levels=p.levels, tag_height=p.height, min_height=p.min_height,
                              material=p.material, kind=p.kind, has_shop=p.has_shop, place_key=p.place_key,
                              is_part=True))
    return units


def lidar_heights(units, lidar, terrain) -> None:
    """Roof height from the surface model, a robust percentile inside the footprint, above the
    ground the building will stand on. That is the game's own ground and not the terrain model
    under the footprint, which is a guess wherever a roof was in the way; measured from the
    game's ground the roof comes out at its real level."""
    from PIL import Image, ImageDraw

    h, w = lidar.dsm.shape
    for u in units:
        inner = u.poly.buffer(-1.0)
        target = inner if (not inner.is_empty and inner.area > 6.0) else u.poly
        minx, minn, maxx, maxn = target.bounds
        c0 = max(0, int(lidar.col_of(minx)))
        c1 = min(w, int(lidar.col_of(maxx)) + 1)
        r0 = max(0, int(lidar.row_of(maxn)))
        r1 = min(h, int(lidar.row_of(minn)) + 1)
        if c1 <= c0 or r1 <= r0:
            continue
        img = Image.new("L", (c1 - c0, r1 - r0), 0)
        dr = ImageDraw.Draw(img)
        x0 = RECT_X[0] + c0
        n1 = RECT_NN[1] - r0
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
        base = terrain.base_elevation + float(np.mean(terrain.y(ext[:, 0], ext[:, 1]))) + ground_mod.KERB_H
        if top - base >= 2.5:
            u.lidar_height = top - base


def assign_heights(units, lidar=None, terrain=None) -> dict:
    if lidar is not None:
        lidar_heights(units, lidar, terrain)
    counts = {"lidar": 0, "tag_height": 0, "levels": 0, "neighbourhood": 0, "built_since_the_survey": 0}
    known_xy, known_h = [], []
    pending = []
    for u in units:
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
        if u.min_height >= u.height - 1.0:
            u.min_height = 0.0
    return counts


def cut_units(units, low, foot_cut=None) -> tuple[list[Unit], list]:
    """Keep buildings off the carriageway (plus a small gap) and inside the map rectangle."""
    rect = box(RECT_X[0], RECT_NN[0], RECT_X[1], RECT_NN[1])
    from roads import BUILDING_GAP

    cutter = low.buffer(BUILDING_GAP, quad_segs=2)
    if foot_cut is not None and not foot_cut.is_empty:
        cutter = unary_union([cutter, foot_cut])
    shapely.prepare(cutter)
    shapely.prepare(rect)
    out = []
    trimmed = []
    for u in units:
        poly = u.poly
        if not rect.contains(poly):
            poly = poly.intersection(rect)
            if poly.is_empty:
                continue
        if u.min_height < PASSAGE_CLEARANCE and cutter.intersects(poly):
            before = poly.area
            poly = poly.difference(cutter)
            lost = before - poly.area
            if lost > 0.5:
                c = u.poly.representative_point()
                trimmed.append({"x": round(c.x, 1), "z": round(-c.y, 1), "area_removed_m2": round(lost, 1)})
        pieces = [p for p in _polys(poly) if p.area >= 4.0 and not p.buffer(-0.35).is_empty]
        for i, p in enumerate(pieces):
            p = p.simplify(0.05, preserve_topology=True)
            if p.is_empty or p.geom_type != "Polygon":
                continue
            nu = Unit(**{**u.__dict__})
            nu.poly = orient(p, 1.0)
            if i > 0:
                nu.key = "%s_%d" % (u.key, i)
            out.append(nu)
    return out, trimmed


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


def build_mesh(units, terrain, stone_lines=None):
    """Returns ({chunk: render arrays}, {chunk: collision triangles}, stats)."""
    polys = [u.poly for u in units]
    tree = STRtree(polys)
    stone_tree = STRtree(stone_lines) if stone_lines else None

    chunks = {}

    def bucket(cx, cz):
        key = (cx, cz)
        if key not in chunks:
            chunks[key] = {"pos": [], "normal": [], "uv": [], "uv2": [], "colour": [], "custom0": [],
                           "index": [], "count": 0, "coll": []}
        return chunks[key]

    # party walls: an edge whose outside is inside another unit gets no windows
    mids, owners = [], []
    edge_ref = []
    for ui, u in enumerate(units):
        for ring in [u.poly.exterior] + list(u.poly.interiors):
            c = np.asarray(ring.coords)[:, :2]
            d = c[1:] - c[:-1]
            ln = np.hypot(d[:, 0], d[:, 1])
            ok = ln > 1e-6
            out = np.stack([d[:, 1], -d[:, 0]], axis=1)[ok] / ln[ok][:, None]
            m = (c[:-1] + c[1:])[ok] * 0.5 + out * 0.5
            mids.append(m)
            owners.append(np.full(len(m), ui))
    mids = np.concatenate(mids)
    owners = np.concatenate(owners)
    pts = shapely.points(mids[:, 0], mids[:, 1])
    pair = tree.query(pts, predicate="within")
    blank = np.zeros(len(mids), dtype=bool)
    other = pair[1] != owners[pair[0]]
    blank[pair[0][other]] = True
    cursor = 0

    n_walls = n_roof = 0
    for ui, u in enumerate(units):
        seed = hash01(u.key, "seed")
        near_stone = False
        if stone_tree is not None:
            _i, dist = stone_tree.query_nearest(u.poly, return_distance=True, all_matches=False)
            near_stone = len(dist) > 0 and float(dist[0]) < 16.0
        mat = choose_material(u, near_stone)
        jitter = 0.90 + 0.20 * hash01(u.key, "j")
        tint = np.array([1.0 + 0.04 * (hash01(u.key, "r") - 0.5), 1.0, 1.0 + 0.05 * (hash01(u.key, "bl") - 0.5)])
        wall_rgb = np.clip(np.array(PALETTE[mat]) * jitter * tint, 0.0, 1.0)
        if mat == "glass":
            style = 1.0
            bay = 1.5 + 0.3 * round(hash01(u.key, "bay") * 2)
        else:
            shop = u.has_shop or hash01(u.key, "shop") < 0.6
            style = 0.5 if shop else 0.0
            bay = 2.6 + 1.4 * hash01(u.key, "bay")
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
        roof_v = 0.24 + 0.14 * hash01(u.key, "roof")
        if hash01(u.key, "gravel") < 0.2:
            roof_v += 0.16
        roof_rgb = np.array([roof_v, roof_v, roof_v * 1.04])

        ext = np.asarray(u.poly.exterior.coords)[:, :2]
        ty = terrain.y(ext[:, 0], ext[:, 1])
        base_y = float(np.mean(ty)) + ground_mod.KERB_H
        bottom_y = float(np.min(ty)) - 1.0
        u.base_y, u.bottom_y = base_y, bottom_y
        y_low = base_y + u.min_height if u.min_height > 0.0 else bottom_y
        y_top = base_y + u.height
        c = u.poly.representative_point()
        b = bucket(int(math.floor((c.x - RECT_X[0]) / CHUNK)), int(math.floor((c.y - RECT_NN[0]) / CHUNK)))

        run_no = 0
        for ring in [u.poly.exterior] + list(u.poly.interiors):
            c2 = np.asarray(ring.coords)[:, :2]
            d = c2[1:] - c2[:-1]
            ln = np.hypot(d[:, 0], d[:, 1])
            ok = ln > 1e-6
            idx = np.where(ok)[0]
            k = len(idx)
            if k == 0:
                continue
            p0 = c2[:-1][idx]
            p1 = c2[1:][idx]
            dd = d[idx] / ln[idx][:, None]
            lens = ln[idx]
            is_blank = blank[cursor:cursor + k]
            cursor += k
            # break the ring into runs at corners sharper than 30 degrees
            turn = np.arctan2(dd[:, 0] * np.roll(dd, 1, axis=0)[:, 1] - dd[:, 1] * np.roll(dd, 1, axis=0)[:, 0],
                              (dd * np.roll(dd, 1, axis=0)).sum(axis=1))
            brk = np.abs(turn) > math.radians(30.0)       # brk[i]: corner at the start of edge i
            start = int(np.argmax(brk)) if brk.any() else 0
            order = [(start + i) % k for i in range(k)]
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
                s = 0.0
                u_off = run_no * 64.0 * bay
                for i in run:
                    a, bpt, L = p0[i], p1[i], float(lens[i])
                    nx, nn = dd[i][1], -dd[i][0]                     # outward in plan
                    kind = 0.0 if (windows and not is_blank[i]) else 1.0
                    ua = u_off + s * scale
                    ub = u_off + (s + L) * scale
                    s += L
                    base = b["count"]
                    b["pos"].append([[a[0], y_low, -a[1]], [a[0], y_top, -a[1]],
                                     [bpt[0], y_top, -bpt[1]], [bpt[0], y_low, -bpt[1]]])
                    b["normal"].append([[nx, 0.0, -nn]] * 4)
                    v_lo = y_low - base_y - u.min_height
                    v_hi = y_top - base_y - u.min_height
                    b["uv"].append([[ua, v_lo], [ua, v_hi], [ub, v_hi], [ub, v_lo]])
                    b["uv2"].append([[bay, height]] * 4)
                    b["colour"].append([[wall_rgb[0], wall_rgb[1], wall_rgb[2], style]] * 4)
                    b["custom0"].append([[gf, fh, seed, kind]] * 4)
                    b["index"].append([base, base + 1, base + 2, base, base + 2, base + 3])
                    b["count"] += 4
                    n_walls += 2

        verts, tris = ground_mod.triangulate(u.poly)
        if len(tris):
            base = b["count"]
            nv = len(verts)
            b["pos"].append(np.stack([verts[:, 0], np.full(nv, y_top), -verts[:, 1]], axis=1))
            b["normal"].append(np.tile([0.0, 1.0, 0.0], (nv, 1)))
            b["uv"].append(verts)
            b["uv2"].append(np.tile([bay, height], (nv, 1)))
            b["colour"].append(np.tile([roof_rgb[0], roof_rgb[1], roof_rgb[2], 0.0], (nv, 1)))
            b["custom0"].append(np.tile([gf, fh, seed, 2.0], (nv, 1)))
            b["index"].append((tris + base).reshape(-1))
            b["count"] += nv
            n_roof += len(tris)
            if u.min_height > 0.0:
                base = b["count"]
                b["pos"].append(np.stack([verts[:, 0], np.full(nv, y_low), -verts[:, 1]], axis=1))
                b["normal"].append(np.tile([0.0, -1.0, 0.0], (nv, 1)))
                b["uv"].append(verts)
                b["uv2"].append(np.tile([bay, height], (nv, 1)))
                b["colour"].append(np.tile([wall_rgb[0] * 0.7, wall_rgb[1] * 0.7, wall_rgb[2] * 0.7, 0.0], (nv, 1)))
                b["custom0"].append(np.tile([gf, fh, seed, 3.0], (nv, 1)))
                b["index"].append((tris[:, ::-1] + base).reshape(-1))
                b["count"] += nv
                n_roof += len(tris)

    render, coll = {}, {}
    for key, b in chunks.items():
        if b["count"] == 0:
            continue
        arr = {k: np.concatenate([np.asarray(x, dtype=np.float64).reshape(-1, w) for x in b[k]])
               for k, w in (("pos", 3), ("normal", 3), ("uv", 2), ("uv2", 2), ("colour", 4), ("custom0", 4))}
        arr["index"] = np.concatenate([np.asarray(x, dtype=np.int64).reshape(-1) for x in b["index"]]).astype(np.uint32)
        render[key] = arr
        coll[key] = arr["pos"][arr["index"]].astype(np.float32)
    stats = {"units": len(units), "wall_triangles": n_walls, "roof_triangles": n_roof,
             "triangles": n_walls + n_roof, "chunks": len(render)}
    return render, coll, stats
