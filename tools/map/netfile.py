"""The road network as the game reads it: one file of plain arrays, map_data/built/roads.bin.

It is laid out like a tile (tilefile.py). What is in it:

  node_pos   f32 (n, 3)   x y z of each junction
  node_info  u8 (n)       bit 0: traffic signals; bit 1: a junction of two or more proper streets
  edge_ab    i32 (e, 2)   the junctions at its two ends
  edge_info  i32 (e, 4)   kind (0 road, 1 pedestrianised, 2 footway), 1 if one-way (always from
                          its first end to its second), class (an index into "classes"), name
                          (an index into "names", or -1)
  edge_width f32 (e)      and edge_len, its length on the map
  edge_pt    i32 (e + 1)  where its points start in pts
  pts        f32 (p, 3)   the points of every edge, end to end
  link_at    i32 (n + 1)  and link_edge: the roads and pedestrianised streets that meet at each junction
  seg_pt, seg_edge        every stretch of a street that has a name: the first of its two points,
                          and its edge
  grid_at, grid_seg       those stretches by where they are: squares of `cell` metres, `nx` by
                          `nz` of them from (`gx0`, `gz0`), row by row; grid_at says where each
                          square's list starts in grid_seg
  tile_at, tile_edge      the edges by tile: tile_at says where each tile's list starts in
                          tile_edge; tiles are numbered row by row from (`ti0`, `tj0`), `tnx`
                          by `tnz` of them, and a tile's number east and north is its corner's
                          easting and northing over `tile` metres
  names, classes  json

A road on a bridge has the bridge's heights. Where the map joins a street to a bridge that it
really passes under, the street gets a junction of its own at the same place on the ground, so
nothing can turn from one to the other there.

An edge's points are the map's own, and more wherever the ground between two of them rises or
falls away from the straight line between them: a road drawn as one straight stretch across a
dip is given the dip. So the line of an edge is never more than FOLLOW above or below the road.
"""
from __future__ import annotations

import math

import numpy as np

import tilefile

KIND = {"drive": 0, "ped": 1, "foot": 2}
GRID = 24.0
PROPER = ("service",)       # a junction counts streets that are not of these classes
FOLLOW = 0.10               # how far an edge's line may be above or below the road it is the line of, metres
FOLLOW_STEP = 2.0           # how closely the road is looked at between two points of its line


def _bends(h: np.ndarray) -> list:
    """Which of a row of evenly spaced heights have to be kept for straight lines between the
    ones kept to pass within FOLLOW of all the others."""
    keep = [0, len(h) - 1]
    todo = [(0, len(h) - 1)]
    while todo:
        a, b = todo.pop()
        if b - a < 2:
            continue
        k = np.arange(a + 1, b)
        off = np.abs(h[k] - (h[a] + (h[b] - h[a]) * (k - a) / (b - a)))
        worst = int(np.argmax(off))
        if off[worst] > FOLLOW:
            m = a + 1 + worst
            keep.append(m)
            todo.append((a, m))
            todo.append((m, b))
    return sorted(keep)


def follow(c: np.ndarray, height) -> tuple:
    """The points of a line and their heights, with points added where the road between two of
    them leaves the straight line between them. height(x, n) is the road's height."""
    counts = [max(1, int(math.ceil(float(np.hypot(*(c[k + 1] - c[k]))) / FOLLOW_STEP))) for k in range(len(c) - 1)]
    own = height(c[:, 0], c[:, 1])
    if not counts or max(counts) < 2:
        return c, own
    between = np.concatenate([c[k] + (np.arange(1, m)[:, None] / m) * (c[k + 1] - c[k])
                              for k, m in enumerate(counts) if m > 1])
    between_y = height(between[:, 0], between[:, 1])
    out, out_y, at = [], [], 0
    for k, m in enumerate(counts):
        out.append(c[k])
        out_y.append(own[k])
        if m < 2:
            continue
        h = np.concatenate([[own[k]], between_y[at:at + m - 1], [own[k + 1]]])
        for i in _bends(h)[1:-1]:
            out.append(between[at + i - 1])
            out_y.append(h[i])
        at += m - 1
    out.append(c[-1])
    out_y.append(own[-1])
    return np.array(out, dtype=np.float64).reshape(-1, 2), np.array(out_y, dtype=np.float64)


def write(path, net, terrain, rect, lift=None, decks=None) -> dict:
    """rect: (x0, n0, x1, n1), what the grid has to cover. lift(x, n, kind): how far above the
    terrain a way's points lie. decks: decks.Decks, for the heights of roads on bridges."""
    from common import ORIGIN_E, ORIGIN_N, TILE

    nodes, edges = net.nodes, net.edges

    def height(e, x, n):
        return decks.height(terrain, e, x, n) if decks is not None and e.deck else terrain.y(x, n)

    node_xyz = []
    for nd in nodes:
        on = [edges[i] for i in nd.edges if edges[i].deck]
        y = float(height(on[0], np.array([nd.x]), np.array([nd.n]))[0]) if on else terrain.y1(nd.x, nd.n)
        node_xyz.append((nd.x, y, -nd.n))
    # a street that only passes under a deck: its end gets a junction of its own, on the ground
    below = {}
    apart = decks.apart if decks is not None else ()
    for nid in sorted(apart):
        nd = nodes[nid]
        below[nid] = len(node_xyz)
        node_xyz.append((nd.x, terrain.y1(nd.x, nd.n), -nd.n))
    node_pos = np.array(node_xyz, dtype=np.float32).reshape(-1, 3)
    signals = [nd.signal for nd in nodes] + [False] * len(below)
    streets = np.zeros(len(node_xyz), dtype=np.int32)
    names, name_ix = [], {}
    classes, class_ix = [], {}
    ab, info, width, length, starts, pts = [], [], [], [], [0], []
    for e in edges:
        c = np.asarray(e.line.coords)[:, :2]
        a, b, oneway = e.a, e.b, e.oneway
        if not e.deck:
            a, b = below.get(a, a), below.get(b, b)
        if oneway == -1:
            c, a, b, oneway = c[::-1], b, a, 1
        plan_length = float(np.hypot(*(c[1:] - c[:-1]).T).sum())
        c, y = follow(c, lambda x, n, e=e: height(e, x, n))
        if lift is not None:
            y = y + lift(c, e)
        if e.name and e.name not in name_ix:
            name_ix[e.name] = len(names)
            names.append(e.name)
        if e.cls not in class_ix:
            class_ix[e.cls] = len(classes)
            classes.append(e.cls)
        ab.append((a, b))
        info.append((KIND[e.kind], oneway, class_ix[e.cls], name_ix.get(e.name, -1)))
        width.append(e.width if e.kind != "foot" else (2.2 if (e.name or e.bpass) else 2.0))
        length.append(plan_length)
        pts.append(np.stack([c[:, 0], y, -c[:, 1]], axis=1))
        starts.append(starts[-1] + len(c))
        if e.kind == "drive" and e.cls not in PROPER:
            streets[a] += 1
            streets[b] += 1
    pts = np.concatenate(pts).astype(np.float32) if pts else np.zeros((0, 3), dtype=np.float32)
    info = np.array(info, dtype=np.int32).reshape(-1, 4)
    ab = np.array(ab, dtype=np.int32).reshape(-1, 2)
    node_info = np.array([(1 if v else 0) for v in signals], dtype=np.uint8) | ((streets >= 2).astype(np.uint8) << 1)

    # which roads meet at each junction: footways are not for driving along
    links = [[] for _ in node_xyz]
    for k in range(len(edges)):
        if info[k, 0] == 2:
            continue
        links[ab[k, 0]].append(k)
        if ab[k, 1] != ab[k, 0]:
            links[ab[k, 1]].append(k)
    link_at = np.zeros(len(node_xyz) + 1, dtype=np.int32)
    link_at[1:] = np.cumsum([len(l) for l in links])
    link_edge = np.array([k for l in links for k in l], dtype=np.int32)

    # named stretches, found by place
    x0, n0, x1, n1 = rect
    gx0, gz0 = x0, -n1
    nx = int(math.ceil((x1 - x0) / GRID))
    nz = int(math.ceil((n1 - n0) / GRID))
    seg_pt, seg_edge, cell_of = [], [], []
    for k in range(len(edges)):
        if info[k, 3] < 0:
            continue
        p = pts[starts[k]:starts[k + 1]]
        for s in range(len(p) - 1):
            ax, az, bx, bz = p[s, 0], p[s, 2], p[s + 1, 0], p[s + 1, 2]
            c0 = max(0, int(math.floor((min(ax, bx) - gx0) / GRID)))
            c1 = min(nx - 1, int(math.floor((max(ax, bx) - gx0) / GRID)))
            r0 = max(0, int(math.floor((min(az, bz) - gz0) / GRID)))
            r1 = min(nz - 1, int(math.floor((max(az, bz) - gz0) / GRID)))
            if c1 < c0 or r1 < r0:
                continue
            number = len(seg_pt)
            seg_pt.append(starts[k] + s)
            seg_edge.append(k)
            for r in range(r0, r1 + 1):
                for c in range(c0, c1 + 1):
                    cell_of.append((r * nx + c, number))
    cell_of = np.array(cell_of, dtype=np.int64).reshape(-1, 2)
    order = np.lexsort((cell_of[:, 1], cell_of[:, 0]))
    cell_of = cell_of[order]
    grid_at = np.zeros(nx * nz + 1, dtype=np.int32)
    np.add.at(grid_at, cell_of[:, 0] + 1, 1)
    grid_at = np.cumsum(grid_at).astype(np.int32)

    # every edge by the tiles it crosses
    ti0 = int(math.floor((x0 + ORIGIN_E) / TILE))
    tj0 = int(math.floor((n0 + ORIGIN_N) / TILE))
    tnx = int(math.ceil((x1 + ORIGIN_E) / TILE)) - ti0
    tnz = int(math.ceil((n1 + ORIGIN_N) / TILE)) - tj0
    in_tile = []
    for k in range(len(edges)):
        q = pts[starts[k]:starts[k + 1]]
        # a point every few metres, so a long straight edge is not missed by a tile it crosses
        for s in range(len(q) - 1):
            steps = max(1, int(math.ceil(float(np.hypot(q[s + 1, 0] - q[s, 0], q[s + 1, 2] - q[s, 2])) / 32.0)))
            for f in np.linspace(0.0, 1.0, steps + 1):
                x = q[s, 0] + f * (q[s + 1, 0] - q[s, 0])
                n = -(q[s, 2] + f * (q[s + 1, 2] - q[s, 2]))
                ti = int(math.floor((x + ORIGIN_E) / TILE)) - ti0
                tj = int(math.floor((n + ORIGIN_N) / TILE)) - tj0
                if 0 <= ti < tnx and 0 <= tj < tnz:
                    in_tile.append((tj * tnx + ti, k))
    in_tile = np.unique(np.array(in_tile, dtype=np.int64).reshape(-1, 2), axis=0)
    tile_at = np.zeros(tnx * tnz + 1, dtype=np.int32)
    np.add.at(tile_at, in_tile[:, 0] + 1, 1)
    tile_at = np.cumsum(tile_at).astype(np.int32)

    w = tilefile.Writer({"v": 2, "cell": GRID, "gx0": gx0, "gz0": gz0, "nx": nx, "nz": nz,
                         "tile": TILE, "ti0": ti0, "tj0": tj0, "tnx": tnx, "tnz": tnz})
    w.array("node_pos", node_pos, "f32")
    w.array("node_info", node_info, "u8")
    w.array("edge_ab", ab, "i32")
    w.array("edge_info", info, "i32")
    w.array("edge_width", np.array(width), "f32")
    w.array("edge_len", np.array(length), "f32")
    w.array("edge_pt", np.array(starts), "i32")
    w.array("pts", pts, "f32")
    w.array("link_at", link_at, "i32")
    w.array("link_edge", link_edge, "i32")
    w.array("seg_pt", np.array(seg_pt), "i32")
    w.array("seg_edge", np.array(seg_edge), "i32")
    w.array("grid_at", grid_at, "i32")
    w.array("grid_seg", cell_of[:, 1], "i32")
    w.array("tile_at", tile_at, "i32")
    w.array("tile_edge", in_tile[:, 1], "i32")
    w.json("names", names)
    w.json("classes", classes)
    size = w.save(path)
    return {"nodes": len(node_xyz), "edges": len(edges), "points": int(len(pts)), "names": len(names),
            "junctions_kept_apart_under_a_deck": len(below),
            "named_stretches": len(seg_pt), "bytes": size}
