"""Roads that are not on the ground: bridges, viaducts and flyovers.

A bridge is built as a deck: a second ground, with heights of its own on the same 8 m grid as
the terrain, cut into the same kinds of surface and the same flat triangles, so that paint,
kerbs and the tiles' edges come out on a deck exactly as they do on the ground.

How high a deck is comes from the survey's surface model, which has the top of every bridge
in it, read along the middle of the road. Nothing else is known about a bridge, so what is
built is the road, a pavement and a parapet each side, and a slab under them: no piers, no
arches, no towers.

Where a bridge meets a street, the street runs on a few metres along the bridge's own line,
clear of the junction, and the deck takes over on a straight line across the road. On that
line the deck and the ground are at exactly the same height, and the road, its kerbs and its
pavements are the same width either side of it, so there is nothing to feel or see. From
there the deck stands on a solid block until it is far enough above the ground to be a span
with the ground going on underneath.

The survey's ground model has every bridge taken out of it, and often a stretch of the road
either side as well, where that stands on arches or vaults. So the ground is held up: under
the street's last metres before a deck to the bridge's own height, and back along each street
that runs up to a bridge to what the survey's surface model saw of the road, for as long as
its ground model is below that. From there the difference is eased away along the street.

Holding the ground up to a bridge's end moves everything near it, and a street that passes
under the bridge there, or runs by below its end, is not to be moved: it would be lifted into
the deck and walled off. So there are two grounds. The upper one is the ground as the bridges
want it. The lower one is the same, except along the strip of every street that only passes a
bridge by, where it is the ground that street had before anything was held up. Inside those
strips the world stands on the lower ground and everywhere else on the upper one, and under a
deck the strip is the way through the block the deck's end stands on. Water is never lifted
either: still water near a bridge keeps its own ground, banks and all, and so does the bank
between the river and a path that keeps its own.

The two grounds are still one surface (Ground). Along the edge of a strip, just inside it, the
ground comes down from the upper to the lower across a hairline, so whatever lies across that
edge, a pavement, a kerb, the river's wall, is simply stood on end there, and nothing has to
be fitted to anything. Where the drop is more than a step a wall's top stands along the upper
side of the edge, which is the same surface pushed up a parapet's height.

The work is in four steps, because the ground and the decks each need the other:
read_profiles() before there is any ground; decide(), on a first ground, which bridges stand
clear of it and where each of them meets the street; seat(), once the ground has been built
again with the streets held up, which gives the ground the deck's own heights where the two
meet and gives the streets that pass by their own ground back; and finish(), on that, for the
shapes.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np
import shapely
from scipy import ndimage
from scipy.spatial import cKDTree
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import nearest_points, substring, unary_union
from shapely.strtree import STRtree

from common import ORIGIN_E, ORIGIN_N
from ground import KERB_H, KERB_RUN, ON_LINE, PIT, RIVER_BED, RIVER_LEVEL, Part, on_grain
from terrain import CELL, Terrain

SAMPLE = 2.0           # metres between the points a bridge's height is read at
ACROSS = 0.35          # of the carriageway's width, either side of its middle, that is read
LOW_SHARE = 30         # the height across the road is this percentile: under the buses, over the gaps
MEDIAN_REACH = 16.0    # a tower, a gantry or a lorry shorter than this along the road is not the road
SMOOTH = 5.0           # metres the height is smoothed over along the road
STRAIGHT_ON = 35.0     # degrees: at a fork, the two roads nearest a straight line are one road
STEEPEST = 0.25        # a road read as steeper than this was not read: something stood over it
HIGHEST = 25.0         # nor one read as this far above the survey's ground

MIN_CLEAR = 2.5        # a bridge nowhere this far above our ground is built as a street on the ground
SAME_DECK = 0.6        # two roads side by side within this of each other in height are one deck
BESIDE = 3.0           # how far along the road "side by side" reaches
MIX_REACH = 12.0       # roads whose edges are nearer than this share squares of the grid
JOIN_ALONG = 24.0      # a street joins a bridge if, this far along it, the ground is near the bridge's height
JOIN_STEP = 2.0
JOIN_SLOPE = 0.1
PASSES_UNDER = 1.5     # a street this far below a bridge goes under it

CAP_CLEAR = 1.0        # a deck begins this far beyond the junction it leaves
CAP_MIN = 2.0
CAP_MAX = 40.0
MIN_DECK = 6.0         # a deck shorter than this between two streets is not worth having
UNDER_CAP = 4.0        # the street's own strip runs on this far under the deck, so its kerbs are straight where the deck takes over

PAVE = 2.4             # the pavement each side of a bridge's road
PARAPET_W = 0.35
PARAPET_H = 1.1
SLAB = 0.9             # from the road's surface to the underside
FACE_RUN = 0.05        # how far a wall's face leans
SEAM_REACH = CELL * math.sqrt(2.0) + 0.3   # every grid point that a seam's triangles use is this near it
BLEND = 8.0            # beyond that, what the ground and the deck differ by fades out over this distance
SEAT_FADE = 16.0       # the ground takes a deck's heights where they meet, and is eased back to its own over this distance
END_SLOPE = 0.08       # a deck's heights run on past its end no steeper than this
SUPPORT_ON = 19.0      # the ground is held up to the deck's height this far past where the deck begins
SUPPORT_SIDE = 6.0     # and this far beyond its sides
APPROACH_MAX = 250.0   # how far back along a street that runs up to a bridge the survey's surface is looked at
APPROACH_TURN = 50.0   # degrees: a street is followed straight on through junctions that turn it less than this
HOLD_NEED = 0.3        # the road the survey saw must stand this far above the ground to be what the ground is held to
EASE_PER_M = 15.0      # metres of street that a metre of height is eased away over
EASE_MIN = 20.0
EASE_MAX = 90.0
FIELD_SIGMA = 6.0      # a grid point's height is the heights read within about this of it
FIELD_CELLS = 3        # squares either side of a reading that it is spread over
PIT_CLEAR = 2.25       # under a deck nearer the ground than this there is no ground: the deck stands on a solid block
LOW_BUILDING = 2.0     # a building whose roof is less than this above a deck is under it, not beside it
HEADROOM = 4.5         # a part of a building that starts this far above a deck passes over it
LOW_TRACE = 0.05       # ground that is this far from where it was before the bridges were looked at was moved by one
LOW_NEED = 0.5         # a street that only passes a bridge by, moved by more than this, gets its own ground back
LOW_FLAT = 12.0        # ... all of it within this of where it was moved
LOW_ON = 16.0          # ... and less and less of it over this much further
LOW_JOIN = 16.0        # where such a street runs into one that goes up to a bridge it has none back, and all of it this far on
LOW_SNAP = 0.02        # less than this given back is nothing given back
LOW_SIDE = {"drive": 4.0, "ped": 2.0, "foot": 1.5}     # how far beyond its own edge a street's ground is its own
LOW_THIN = 0.6         # a strip of such ground narrower than twice this is a splinter, and is dropped
UPPER_SIDE = PAVE + PARAPET_W + 2.0 * FACE_RUN + 0.1   # ... and how far beyond its edge a street that runs up to a bridge keeps its
SIDEWALK = 6.0         # a path this near the edge of such a street is its pavement, and goes where it goes
CAP_BACK = 1.0         # a street that passes under a deck comes no nearer than this to where the deck takes over
WAY_UNDER = SLAB + 2.0 # a street goes through under a deck that is this far above it, and not under one that is lower
MOVE_NEAR = 24.0       # the ground is only moved for a bridge within this of where it was meant to be
MOVE_FADE = 32.0       # ... and less and less over this much further: beyond that it is as it was
WALL_MIN = 0.3         # where the two grounds are further apart than this there is a wall with a parapet, not just a step
WALL_GROW = 1.0        # the parapet is at its full height where they are this much further apart again
WATER_BANK = 1.5       # still water near a bridge keeps its own ground, and its banks this far back
WATER_JOIN = 5.0       # a gap narrower than this between two strips that keep their own ground, or between one and water, keeps it too
DRY_END = 1.0          # a wall between the two grounds stops this short of water, which has a wall of its own
POST = 0.36            # the pier at each corner of the block a deck stands on: this far square
POST_OVER = 0.2        # and this far above the parapet


def _smoothstep(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _across(dist):
    """How far across a hairline: 0 on the line it is measured from, 1 at its far side and beyond."""
    return np.clip((np.asarray(dist, dtype=np.float64) - ON_LINE) / (FACE_RUN - 2.0 * ON_LINE), 0.0, 1.0)


@dataclass
class Chain:
    """One road over a bridge, from one fork or end to the next, with its height read from the survey."""
    number: int
    edges: list                      # [(edge number, True if the chain runs from its a to its b)]
    nodes: tuple                     # the road graph's node at each end
    xy: np.ndarray                   # (m, 2) a point every SAMPLE metres along it
    s: np.ndarray                    # (m,) how far along each is
    tan: np.ndarray                  # (m, 2) which way the road runs there
    edge_of: np.ndarray              # (m,) the edge each lies on
    spans: list                      # [(edge number, forward, where it starts along the chain, where it ends)]
    half: np.ndarray                 # (m,) half the carriageway's width there
    seen: np.ndarray                 # (m,) what the survey saw, NaN where something stood over the road
    p: np.ndarray                    # (m,) the height of the road
    ground: np.ndarray               # (m,) the survey's ground model under it
    readable: bool = True
    deck: int = 0

    @property
    def length(self) -> float:
        return float(self.s[-1]) if len(self.s) else 0.0

    def at_node(self, nid: int, net) -> list:
        """The samples that sit on a node of the road graph."""
        out = []
        for eid, _f in self.edges:
            e = net.edges[eid]
            for n, c in ((e.a, e.line.coords[0]), (e.b, e.line.coords[-1])):
                if n == nid:
                    d = np.hypot(self.xy[:, 0] - c[0], self.xy[:, 1] - c[1])
                    out.append(int(np.argmin(d)))
        return sorted(set(out))


def bridge_edges(net) -> list:
    """Every edge of the road graph that is a street on a bridge. A service road is left out:
    those marked as bridges are mostly ramps inside buildings, which the survey saw the roofs of."""
    return [e for e in net.edges if e.kind == "drive" and e.cls != "service" and (e.bridge or e.layer >= 1)
            and e.a != e.b]


def _leaving(e, nid):
    """The direction an edge sets off in from one of its ends."""
    c = np.asarray(e.line.coords)[:, :2]
    d = (c[1] - c[0]) if e.a == nid else (c[-2] - c[-1])
    ln = float(np.hypot(*d)) or 1.0
    return d / ln


def _through(cand) -> dict:
    """(edge, node) -> the edge the same road goes on as, through that node."""
    at = {}
    for e in cand:
        at.setdefault(e.a, []).append(e)
        at.setdefault(e.b, []).append(e)
    on = {}
    limit = -math.cos(math.radians(STRAIGHT_ON))
    for nid, es in at.items():
        if len(es) == 2:
            on[(es[0].id, nid)] = es[1].id
            on[(es[1].id, nid)] = es[0].id
        elif len(es) > 2:
            best = (limit, None, None)
            for i in range(len(es)):
                for j in range(i + 1, len(es)):
                    dot = float(_leaving(es[i], nid) @ _leaving(es[j], nid))
                    if dot < best[0]:
                        best = (dot, es[i], es[j])
            if best[1] is not None:
                on[(best[1].id, nid)] = best[2].id
                on[(best[2].id, nid)] = best[1].id
    return on


def _walk(cand) -> list:
    """The bridge edges as chains: [[(edge number, forward)]]."""
    on = _through(cand)
    by_id = {e.id: e for e in cand}
    done = set()
    chains = []

    def run(first, forward):
        out = []
        e, fwd = by_id[first], forward
        while e.id not in done:
            done.add(e.id)
            out.append((e.id, fwd))
            end = e.b if fwd else e.a
            nxt = on.get((e.id, end))
            if nxt is None or nxt in done:
                break
            n = by_id[nxt]
            fwd = n.a == end
            e = n
        return out

    for e in cand:                                   # chains with an end: start at the end
        if e.id in done:
            continue
        if (e.id, e.a) not in on:
            chains.append(run(e.id, True))
        elif (e.id, e.b) not in on:
            chains.append(run(e.id, False))
    for e in cand:                                   # what is left goes round in a ring
        if e.id not in done:
            chains.append(run(e.id, True))
    return [c for c in chains if c]


def _stations(line, forward: bool):
    """Points every SAMPLE metres along a line: (xy (k, 2), distance (k,), tangent (k, 2))."""
    c = np.asarray(line.coords)[:, :2]
    if not forward:
        c = c[::-1]
    seg = np.hypot(*(c[1:] - c[:-1]).T)
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    total = float(cum[-1])
    n = max(1, int(round(total / SAMPLE)))
    s = np.linspace(0.0, total, n + 1)
    xy = np.stack([np.interp(s, cum, c[:, 0]), np.interp(s, cum, c[:, 1])], axis=1)
    k = np.clip(np.searchsorted(cum, s, side="right") - 1, 0, len(seg) - 1)
    t = (c[1:] - c[:-1])[k] / np.maximum(seg[k], 1e-9)[:, None]
    return xy, s, t


def _seen_along(win, xy, tan, half):
    """What the survey's two models have at points along a road: (the surface, the ground), each
    read across the middle of the carriageway."""
    normal = np.stack([-tan[:, 1], tan[:, 0]], axis=1)
    seen = np.full(len(xy), np.nan)
    ground = np.full(len(xy), np.nan)
    for i in range(len(xy)):
        reach = math.floor(max(0.0, ACROSS * 2.0 * half[i]))
        off = np.arange(-reach, reach + 1.0)
        pts = xy[i][None, :] + normal[i][None, :] * off[:, None]
        r, c = win.row_of(pts[:, 1]), win.col_of(pts[:, 0])
        ok = (r >= 0) & (r < win.H) & (c >= 0) & (c < win.W)
        if not ok.any():
            continue
        top, low = win.dsm[r[ok], c[ok]], win.dtm[r[ok], c[ok]]
        if np.isfinite(top).any():
            seen[i] = float(np.nanpercentile(top, LOW_SHARE))
        if np.isfinite(low).any():
            ground[i] = float(np.nanmedian(low))
    return seen, ground


def read_profiles(net, store, log=None) -> list:
    """Every bridge road as a chain with its height along it, read from the survey's surface model."""
    say = log or (lambda _text: None)
    cand = bridge_edges(net)
    by_id = {e.id: e for e in cand}
    strips = [e.line.buffer(e.width / 2.0 + 1.0, cap_style="flat") for e in cand]
    tree = STRtree(strips) if strips else None
    chains = []
    unread = 0
    for run in _walk(cand):
        xs, ss, es, hs, ts, spans = [], [], [], [], [], []
        base = 0.0
        for k, (eid, fwd) in enumerate(run):
            e = by_id[eid]
            xy, s, t = _stations(e.line, fwd)
            spans.append((eid, fwd, base, base + float(s[-1])))
            first = 0 if k == 0 else 1                       # the joint belongs to the edge before
            xs.append(xy[first:])
            ss.append(base + s[first:])
            ts.append(t[first:])
            es.append(np.full(len(s) - first, eid))
            hs.append(np.full(len(s) - first, e.width / 2.0))
            base += float(s[-1])
        xy, s, t = np.concatenate(xs), np.concatenate(ss), np.concatenate(ts)
        edge_of, half = np.concatenate(es), np.concatenate(hs)
        first_e, last_e = by_id[run[0][0]], by_id[run[-1][0]]
        ends = (first_e.a if run[0][1] else first_e.b, last_e.b if run[-1][1] else last_e.a)
        pad = float(half.max()) + 4.0
        win = store.window(xy[:, 0].min() - pad, xy[:, 1].min() - pad, xy[:, 0].max() + pad, xy[:, 1].max() + pad)
        seen, ground = _seen_along(win, xy, t, half)
        for i in range(len(xy)):
            e = by_id[int(edge_of[i])]
            if e.passage:                                # a gatehouse or a tower stands over the road
                seen[i] = np.nan
                continue
            for k in tree.query(Point(xy[i]), predicate="intersects"):
                o = cand[int(k)]                         # a road that passes under a higher bridge was not seen there
                if o.layer > e.layer and not {o.a, o.b} & {e.a, e.b}:
                    seen[i] = np.nan
                    break
        ok = np.isfinite(seen)
        gok = np.isfinite(ground)
        ground = np.interp(s, s[gok], ground[gok]) if gok.sum() >= 2 else np.zeros(len(s))
        readable = ok.sum() >= 2
        if readable:
            p = np.interp(s, s[ok], seen[ok])
            width = min(2 * int(round(MEDIAN_REACH / SAMPLE)) + 1, 2 * ((len(p) - 1) // 2) + 1)
            p = ndimage.median_filter(p, size=max(1, width), mode="nearest")
            p = ndimage.gaussian_filter1d(p, SMOOTH / SAMPLE, mode="nearest")
            steep = np.abs(np.diff(p)) / np.maximum(np.diff(s), 0.5) if len(p) > 1 else np.zeros(1)
            readable = float(steep.max()) <= STEEPEST and float((p - ground).max()) <= HIGHEST
        if not readable:
            p = ground.copy()
            unread += 1
        chains.append(Chain(number=len(chains), edges=run, nodes=ends, xy=xy, s=s, tan=t, edge_of=edge_of,
                            half=half, spans=spans, seen=seen, p=p, ground=ground, readable=bool(readable)))
    say("bridges: %d roads on bridges, %.1f km, read from the survey (%d could not be read)" % (
        len(chains), sum(c.length for c in chains) / 1000.0, unread))
    return chains


# ---- which bridges are decks, and where each meets the street ----------------------------------

@dataclass
class Deck:
    """One stretch of road that stands clear of the ground, with one height at every point of it."""
    number: int                          # from 1: edge.deck says which deck an edge lies on
    chains: list
    edges: list
    ranges: dict = field(default_factory=dict)      # chain -> [(from, to)]: the stretches of it that are deck
    caps: list = field(default_factory=list)        # where it takes over from a street: {"x","n","seam"}
    handovers: list = field(default_factory=list)   # [(node, x, n, reach)]: where it meets another deck
    stub_lines: list = field(default_factory=list)  # [(line, half the road's width)]: the street's last metres before the deck
    raw: Terrain = None                  # its heights on the grid as the roads on it give them
    field: Terrain = None                # and as built: fitted to the ground where it takes over from a street
    road: object = None
    walk: object = None                  # kerb and pavement
    parapet: object = None
    foot: object = None                  # all of it
    edge: object = None                  # the hairline outside it that its side faces hang in
    pit: object = None                   # where it is so near the ground that there is no ground under it
    skirt: object = None                 # the squares of the grid where its sides go down into the ground
    wall: object = None                  # the hairline that closes the block it stands on, under the deck
    posts: object = None                 # the piers at the block's corners, where that wall meets the deck's side
    wet: object = None                   # the river near it

    @property
    def name(self) -> str:
        return "d%d" % self.number


class _OnDeck:
    """Heights for what lies along a deck's road: the deck's where the deck is, the ground's
    where the street has not yet handed over to it."""

    def __init__(self, deck, terrain, foot):
        self.field, self.terrain, self.foot = deck.field, terrain, foot

    def y(self, x, n):
        x = np.asarray(x, dtype=np.float64)
        n = np.asarray(n, dtype=np.float64)
        out = np.array(self.terrain.y(x, n), dtype=np.float64)
        on = shapely.contains_xy(self.foot, x, n)
        if on.any():
            out[on] = self.field.y(x[on], n[on])
        return out

    def y1(self, x: float, n: float) -> float:
        return float(self.y(np.array([x]), np.array([n]))[0])


class Ground:
    """The ground as it is stood on: one surface, made of two.

    Nearly everywhere it is the upper ground: the ground as the bridges left it, brought up
    to their ends. A street that only passes a bridge by, under it or below its end, keeps the
    ground it had, which is the lower ground, inside its own strip. The two differ only at
    the corners of the cells such a strip runs through (active), so only there is a point
    looked for in the strips. Along a strip's edge (lines), just inside it, the ground comes
    down from the one to the other across a hairline FACE_RUN wide: a point on the edge itself
    is on the upper ground. Where the edge is the side of the block a deck stands on it is
    not one of those lines: the strip is the lower ground right up to the block, whose own
    side is the wall there.

    With tops (the shapes of the walls' tops, Decks.walls), it is the ground as its mesh is
    built: the same, with a wall standing on the upper side of the edge wherever the drop is
    more than a step. The wall is the ground pushed up: by `rise` on a top, and by less and
    less across the hairline round it. It answers as a Terrain does."""

    def __init__(self, upper, lower, strips, active, lines=None, tops=None):
        self.upper, self.lower, self.active = upper, lower, active
        # a point of a mesh on a strip's edge is a millimetre to one side of it or the other
        self.shape = strips.buffer(ON_LINE, quad_segs=1)
        shapely.prepare(self.shape)
        found = _lines_of(lines) if lines is not None else []
        self.line_tree = STRtree(found) if found else None
        self.tops = np.array(list(tops), dtype=object) if tops is not None and len(tops) else None
        self.top_tree = STRtree(list(self.tops)) if self.tops is not None else None
        self.rise = self.rising = None
        if self.tops is not None:
            apart = np.abs(upper.grid - lower.grid)
            crown = np.maximum(upper.grid, lower.grid) + PARAPET_H * np.clip((apart - WALL_MIN) / WALL_GROW, 0.0, 1.0)
            # on the grid, like the two grounds: a top is flat wherever they are
            self.rise = Terrain(upper.a0, upper.b0, crown - upper.grid)
            self.rising = _any_corner(self.rise.grid > 0.0)

    def _in_cells(self, cells, x, n):
        up = self.upper
        i = np.floor((x + ORIGIN_E) / CELL).astype(int) - up.a0
        j = np.floor((n + ORIGIN_N) / CELL).astype(int) - up.b0
        ok = (i >= 0) & (i < up.na - 1) & (j >= 0) & (j < up.nb - 1)
        out = np.zeros(x.shape, dtype=bool)
        out[ok] = cells[j[ok], i[ok]]
        return out

    def low_here(self, x, n):
        """True for the points in a strip, or on its edge, where the two grounds differ."""
        near = self._in_cells(self.active, x, n)
        out = np.zeros(x.shape, dtype=bool)
        if near.any():
            out[near] = shapely.contains_xy(self.shape, x[near], n[near])
        return out

    def y(self, x, n):
        x = np.asarray(x, dtype=np.float64)
        n = np.asarray(n, dtype=np.float64)
        shape = np.broadcast(x, n).shape
        x, n = np.broadcast_to(x, shape).ravel(), np.broadcast_to(n, shape).ravel()
        out = np.array(self.upper.y(x, n), dtype=np.float64)
        if self.top_tree is not None:
            k = np.nonzero(self._in_cells(self.rising, x, n))[0]
            if len(k):
                pts = shapely.points(x[k], n[k])
                pi, ti = self.top_tree.query(pts, predicate="dwithin", distance=FACE_RUN)
                if len(pi):
                    best = np.full(len(k), np.inf)
                    np.minimum.at(best, pi, shapely.distance(pts[pi], self.tops[ti]))
                    hit = np.isfinite(best)
                    out[k[hit]] += self.rise.y(x[k[hit]], n[k[hit]]) * (1.0 - _across(best[hit]))
        k = np.nonzero(self.low_here(x, n))[0]
        if len(k):
            low = self.lower.y(x[k], n[k])
            if self.line_tree is None:
                out[k] = low
            else:
                _i, dist = self.line_tree.query_nearest(shapely.points(x[k], n[k]), return_distance=True, all_matches=False)
                out[k] += (low - out[k]) * _across(dist)
        return out.reshape(shape)

    def y1(self, x: float, n: float) -> float:
        return float(self.y(np.array([x]), np.array([n]))[0])


class Decks:
    """Every deck of the map. Made by decide(); seat() and finish() fill in the heights and the shapes."""

    def __init__(self, chains, decks, supports, stubs, notes, joined=(), apart=()):
        self.chains = chains
        self.decks = decks
        self.supports = supports           # [{"poly", "xy", "p", "kind", "half"}]: where the ground is held up to a bridge's end,
                                           # kind "cap" under the end itself, "approach" and "ease" back along the streets
        self.stubs = stubs                 # strips of road on the ground where a bridge's own line leaves a junction
        self.upper = None                  # the ground brought up to the bridges' ends (seat()): a Terrain
        self.low = Polygon()               # the strips of the streets that keep their own ground (seat())
        self.low_pieces, self.low_tree = [], None
        self.low_active = None             # the cells where the ground in those strips is not the upper ground
        self.low_lines = None              # (the strips' edges where the two grounds differ, and where they differ by a wall's worth)
        self.walls, self.wall_trees = {}, {}   # where the ground's mesh is cut for the drop between the two grounds (finish())
        self.wall_lines = None                 # low_lines, less where a strip's edge is the side of a deck's block (finish())
        self.notes = notes
        self.joined = set(joined)          # junctions where a deck and a street meet
        self.apart = set(apart)            # junctions on a deck that a street passes under without meeting it
        self.deck_of = {eid: d.number for d in decks for eid in d.edges}
        self.tree = None
        self.pits = []
        self.pit_tree = None
        self.low_units = {}                # a building's number -> the decks it is under
        self.over_units = {}               # a building's number -> the decks it passes over
        self._wide, self._narrow, self._feet = {}, {}, {}
        self._ground = self._walled = None

    @property
    def by_number(self) -> dict:
        return {d.number: d for d in self.decks}

    def mark(self, net) -> None:
        """Write on every edge which deck it lies on. The decks are kept apart from the road network."""
        for e in net.edges:
            e.deck = self.deck_of.get(e.id, 0)

    def edge_numbers(self) -> set:
        return set(self.deck_of)

    def near(self, rect) -> list:
        if self.tree is None:
            return []
        return [self.decks[k] for k in sorted(int(k) for k in self.tree.query(box(*rect), predicate="intersects"))]

    def pits_near(self, rect) -> list:
        if self.pit_tree is None:
            return []
        return [self.pits[k] for k in sorted(int(k) for k in self.pit_tree.query(box(*rect), predicate="intersects"))]

    def clear_of(self, k: int, poly):
        """A building's outline with what a deck takes of it cut away: the road, wherever a
        deck's road crosses it, and the whole deck if the building is under it, not beside it.
        A part of a building that passes over the deck with room to drive under is left whole."""
        if self.tree is None:
            return poly
        from roads import BUILDING_GAP

        under = self.low_units.get(k, ())
        over = self.over_units.get(k, ())
        for j in sorted(int(j) for j in self.tree.query(poly, predicate="intersects")):
            d = self.decks[j]
            if d.number in over:
                continue
            if d.number in under:
                if d.number not in self._wide:
                    self._wide[d.number] = d.foot.buffer(0.5, quad_segs=2)
                poly = poly.difference(self._wide[d.number])
            else:
                if d.number not in self._narrow:
                    self._narrow[d.number] = d.road.buffer(BUILDING_GAP, quad_segs=2)
                poly = poly.difference(self._narrow[d.number])
            if poly.is_empty:
                break
        return poly

    def fields(self, terrain, decks) -> dict:
        """What a mesh's heights are measured from, by name: the ground, and each of these decks."""
        out = {"": terrain}
        for d in decks:
            out[d.name] = d.field
        return out

    def seat_state(self) -> dict:
        """What seat() worked out, to keep between runs."""
        up = self.upper
        return {"upper": None if up is None else (up.a0, up.b0, up.grid.astype(np.float32)),
                "low": self.low, "low_active": self.low_active, "low_lines": self.low_lines,
                "notes": {k: v for k, v in self.notes.items() if k in SEAT_NOTES}}

    def set_seat(self, state: dict) -> None:
        up = state["upper"]
        self.upper = None if up is None else Terrain(up[0], up[1], up[2])
        self.low, self.low_active, self.low_lines = state["low"], state["low_active"], state["low_lines"]
        self.low_pieces = _polys_of(self.low)
        self.low_tree = STRtree(self.low_pieces) if self.low_pieces else None
        self.notes.update(state["notes"])
        self._ground = self._walled = self.wall_lines = None

    def ground(self, terrain):
        """What everything that stands on the ground stands on. terrain: the lower ground,
        which is what seat() leaves in the terrain."""
        if self.upper is None or self.low_active is None or self.low.is_empty:
            return terrain
        if self._ground is None or self._ground.lower is not terrain:
            self._ground = Ground(self.upper, terrain, self.low, self.low_active, self._drop_lines())
        return self._ground

    def _drop_lines(self):
        lines = getattr(self, "wall_lines", None)
        return (lines if lines is not None else self.low_lines)[0]

    def far_ground(self, terrain):
        """The ground as it is drawn from far off, where nothing passes under anything."""
        return terrain if self.upper is None else self.upper

    def ground_fields(self, terrain) -> dict:
        """What the ground's mesh measures heights from: the ground, with its walls standing."""
        g = self.ground(terrain)
        tops = self.walls.get("top")
        if g is terrain or not tops:
            return {"": g}
        if getattr(self, "_walled", None) is None or self._walled.lower is not terrain:
            self._walled = Ground(self.upper, terrain, self.low, self.low_active, self._drop_lines(), tops=tops)
        return {"": self._walled}

    def walls_near(self, rect):
        """Where the ground's mesh is cut for the drop between the two grounds near a rectangle
        (ground.make_parts' walls): shapes by name, or None."""
        if not self.walls:
            return None
        region = box(*rect)
        out = {}
        for name, shapes in self.walls.items():
            tree = self.wall_trees.get(name)
            found = [] if tree is None else [shapes[int(k)] for k in sorted(int(k) for k in tree.query(region, predicate="intersects"))]
            out[name] = unary_union(found) if found else Polygon()
        return out if any(not g.is_empty for g in out.values()) else None

    def low_near(self, shape):
        """The strips that keep their own ground near a shape, as one shape."""
        if self.low_tree is None or shape.is_empty:
            return Polygon()
        found = [self.low_pieces[int(k)] for k in sorted(int(k) for k in self.low_tree.query(shape, predicate="intersects"))]
        return unary_union(found) if found else Polygon()

    def on(self, terrain, number: int):
        d = self.by_number.get(number)
        if d is None or d.field is None:
            return terrain
        if number not in self._feet:
            foot = d.foot.buffer(0.25, quad_segs=2)
            shapely.prepare(foot)
            self._feet[number] = foot
        return _OnDeck(d, terrain, self._feet[number])

    def along(self, terrain, decks) -> dict:
        """What lies along a road is measured from: the ground, or the road's deck where it is on it."""
        out = {"": terrain}
        for d in decks:
            out[d.name] = self.on(terrain, d.number)
        return out

    def height(self, terrain, edge, x, n):
        """How high a road is at points of the plan frame: on its deck, if it is on one there."""
        f = self.on(terrain, edge.deck) if edge.deck else terrain
        return f.y(np.asarray(x, dtype=np.float64), np.asarray(n, dtype=np.float64))

    def __getstate__(self):
        state = dict(self.__dict__)
        state["_feet"] = {}                # prepared shapes do not keep
        state["_ground"] = state["_walled"] = None
        return state


def _union_find(n):
    parent = list(range(n))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    return parent, find


def _along_street(net, edge, nid, want: float, on_deck):
    """The point `want` metres along a street from one of its ends, going on through plain bends."""
    left = want
    e, at = edge, nid
    for _ in range(4):
        line = e.line if e.a == at else LineString(list(e.line.coords)[::-1])
        if line.length >= left:
            p = line.interpolate(left)
            return p.x, p.y, want
        left -= line.length
        far = e.b if e.a == at else e.a
        onward = [net.edges[i] for i in net.nodes[far].edges
                  if i != e.id and net.edges[i].kind in ("drive", "ped") and i not in on_deck]
        if len(onward) != 1:
            p = line.interpolate(line.length)
            return p.x, p.y, want - left
        e, at = onward[0], far
    p = Point(e.line.coords[0] if e.a == at else e.line.coords[-1])
    return p.x, p.y, want - left


def _node_index(net, chain) -> dict:
    """Junction -> the samples of a chain that sit on it."""
    out = {}
    for eid, _f, s0, s1 in chain.spans:
        e = net.edges[eid]
        for nid, c in ((e.a, e.line.coords[0]), (e.b, e.line.coords[-1])):
            d = np.hypot(chain.xy[:, 0] - c[0], chain.xy[:, 1] - c[1])
            out.setdefault(nid, set()).add(int(np.argmin(d)))
    return {nid: sorted(v) for nid, v in out.items()}


def _junction_shape(net, nid, on_deck):
    """What the streets that meet a bridge at a junction take up of the ground there."""
    nd = net.nodes[nid]
    shapes, reach = [], 0.0
    for i in nd.edges:
        e = net.edges[i]
        if e.kind not in ("drive", "ped"):
            continue
        reach = max(reach, e.width / 2.0)
        if i not in on_deck:
            shapes.append(e.line.buffer(e.width / 2.0 + KERB_RUN, cap_style="flat", join_style="mitre", mitre_limit=1.6))
    shapes.append(_disc(nd.x, nd.n, reach + KERB_RUN))
    g = unary_union(shapes)
    shapely.prepare(g)
    return g


def _clear_after(chain, i: int, step: int, shape) -> float:
    """How far along a chain from sample i, going `step` (+1 or -1), a deck has to wait before
    its whole width is clear of the junction it leaves."""
    m = len(chain.s)
    j = i
    while 0 <= j < m:
        went = abs(float(chain.s[j] - chain.s[i]))
        if went >= CAP_MAX:
            return CAP_MAX
        h = float(chain.half[j]) + PAVE + PARAPET_W + 0.5
        t = chain.tan[j]
        a = (chain.xy[j, 0] + t[1] * h, chain.xy[j, 1] - t[0] * h)
        b = (chain.xy[j, 0] - t[1] * h, chain.xy[j, 1] + t[0] * h)
        if not shape.intersects(LineString([a, b])):
            return max(CAP_MIN, went + CAP_CLEAR)
        j += step
    return 1e9                                       # the chain ends first: none of it that way is deck


def _kept_ranges(net, chain, index, joined, on_deck) -> list:
    """The stretches of a chain that are deck: all of it but what lies in a junction with a street."""
    length = chain.length
    cuts = []
    for nid, found in index.items():
        if nid not in joined:
            continue
        shape = _junction_shape(net, nid, on_deck)
        for i in found:
            cuts.append((float(chain.s[i]) - _clear_after(chain, i, -1, shape),
                         float(chain.s[i]) + _clear_after(chain, i, +1, shape)))
    kept, at = [], 0.0
    for a, b in sorted(cuts):
        if a - at >= MIN_DECK:
            kept.append((at, a))
        at = max(at, b)
    if length - at >= MIN_DECK:
        kept.append((at, length))
    return kept


def _range_strips(net, chain, a: float, b: float, extra: float) -> list:
    """The stretch of a chain from a to b as strips `extra` wider each side than the carriageway:
    square where the stretch is cut off, round at the junctions along it and at the chain's own ends."""
    out, discs = [], set()
    length = chain.length
    for eid, fwd, s0, s1 in chain.spans:
        lo, hi = max(a, s0), min(b, s1)
        if hi - lo < 0.02:
            continue
        e = net.edges[eid]
        h = e.width / 2.0 + extra
        if lo <= s0 + 1e-6 and hi >= s1 - 1e-6:
            line = e.line
        else:
            t0, t1 = (lo - s0, hi - s0) if fwd else (s1 - hi, s1 - lo)
            line = substring(e.line, t0, t1)
        if line.geom_type != "LineString" or line.length < 0.02:
            continue
        out.append(line.buffer(h, cap_style="flat", join_style="mitre", mitre_limit=1.6))
        ends = ((e.a, e.line.coords[0], s0), (e.b, e.line.coords[-1], s1)) if fwd \
            else ((e.b, e.line.coords[-1], s0), (e.a, e.line.coords[0], s1))
        for nid, at, s in ends:
            inside = (s > a + 1e-6 or a <= 1e-6) and (s < b - 1e-6 or b >= length - 1e-6) and a - 1e-6 <= s <= b + 1e-6
            key = (nid, round(h, 3))
            if inside and key not in discs:
                discs.add(key)
                out.append(_disc(at[0], at[1], h))
    return out


def _point_at(chain, u: float):
    """(x, n, tangent, half the carriageway's width) at a distance along a chain."""
    j = int(np.clip(np.searchsorted(chain.s, u), 0, len(chain.s) - 1))
    return (float(np.interp(u, chain.s, chain.xy[:, 0])), float(np.interp(u, chain.s, chain.xy[:, 1])),
            chain.tan[j], float(chain.half[j]))


def _runs_on(net, edge, nid, on_deck, height: float, store) -> bool:
    """True if the survey's surface model has a street running on from a bridge's end at the
    bridge's height, whatever its ground model says: the road as it was seen from the air,
    followed out from the junction, with no step in it."""
    if store is None:
        return False
    spans, _forks = _street_route(net, edge, nid, on_deck)
    xs, ss, ts, hs = [], [], [], []
    for k, (eid, fwd, s0, _s1) in enumerate(spans):
        e = net.edges[eid]
        xy, s, t = _stations(e.line, fwd)
        first = 0 if k == 0 else 1
        xs.append(xy[first:])
        ss.append(s0 + s[first:])
        ts.append(t[first:])
        hs.append(np.full(len(s) - first, e.width / 2.0))
        if s0 + e.line.length >= JOIN_ALONG + 2.0 * SAMPLE:
            break
    xy, s, tan, half = np.concatenate(xs), np.concatenate(ss), np.concatenate(ts), np.concatenate(hs)
    sel = s <= JOIN_ALONG + 2.0 * SAMPLE
    xy, s, tan, half = xy[sel], s[sel], tan[sel], half[sel]
    if len(s) < 4 or s[-1] < 0.5 * JOIN_ALONG:
        return False
    pad = float(half.max()) + 4.0
    win = store.window(xy[:, 0].min() - pad, xy[:, 1].min() - pad, xy[:, 0].max() + pad, xy[:, 1].max() + pad)
    seen, _low = _seen_along(win, xy, tan, half)
    ok = np.isfinite(seen)
    if ok.sum() < 0.7 * len(s):
        return False
    read = np.interp(s, s[ok], seen[ok])
    read = ndimage.median_filter(read, size=min(9, 2 * ((len(read) - 1) // 2) + 1), mode="nearest")
    last = height
    for k in range(len(s)):
        if abs(float(read[k]) - last) > STEEPEST * (float(s[k] - s[k - 1]) if k else 0.0) + 0.3:
            return False
        last = float(read[k])
    return abs(last - height) <= JOIN_STEP + JOIN_SLOPE * float(s[-1])


def _leaves(e, nid):
    """Which way an edge runs as it leaves one of its ends."""
    c = np.asarray(e.line.coords)[:, :2]
    if e.a != nid:
        c = c[::-1]
    for k in range(1, len(c)):
        d = c[k] - c[0]
        if float(np.hypot(*d)) > 0.05:
            return d / float(np.hypot(*d))
    return np.array([1.0, 0.0])


def _street_route(net, edge, nid, on_deck):
    """A street followed from a junction, straight on at every fork, as far as APPROACH_MAX.
    Returns (spans [(edge number, forward, from, to)], forks [(node, how far along)])."""
    spans, forks = [], []
    t = 0.0
    e, at = edge, nid
    used = {edge.id}
    while True:
        fwd = e.a == at
        spans.append((e.id, fwd, t, t + e.line.length))
        t += e.line.length
        far = e.b if fwd else e.a
        onward = [net.edges[i] for i in net.nodes[far].edges
                  if i not in used and i not in on_deck and net.edges[i].kind in ("drive", "ped")
                  and net.edges[i].a != net.edges[i].b]
        if t >= APPROACH_MAX or not onward:
            if onward:
                forks.append((far, t))
            break
        arriving = -_leaves(e, far)
        best = max(onward, key=lambda o: (float(arriving @ _leaves(o, far)), -o.id))
        forks.append((far, t))
        if float(arriving @ _leaves(best, far)) < math.cos(math.radians(APPROACH_TURN)):
            break
        e, at = best, far
        used.add(e.id)
    return spans, forks


def _approaches(net, ups, joined, on_deck, node_height, terrain, store) -> tuple:
    """The ground along the streets that run up to a deck. Back from the bridge the ground is
    held to the road the survey's surface model saw, for as long as that is credibly a road
    and stands above the ground model; from there, and along every side street, what is left
    of the difference is eased away. Returns (supports, how many streets were held, the
    longest stretch held, the most any street was lifted by)."""
    supports = []
    held_streets, longest, most = 0, 0.0, 0.0
    routes = set()
    ease = []                                                 # (junction, what is left to ease away there, edges not to go back along)
    for nid in sorted(joined):
        p0 = node_height(nid)
        if p0 is None:
            continue
        nd = net.nodes[nid]
        for g in sorted((net.edges[i] for i in nd.edges if i not in on_deck and net.edges[i].kind in ("drive", "ped")
                         and net.edges[i].a != net.edges[i].b), key=lambda e: e.id):
            spans, forks = _street_route(net, g, nid, on_deck)
            xs, ss, ts, hs = [], [], [], []
            for k, (eid, fwd, s0, _s1) in enumerate(spans):
                e = net.edges[eid]
                xy, s, t = _stations(e.line, fwd)
                first = 0 if k == 0 else 1
                xs.append(xy[first:])
                ss.append(s0 + s[first:])
                ts.append(t[first:])
                hs.append(np.full(len(s) - first, e.width / 2.0))
            xy, s, tan, half = np.concatenate(xs), np.concatenate(ss), np.concatenate(ts), np.concatenate(hs)
            was = terrain.y(xy[:, 0], xy[:, 1])
            read = None
            if store is not None and len(xy) >= 3:
                pad = float(half.max()) + 4.0
                win = store.window(xy[:, 0].min() - pad, xy[:, 1].min() - pad, xy[:, 0].max() + pad, xy[:, 1].max() + pad)
                seen, _low = _seen_along(win, xy, tan, half)
                ok = np.isfinite(seen)
                if ok.sum() >= 2:
                    read = np.interp(s, s[ok], seen[ok])
                    read = ndimage.median_filter(read, size=min(9, 2 * ((len(read) - 1) // 2) + 1), mode="nearest")
            g_h = np.zeros(len(s))
            k, last = 0, p0
            if read is not None:
                while k < len(s):
                    step = STEEPEST * (float(s[k] - s[k - 1]) if k else 0.0) + 0.3
                    if abs(float(read[k]) - last) > step or float(read[k] - was[k]) <= HOLD_NEED:
                        break
                    g_h[k] = last = float(read[k])
                    k += 1
            held_to = float(s[k - 1]) if k else 0.0
            if k < len(s):
                left = last - float(was[k])
                run = float(np.clip(EASE_PER_M * abs(left), EASE_MIN, EASE_MAX))
                g_h[k:] = was[k:] + left * (1.0 - _smoothstep((s[k:] - s[k]) / run))
                end = float(s[k]) + run
            else:
                end = float(s[-1])
            if len(g_h) >= 5:
                soft = ndimage.gaussian_filter1d(g_h, 2.0, mode="nearest")
                w = _smoothstep(s / 8.0)
                g_h = g_h * (1.0 - w) + soft * w
            lift = g_h - was
            if float(np.abs(lift).max()) < 0.05:
                continue
            sel = s <= end + SAMPLE
            if sel.sum() >= 2:
                supports.append({"poly": LineString(xy[sel]).buffer(float(half[sel].max()) + SUPPORT_SIDE, quad_segs=3),
                                 "xy": xy[sel].copy(), "p": g_h[sel].copy(), "kind": "approach",
                                 "half": float(half[sel].max())})
            if k:
                held_streets += 1
                longest = max(longest, held_to)
            most = max(most, float(np.abs(lift).max()))
            mine = {eid for eid, _f, _a, _b in spans}
            routes |= mine
            for far, t in forks:
                if t <= end:
                    ease.append((far, float(np.interp(t, s, lift)), mine))
    # what is left where a side street joins: eased away along it, and along what it leads to
    import heapq

    done = set(routes)
    for source, left, mine in sorted(ease, key=lambda q: (-abs(q[1]), q[0])):
        if abs(left) < 0.05:
            continue
        run = float(np.clip(EASE_PER_M * abs(left), EASE_MIN, EASE_MAX))
        heap = [(0.0, source)]
        reached = {}
        while heap:
            dist, at = heapq.heappop(heap)
            if at in reached or dist >= run:
                continue
            reached[at] = dist
            for i in sorted(net.nodes[at].edges):
                e = net.edges[i]
                if i in done or i in on_deck or e.kind not in ("drive", "ped") or e.a == e.b:
                    continue
                done.add(i)
                xy, s, _t = _stations(e.line, e.a == at)
                sel = dist + s <= run + SAMPLE
                if sel.sum() >= 2:
                    was = terrain.y(xy[sel, 0], xy[sel, 1])
                    supports.append({"poly": LineString(xy[sel]).buffer(e.width / 2.0 + SUPPORT_SIDE, quad_segs=3),
                                     "xy": xy[sel].copy(),
                                     "p": was + left * (1.0 - _smoothstep((dist + s[sel]) / run)),
                                     "kind": "ease", "half": e.width / 2.0})
                heapq.heappush(heap, (dist + e.line.length, e.b if e.a == at else e.a))
    return supports, held_streets, longest, most


def decide(net, chains, terrain, waters=(), store=None, log=None) -> Decks:
    """Which bridges are built as decks. terrain: a first ground, worked out with nothing held up.
    store: the survey, for the roads that run up to the bridges.
    Marks every edge of a deck (edge.deck) and returns the decks, with heights and shapes still to come."""
    say = log or (lambda _text: None)
    for e in net.edges:
        e.deck = 0
    notes = {"bridges_read": len(chains), "bridges_not_read": sum(1 for c in chains if not c.readable)}
    index = {c.number: _node_index(net, c) for c in chains}
    at = {}
    for c in chains:
        for nid in index[c.number]:
            at.setdefault(nid, set()).add(c.number)
    parent, find = _union_find(len(chains))
    for cs in at.values():
        cs = sorted(cs)
        for o in cs[1:]:
            parent[find(o)] = find(cs[0])
    clear = [float((c.p - terrain.y(c.xy[:, 0], c.xy[:, 1])).max()) if c.readable else -1.0 for c in chains]
    stands = {}
    for c in chains:
        stands[find(c.number)] = max(stands.get(find(c.number), -1.0), clear[c.number])
    up = {c.number for c in chains if stands[find(c.number)] >= MIN_CLEAR}
    notes["bridges_standing_clear"] = len(up)
    # a road that could not be read, on a bridge that could: a straight line between its ends
    for k in sorted(up):
        c = chains[k]
        if c.readable:
            continue
        ends = []
        for nid, j in ((c.nodes[0], 0), (c.nodes[1], len(c.p) - 1)):
            seen = [float(chains[o].p[i]) for o in at.get(nid, ()) if o in up and chains[o].readable
                    for i in index[o].get(nid, ())]
            ends.append(float(np.mean(seen)) if seen else float(terrain.y1(c.xy[j, 0], c.xy[j, 1])))
        c.p = np.interp(c.s, [0.0, max(c.length, 0.01)], ends)

    def on_deck_now():
        return {eid for k in up for eid, _f in chains[k].edges}

    def node_height(nid):
        seen = [float(chains[k].p[i]) for k in at.get(nid, ()) if k in up for i in index[k].get(nid, ())]
        return float(np.mean(seen)) if seen else None

    by_survey = set()

    def joined_now(on_deck):
        """The junctions where a street comes up to a deck, and those where one only passes under."""
        joined, apart = set(), {}
        by_survey.clear()
        for nid in sorted({nid for k in up for nid in index[k]}):
            nd = net.nodes[nid]
            street = [net.edges[i] for i in nd.edges if i not in on_deck and net.edges[i].kind in ("drive", "ped")]
            if not street:
                continue
            p_here = node_height(nid)
            meets = False
            for g in street:
                gx, gn, went = _along_street(net, g, nid, JOIN_ALONG, on_deck)
                if abs(float(terrain.y1(gx, gn)) - p_here) <= JOIN_STEP + JOIN_SLOPE * went:
                    meets = True
                elif _runs_on(net, g, nid, on_deck, p_here, store):
                    # the ground model has a hole where this street stands on arches of its own
                    meets = True
                    by_survey.add(nid)
            if meets:
                joined.add(nid)
            else:
                apart[nid] = round(p_here - float(terrain.y1(nd.x, nd.n)), 1)
        return joined, apart

    # a bridge so short that the junctions at its ends leave no room for a deck stays a street
    ranges = {}
    for _ in range(8):
        on_deck = on_deck_now()
        joined, apart = joined_now(on_deck)
        ranges = {k: _kept_ranges(net, chains[k], index[k], joined, on_deck) for k in sorted(up)}
        gone = [k for k in ranges if not ranges[k]]
        if not gone:
            break
        up -= set(gone)
    on_deck = on_deck_now()
    joined, apart = joined_now(on_deck)
    ranges = {k: _kept_ranges(net, chains[k], index[k], joined, on_deck) for k in sorted(up)}
    up = {k for k in up if ranges[k]}
    on_deck = on_deck_now()
    notes["bridges_built_as_decks"] = len(up)
    notes["bridges_built_on_the_ground"] = len(chains) - len(up)
    notes["streets_that_join_a_bridge_on_the_surveys_word"] = len(by_survey)
    if not up:
        return Decks(chains, [], [], [], notes)
    ups = [chains[k] for k in sorted(up)]

    # roads side by side at different heights cannot share a deck: its heights are one grid
    trees = {c.number: cKDTree(c.xy) for c in ups}
    conflict, beside = set(), set()
    for i, a in enumerate(ups):
        for b in ups[i + 1:]:
            if a.xy[:, 0].max() + 40 < b.xy[:, 0].min() or b.xy[:, 0].max() + 40 < a.xy[:, 0].min() \
                    or a.xy[:, 1].max() + 40 < b.xy[:, 1].min() or b.xy[:, 1].max() + 40 < a.xy[:, 1].min():
                continue
            most = 2.0 * (PAVE + PARAPET_W) + MIX_REACH
            near = 0
            clash = False
            for k, hits in enumerate(trees[b.number].query_ball_point(a.xy, float(a.half.max() + b.half.max()) + most)):
                for j in hits:
                    d = b.xy[j] - a.xy[k]
                    if abs(float(d @ a.tan[k])) > BESIDE:
                        continue
                    gap = float(np.hypot(*d)) - float(a.half[k] + b.half[j])
                    if gap > most:
                        continue
                    if abs(float(a.p[k] - b.p[j])) > SAME_DECK:
                        clash = True
                    elif gap <= 1.0:
                        near += 1
            if clash:
                conflict.add((a.number, b.number))
            elif near >= 3:
                beside.add((a.number, b.number))
    parent, find = _union_find(len(chains))
    members = {c.number: [c.number] for c in ups}

    def join(i, j):
        ri, rj = find(i), find(j)
        if ri == rj or any((min(x, y), max(x, y)) in conflict for x in members[ri] for y in members[rj]):
            return
        parent[rj] = ri
        members[ri] += members.pop(rj)

    size = {c.number: float(c.half.mean() * 2.0 * c.length) for c in ups}
    pairs = set(beside)
    for cs in at.values():
        cs = sorted(x for x in cs if x in up)
        pairs.update((cs[i], cs[j]) for i in range(len(cs)) for j in range(i + 1, len(cs)))
    for i, j in sorted(pairs, key=lambda q: (-max(size[q[0]], size[q[1]]), -min(size[q[0]], size[q[1]]), q)):
        join(i, j)
    decks = []
    for root in sorted(members, key=lambda r: min(members[r])):
        number = len(decks) + 1
        mine = sorted(members[root])
        edges = []
        for k in mine:
            chains[k].deck = number
            for eid, _f in chains[k].edges:
                net.edges[eid].deck = number
                edges.append(eid)
        decks.append(Deck(number=number, chains=mine, edges=edges, ranges={k: ranges[k] for k in mine}))
    by_number = {d.number: d for d in decks}
    notes["decks"] = len(decks)
    notes["roads_beside_each_other_at_other_heights"] = len(conflict)

    # where each deck takes over from a street, the street's strip up to there, and the ground held up under both
    stubs, supports = [], []
    for c in ups:
        d = by_number[c.deck]
        length = c.length
        at_s = 0.0
        gaps = []
        for a, b in ranges[c.number]:
            if a > 1e-6:
                gaps.append((at_s, a))
            at_s = b
        if length - at_s > 1e-6:
            gaps.append((at_s, length))
        for a, b in ranges[c.number]:
            for u, into in ((a, 1.0), (b, -1.0)):
                if u <= 1e-6 or u >= length - 1e-6:
                    continue
                x, n, t, half = _point_at(c, u)
                h = half + PAVE + PARAPET_W + 0.5
                d.caps.append({"x": x, "n": n, "into": (float(t[0] * into), float(t[1] * into)),
                               "seam": LineString([(x + t[1] * h, n - t[0] * h), (x - t[1] * h, n + t[0] * h)])})
        for a, b in gaps:
            if b - a > 0.05:
                pa, pb = _point_at(c, a), _point_at(c, b)
                inner = (c.s > a + 0.01) & (c.s < b - 0.01)
                d.stub_lines.append((LineString([(pa[0], pa[1])] + [tuple(q) for q in c.xy[inner]] + [(pb[0], pb[1])]),
                                     max(pa[3], pb[3])))
            lo = a - (UNDER_CAP if a > 1e-6 else 0.0)
            hi = b + (UNDER_CAP if b < length - 1e-6 else 0.0)
            stubs += _range_strips(net, c, max(0.0, lo), min(length, hi), 0.0)
            lo = a - (SUPPORT_ON if a > 1e-6 else 0.0)
            hi = b + (SUPPORT_ON if b < length - 1e-6 else 0.0)
            sel = (c.s >= lo - 1e-6) & (c.s <= hi + 1e-6)
            if sel.sum() < 2:
                continue
            # The river gives way here: a bridge's end stands on its abutment, whatever the map's
            # water says. A street that passes under does not: seat() gives it its own ground back.
            poly = LineString(c.xy[sel]).buffer(float(c.half[sel].max()) + PAVE + PARAPET_W + SUPPORT_SIDE, cap_style="flat")
            if not poly.is_empty:
                supports.append({"poly": poly, "xy": c.xy[sel].copy(), "p": c.p[sel].copy(), "kind": "cap",
                                 "half": float(c.half[sel].max())})
    more, held_streets, longest, most = _approaches(net, ups, joined, on_deck, node_height, terrain, store)
    supports += more
    notes["streets_held_up_to_the_road_the_survey_saw"] = held_streets
    notes["longest_stretch_held_up_m"] = round(longest, 0)
    notes["most_a_street_was_lifted_to_meet_a_bridge_m"] = round(most, 1)
    for nid in sorted({nid for c in ups for nid in index[c.number]} - joined):
        nd = net.nodes[nid]
        here = sorted({net.edges[i].deck for i in nd.edges if net.edges[i].deck})
        if len(here) > 1:
            reach = max(net.edges[i].width for i in nd.edges if net.edges[i].deck) / 2.0 + PAVE + PARAPET_W + 0.5
            for k in here:
                by_number[k].handovers.append((nid, nd.x, nd.n, reach))
    free = []
    for c in ups:
        for nid, j in ((c.nodes[0], 0), (c.nodes[1], len(c.p) - 1)):
            if nid in joined or sum(1 for i in net.nodes[nid].edges if net.edges[i].deck) != 1:
                continue
            free.append({"node": int(nid), "x": round(float(c.xy[j, 0]), 1), "n": round(float(c.xy[j, 1]), 1),
                         "above_ground_m": round(float(c.p[j] - terrain.y1(c.xy[j, 0], c.xy[j, 1])), 1)})
    notes["places_a_deck_takes_over_from_a_street"] = sum(len(d.caps) for d in decks)
    notes["ends_in_the_air"] = free
    notes["streets_that_pass_under_a_deck_where_the_map_joins_them"] = [
        {"node": int(n), "below_m": h} for n, h in sorted(apart.items())]
    say("bridges: %d stand clear of the ground: %d are built, as %d decks; the other %d are streets on the ground" % (
        notes["bridges_standing_clear"], len(up), len(decks), len(chains) - len(up)))
    if free:
        say("bridges: %d ends of decks meet no street" % len(free))
    say("bridges: %d streets that run up to a bridge held up to the road the survey saw, for up to %.0f m; the most any was lifted is %.1f m" % (
        held_streets, longest, most))
    out = Decks(chains, decks, supports, stubs, notes, joined, apart)
    level(out, net)
    return out


# ---- heights on the grid, and the shapes --------------------------------------------------------

def _splat(xy, p, a0: int, b0: int, na: int, nb: int):
    """Readings spread over grid points a0.., b0..: (sum of weight x height, sum of weight), each (nb, na)."""
    num = np.zeros((nb, na))
    den = np.zeros((nb, na))
    fa = (xy[:, 0] + ORIGIN_E) / CELL - a0
    fb = (xy[:, 1] + ORIGIN_N) / CELL - b0
    ia, ib = np.round(fa).astype(int), np.round(fb).astype(int)
    for da in range(-FIELD_CELLS, FIELD_CELLS + 1):
        for db in range(-FIELD_CELLS, FIELD_CELLS + 1):
            aa, bb = ia + da, ib + db
            ok = (aa >= 0) & (aa < na) & (bb >= 0) & (bb < nb)
            w = np.exp(-((aa - fa) ** 2 + (bb - fb) ** 2) * (CELL * CELL) / (FIELD_SIGMA * FIELD_SIGMA))
            np.add.at(num, (bb[ok], aa[ok]), (w * p)[ok])
            np.add.at(den, (bb[ok], aa[ok]), w[ok])
    return num, den


def _disc(x: float, n: float, radius: float) -> Polygon:
    from roads import _disc as road_disc
    return road_disc(x, n, radius)


def _clean(g, least: float = 0.05):
    """A shape on the mesh's grid, without the crumbs."""
    if g is None or g.is_empty:
        return Polygon()
    g = on_grain(g)
    keep = [p for p in (g.geoms if hasattr(g, "geoms") else [g])
            if p.geom_type == "Polygon" and p.area >= least]
    return unary_union(keep) if keep else Polygon()


def _polys_of(g) -> list:
    if g is None or g.is_empty:
        return []
    if g.geom_type == "Polygon":
        return [g]
    return [q for q in getattr(g, "geoms", []) if q.geom_type == "Polygon" and not q.is_empty]


def _lines_of(g) -> list:
    if g is None or g.is_empty:
        return []
    if g.geom_type in ("LineString", "LinearRing"):
        return [g]
    return [q for q in getattr(g, "geoms", []) if q.geom_type in ("LineString", "LinearRing") and not q.is_empty]


def _squares(f, mask):
    """The squares of a grid where a mask is set, as one shape."""
    jj, ii = np.nonzero(mask)
    if not len(jj):
        return Polygon()
    x0 = (f.a0 + ii) * CELL - ORIGIN_E
    n0 = (f.b0 + jj) * CELL - ORIGIN_N
    return unary_union(shapely.box(x0, n0, x0 + CELL, n0 + CELL))


def level(decks: Decks, net) -> None:
    """How high every deck is at each point of the grid, from the heights read along the roads
    on it, before any of it is fitted to the ground (Deck.raw)."""
    chains = decks.chains
    ends = {}
    for d in decks.decks:
        for k in d.chains:
            for nid in chains[k].nodes:
                ends[nid] = ends.get(nid, 0) + 1
    samples = {}
    for d in decks.decks:
        xs, ps, hs = [], [], []
        for k in d.chains:
            c = chains[k]
            xs.append(c.xy)
            ps.append(c.p)
            hs.append(c.half)
            # past an end that nothing else on a deck runs on from, the heights run straight on
            # a little way, so that the grid points round the end are not pulled toward the middle
            for j, out in ((0, -1.0), (len(c.s) - 1, 1.0)):
                if ends.get(c.nodes[0 if j == 0 else 1], 0) != 1 or len(c.s) < 3:
                    continue
                inner = int(np.argmin(np.abs(c.s - (c.s[j] - out * 12.0))))
                run = abs(float(c.s[inner] - c.s[j]))
                slope = 0.0 if run < 1.0 else float(np.clip((c.p[j] - c.p[inner]) / run, -END_SLOPE, END_SLOPE))
                far = SAMPLE * np.arange(1, int(FIELD_CELLS * CELL / SAMPLE) + 1)
                xs.append(c.xy[j][None, :] + out * c.tan[j][None, :] * far[:, None])
                ps.append(c.p[j] + slope * far)
                hs.append(np.full(len(far), c.half[j]))
        samples[d.number] = (np.concatenate(xs), np.concatenate(ps), np.concatenate(hs))

    # where two decks meet, both take the same heights: those of all the roads that meet there
    joint = {}
    for d in decks.decks:
        for nid, x, n, reach in d.handovers:
            if nid in joint:
                continue
            here = sorted({e.deck for e in (net.edges[i] for i in net.nodes[nid].edges) if e.deck})
            r = reach + SEAM_REACH + BLEND
            a0 = int(math.floor((x - r + ORIGIN_E) / CELL))
            b0 = int(math.floor((n - r + ORIGIN_N) / CELL))
            na = int(math.ceil((x + r + ORIGIN_E) / CELL)) - a0 + 1
            nb = int(math.ceil((n + r + ORIGIN_N) / CELL)) - b0 + 1
            xy = np.concatenate([samples[k][0] for k in here])
            p = np.concatenate([samples[k][1] for k in here])
            num, den = _splat(xy, p, a0, b0, na, nb)
            east = (a0 + np.arange(na)) * CELL - ORIGIN_E
            north = (b0 + np.arange(nb)) * CELL - ORIGIN_N
            dist = np.hypot(east[None, :] - x, north[:, None] - n)
            u = 1.0 - _smoothstep((dist - (reach + SEAM_REACH)) / BLEND)
            u[den < 1e-9] = 0.0
            joint[nid] = (a0, b0, np.where(den > 1e-9, num / np.maximum(den, 1e-9), 0.0), u)

    for d in decks.decks:
        xy, p, half = samples[d.number]
        pad = float(half.max()) + PAVE + PARAPET_W + 4.0 * CELL
        a0 = int(math.floor((xy[:, 0].min() - pad + ORIGIN_E) / CELL))
        b0 = int(math.floor((xy[:, 1].min() - pad + ORIGIN_N) / CELL))
        na = int(math.ceil((xy[:, 0].max() + pad + ORIGIN_E) / CELL)) - a0 + 1
        nb = int(math.ceil((xy[:, 1].max() + pad + ORIGIN_N) / CELL)) - b0 + 1
        num, den = _splat(xy, p, a0, b0, na, nb)
        east = (a0 + np.arange(na)) * CELL - ORIGIN_E
        north = (b0 + np.arange(nb)) * CELL - ORIGIN_N
        ee, nn = np.meshgrid(east, north)
        grid = np.where(den > 1e-9, num / np.maximum(den, 1e-9), np.nan)
        if np.isnan(grid).any():
            miss = np.isnan(grid)
            _d, k = cKDTree(xy).query(np.stack([ee[miss], nn[miss]], axis=1))
            grid[miss] = p[k]
        total = np.zeros_like(grid)
        weight = np.zeros_like(grid)
        rest = np.ones_like(grid)
        for nid, _x, _n, _reach in d.handovers:
            ja, jb, values, u = joint[nid]
            ca0, cb0 = max(a0, ja), max(b0, jb)
            ca1, cb1 = min(a0 + na, ja + u.shape[1]), min(b0 + nb, jb + u.shape[0])
            if ca1 <= ca0 or cb1 <= cb0:
                continue
            mine = (slice(cb0 - b0, cb1 - b0), slice(ca0 - a0, ca1 - a0))
            theirs = (slice(cb0 - jb, cb1 - jb), slice(ca0 - ja, ca1 - ja))
            total[mine] += u[theirs] * values[theirs]
            weight[mine] += u[theirs]
            rest[mine] *= 1.0 - u[theirs]
        d.raw = Terrain(a0, b0, (total + rest * grid) / (weight + rest))


SEAT_NOTES = ("grid_points_of_the_ground_moved_to_meet_a_deck", "most_any_was_moved_m", "where_the_most_was",
              "streets_given_their_own_ground_back_m", "most_a_street_was_given_back_m", "where_that_was",
              "walls_between_the_two_grounds_m", "places_such_a_street_runs_into_one_that_goes_up_to_a_bridge")


def seat(decks: Decks, net, terrain, first=None, log=None, sources=None) -> dict:
    """The ground brought to the decks, and given back to the streets that only pass them.

    At every grid point that the triangles along a line where a deck takes over from a street
    use, and under the street's last metres before that line, the ground takes the deck's own
    height; round about, it is eased back to what it was. So the road is one smooth surface
    from the street onto the deck, and it is the ground that gives, not the road. That is the
    upper ground, and a copy of it is kept (Decks.upper).

    A street that passes under the bridge there, or runs by below its end, was never meant to
    move. Along its strip it gets back the ground it had before anything was held up (first),
    and that is what terrain holds when this is done. sources: ground.Sources with its water
    worked out, which keeps its own ground too. Changes terrain.grid; returns what it did."""
    say = log or (lambda _text: None)
    if first is not None and decks.decks:
        # Holding a street up changes what the ground is worked out from, and under buildings
        # and water, where the survey's ground is not believed, that carries a long way: a
        # river's bank 150 m from a bridge came out half a metre higher. The ground is only
        # meant to move near the bridges, so only there is it let.
        near = _from_the_bridges(decks, terrain)
        keep = 1.0 - _smoothstep((near - MOVE_NEAR) / MOVE_FADE)
        terrain.grid = first.grid + keep * (terrain.grid - first.grid)
    moved, most, where = 0, 0.0, None
    for d in decks.decks:
        if not d.caps or d.raw is None:
            continue
        f = d.raw
        ee, nn = np.meshgrid((f.a0 + np.arange(f.na)) * CELL - ORIGIN_E, (f.b0 + np.arange(f.nb)) * CELL - ORIGIN_N)
        pts = shapely.points(ee.ravel(), nn.ravel())
        beyond = shapely.distance(pts, unary_union([c["seam"] for c in d.caps])) - SEAM_REACH
        for line, half in d.stub_lines:
            beyond = np.minimum(beyond, shapely.distance(pts, line) - (half + SEAM_REACH))
        w = (1.0 - _smoothstep(beyond / SEAT_FADE)).reshape(f.grid.shape)
        ia = f.a0 + np.arange(f.na) - terrain.a0
        ib = f.b0 + np.arange(f.nb) - terrain.b0
        ok_a, ok_b = (ia >= 0) & (ia < terrain.na), (ib >= 0) & (ib < terrain.nb)
        if not ok_a.any() or not ok_b.any():
            continue
        theirs = np.ix_(ib[ok_b], ia[ok_a])
        mine = np.ix_(np.where(ok_b)[0], np.where(ok_a)[0])
        was = terrain.grid[theirs]
        now = was + w[mine] * (f.grid[mine] - was)
        change = np.abs(now - was)
        moved += int((change > 0.005).sum())
        if float(change.max()) > most:
            most = float(change.max())
            jb, ja = np.unravel_index(int(np.argmax(change)), change.shape)
            where = {"deck": d.number, "x": round(float(ee[np.where(ok_b)[0][jb], np.where(ok_a)[0][ja]]), 1),
                     "n": round(float(nn[np.where(ok_b)[0][jb], np.where(ok_a)[0][ja]]), 1)}
        terrain.grid[theirs] = now
    out = {"grid_points_of_the_ground_moved_to_meet_a_deck": moved, "most_any_was_moved_m": round(most, 2),
           "where_the_most_was": where}
    # from here on every height is one the terrain's file can hold, so that a run that reads the
    # two grounds back finds them equal exactly where this one left them equal
    terrain.grid = terrain.grid.astype(np.float32).astype(np.float64)
    decks.upper = Terrain(terrain.a0, terrain.b0, terrain.grid.copy())
    decks.low, decks.low_pieces, decks.low_tree = Polygon(), [], None
    decks.low_active, decks.low_lines, decks._ground, decks._walled = None, None, None, None
    if first is not None and decks.decks:
        out.update(_give_back(decks, net, terrain, first, say, sources))
    decks.notes.update(out)
    return out


def _from_the_bridges(decks: Decks, f):
    """How far each point of a grid is from anywhere the ground is moved on purpose: where
    it is held up, and where a deck takes over from a street."""
    shapes = [sup["poly"] for sup in decks.supports if not sup["poly"].is_empty]
    for d in decks.decks:
        shapes += [c["seam"].buffer(SEAM_REACH, quad_segs=3) for c in d.caps]
        shapes += [line.buffer(half + SEAM_REACH, quad_segs=3) for line, half in d.stub_lines]
    if not shapes:
        return np.full((f.nb, f.na), 1e9)
    cells = _cells_touched(f, unary_union(shapes))
    return ndimage.distance_transform_edt(~_corners(cells)) * CELL


def _stretch(chain, a: float, b: float) -> LineString:
    """A chain's own line from a to b along it."""
    pa, pb = _point_at(chain, a), _point_at(chain, b)
    inner = (chain.s > a + 0.01) & (chain.s < b - 0.01)
    return LineString([(pa[0], pa[1])] + [tuple(q) for q in chain.xy[inner]] + [(pb[0], pb[1])])


def _any_corner(points):
    """Cells, from grid points: True where any corner of the cell is."""
    return points[:-1, :-1] | points[:-1, 1:] | points[1:, :-1] | points[1:, 1:]


def _most_corner(values):
    return np.maximum(np.maximum(values[:-1, :-1], values[:-1, 1:]), np.maximum(values[1:, :-1], values[1:, 1:]))


def _corners(cells):
    """Grid points, from cells: True at every corner of a cell that is."""
    out = np.zeros((cells.shape[0] + 1, cells.shape[1] + 1), dtype=bool)
    out[:-1, :-1] |= cells
    out[:-1, 1:] |= cells
    out[1:, :-1] |= cells
    out[1:, 1:] |= cells
    return out


def _cells_touched(f, shape):
    """The cells of a grid that a shape reaches into."""
    out = np.zeros((f.nb - 1, f.na - 1), dtype=bool)
    for q in _polys_of(shape):
        x0, n0, x1, n1 = q.bounds
        i0 = max(0, int(math.floor((x0 + ORIGIN_E) / CELL)) - f.a0)
        i1 = min(f.na - 1, int(math.ceil((x1 + ORIGIN_E) / CELL)) - f.a0)
        j0 = max(0, int(math.floor((n0 + ORIGIN_N) / CELL)) - f.b0)
        j1 = min(f.nb - 1, int(math.ceil((n1 + ORIGIN_N) / CELL)) - f.b0)
        if i1 <= i0 or j1 <= j0:
            continue
        ii, jj = np.meshgrid(np.arange(i0, i1), np.arange(j0, j1))
        xe = (f.a0 + ii) * CELL - ORIGIN_E
        nn = (f.b0 + jj) * CELL - ORIGIN_N
        shapely.prepare(q)
        hit = shapely.intersects(q, shapely.box(xe, nn, xe + CELL, nn + CELL))
        out[jj[hit], ii[hit]] = True
    return out


def _passes_by(e) -> bool:
    """True for a street or a path that is on the ground and is not the road over a bridge."""
    if e.deck:
        return False
    if e.kind == "drive":
        return True
    if e.kind == "ped":
        return not e.bridge
    return e.kind == "foot" and not e.bridge and e.layer <= 0


def _crossings(lines, reach, zone) -> list:
    """Where lines cross the edge of a zone: (x, n, reach) of each crossing."""
    pieces = _polys_of(zone)
    if not pieces or not len(lines):
        return []
    tree = STRtree(pieces)
    out = []
    which, hit = tree.query(np.asarray(lines, dtype=object), predicate="intersects")
    for li, pi in zip(which.tolist(), hit.tolist()):
        at = lines[li].intersection(pieces[pi].boundary)
        if at.is_empty:
            continue
        for x, n in shapely.get_coordinates(at):
            out.append((float(x), float(n), float(reach[li])))
    return out


def _cells_round(f, points):
    """The cells of a grid that the squares round points reach into. points: (x, n, reach)."""
    out = np.zeros((f.nb - 1, f.na - 1), dtype=bool)
    for x, n, r in points:
        i0 = max(0, int(math.floor((x - r + ORIGIN_E) / CELL)) - f.a0)
        i1 = min(f.na - 1, int(math.floor((x + r + ORIGIN_E) / CELL)) - f.a0 + 1)
        j0 = max(0, int(math.floor((n - r + ORIGIN_N) / CELL)) - f.b0)
        j1 = min(f.nb - 1, int(math.floor((n + r + ORIGIN_N) / CELL)) - f.b0 + 1)
        if i1 > i0 and j1 > j0:
            out[j0:j1, i0:i1] = True
    return out


def _give_back(decks: Decks, net, terrain, first, say, sources=None) -> dict:
    """The second half of seat(): the strips of the streets that only pass a bridge by, and
    the ground in them put back. terrain holds the upper ground on the way in and the lower
    ground on the way out.

    Every street near ground that was moved has a strip: itself and a pavement's width each
    side. The streets that run up to a bridge are taken out of that, with their pavements,
    and so is the street's last stretch before each deck: they were moved on purpose. In what
    is left, wherever the ground was moved by more than LOW_NEED it is put back, and for a
    little way on, fading out. Where a street that keeps its own ground runs into one that
    goes up to a bridge the two are one road, so there nothing is put back, and the street
    comes down to its own ground over the next few metres: it is the only place the edge of a
    strip crosses a road, and the two grounds are the same along it.

    Water is not to be moved either. Still water near a bridge is a strip of its own, with
    its banks; and a gap of a few metres between two strips, or between a strip and any water,
    is closed, so that a path along the river has the river's wall beside it and not a wall
    between the two."""
    upper = decks.upper
    high = upper.grid
    lift = high - first.grid
    size = np.abs(lift)
    notes = {"streets_given_their_own_ground_back_m": 0.0, "most_a_street_was_given_back_m": 0.0,
             "where_that_was": None, "walls_between_the_two_grounds_m": 0.0}
    flat = dict(cap_style="flat", join_style="mitre", mitre_limit=2.0)
    chains = decks.chains
    rough, stubs, stub_walks, shut = [], [], [], []
    for d in decks.decks:
        mine = []
        for k in d.chains:
            c = chains[k]
            length = c.length
            at = 0.0
            gaps = []
            for a, b in d.ranges[k]:
                mine += _range_strips(net, c, a, b, PAVE + PARAPET_W)
                if a > 1e-6:
                    gaps.append((at, a))
                at = b
            if length - at > 1e-6:
                gaps.append((at, length))
            for a, b in gaps:
                # the street's own strip before a deck, and a little of the deck's end with it
                lo = max(0.0, a - CAP_BACK) if a > 1e-6 else 0.0
                hi = min(length, b + CAP_BACK) if b < length - 1e-6 else length
                if hi - lo < 0.1:
                    continue
                sel = (c.s >= lo - SAMPLE) & (c.s <= hi + SAMPLE)
                half = float(c.half[sel].max()) if sel.any() else float(c.half.max())
                line = _stretch(c, lo, hi)
                stubs.append(line.buffer(half + UPPER_SIDE, **flat))
                stub_walks.append(line.buffer(half + SIDEWALK, **flat))
        rough += mine
        # Where the deck is too near the ground for anything to go under it, nothing does: a
        # street that meets it there goes up and over, as every street did before there were
        # two grounds.
        if d.raw is not None and mine:
            f = d.raw
            fe, fn_ = np.meshgrid((f.a0 + np.arange(f.na)) * CELL - ORIGIN_E, (f.b0 + np.arange(f.nb)) * CELL - ORIGIN_N)
            room = f.grid - first.y(fe.ravel(), fn_.ravel()).reshape(f.grid.shape)
            low_cell = np.minimum(np.minimum(room[:-1, :-1], room[:-1, 1:]), np.minimum(room[1:, :-1], room[1:, 1:])) < WAY_UNDER
            if low_cell.any():
                g = _squares(f, low_cell).intersection(unary_union(mine))
                if not g.is_empty:
                    shut.append(g)
    under_decks = unary_union(rough) if rough else Polygon()
    shut = unary_union(shut) if shut else Polygon()

    # where to look: round everything that was moved, and under every deck
    cell_moved = _any_corner(size > LOW_TRACE)
    look = []
    if cell_moved.any():
        grow = int(math.ceil((LOW_FLAT + LOW_ON) / CELL)) + 2
        zone = ndimage.binary_dilation(cell_moved, structure=np.ones((3, 3), dtype=bool), iterations=grow)
        labels, _count = ndimage.label(zone)
        for jb, ia in ndimage.find_objects(labels):
            look.append(box((upper.a0 + ia.start) * CELL - ORIGIN_E, (upper.b0 + jb.start) * CELL - ORIGIN_N,
                            (upper.a0 + ia.stop) * CELL - ORIGIN_E, (upper.b0 + jb.stop) * CELL - ORIGIN_N))
    look += [g.buffer(2.0 * CELL, quad_segs=2) for g in _polys_of(under_decks)]
    streets = [e for e in net.edges if _passes_by(e)]
    if not look:
        return notes
    found = []
    if streets:
        tree = STRtree([e.line for e in streets])
        found = sorted({int(k) for g in look for k in tree.query(g, predicate="intersects")})
    roads = [streets[k] for k in found if streets[k].kind != "foot"]
    paths = [streets[k] for k in found if streets[k].kind == "foot"]
    looked = unary_union(look)
    still, wet = [], []
    if sources is not None:
        for kind in sources.wet:
            for r in sources.wet_near(kind, looked):
                wet.append(r["wet"])
                if kind != "river":
                    still.append(r["wet"])
    wet = unary_union(wet) if wet else Polygon()
    still = unary_union(still).intersection(looked) if still else Polygon()
    if not roads and not paths and still.is_empty:
        return notes

    # the streets that run up to a bridge keep the ground they were given, and so does the
    # street's last stretch before each deck; but nothing of that reaches in under a deck
    held = [(LineString(sup["xy"]), float(sup["half"])) for sup in decks.supports
            if sup.get("kind") in ("approach", "ease") and len(sup["xy"]) >= 2]

    def zone_of(side, ends):
        shapes = [line.buffer(half + side, quad_segs=3) for line, half in held]
        g = unary_union(shapes).difference(under_decks) if shapes else Polygon()
        more = [q for q in [g, shut] + list(ends) if not q.is_empty]
        return unary_union(more) if more else Polygon()

    kept = zone_of(UPPER_SIDE, stubs)
    walked = zone_of(SIDEWALK, stub_walks)            # where a path is the pavement of such a street
    if not wet.is_empty and not kept.is_empty:
        kept = kept.difference(wet.buffer(0.5, quad_segs=2))      # water and its wall are water's, whatever runs beside them

    road_lines = np.array([e.line for e in roads], dtype=object)
    road_reach = np.array([max(e.width, 0.0) / 2.0 + LOW_SIDE[e.kind] for e in roads])
    road_strips = unary_union(shapely.buffer(road_lines, road_reach, quad_segs=3)) if roads else Polygon()
    path_lines = np.array([e.line for e in paths], dtype=object)
    own = shapely.difference(path_lines, walked) if len(paths) and not walked.is_empty else path_lines
    own = [g for g in own if not g.is_empty and g.length > 0.5]
    path_strips = unary_union([g.buffer(LOW_SIDE["foot"], quad_segs=3) for g in own]) if own else Polygon()
    water_strips = still.buffer(WATER_BANK, quad_segs=2) if not still.is_empty else Polygon()
    if not kept.is_empty:
        road_strips = road_strips.difference(kept)
        path_strips = path_strips.difference(kept)
        water_strips = water_strips.difference(kept)
    whole = unary_union([road_strips, path_strips, water_strips])
    if whole.is_empty:
        return notes
    # a gap of a few metres between two strips, or between a strip and water, is neither one
    # thing nor the other: a ridge with a wall each side, or a wall between a path and the
    # river it runs along
    half = WATER_JOIN / 2.0
    beside = wet.intersection(whole.buffer(WATER_JOIN + 2.0, quad_segs=2)) if not wet.is_empty else Polygon()
    closed = unary_union([whole, beside]).buffer(half, quad_segs=3).buffer(-half, quad_segs=3)
    whole = unary_union([whole, closed.difference(kept) if not kept.is_empty else closed])
    # splinters left along the edge of what was taken out are not streets
    strips = whole.buffer(-LOW_THIN, join_style="mitre", mitre_limit=2.0).buffer(LOW_THIN, join_style="mitre", mitre_limit=2.0)
    strips = on_grain(strips.intersection(whole))
    # a path that neither runs beside a street that keeps its own ground, nor along water, nor
    # goes under a deck is left on the ground it was given
    shapely.prepare(road_strips)
    shapely.prepare(under_decks)
    shapely.prepare(wet)
    pieces = [q for q in _polys_of(strips) if q.area >= 2.0 and (
        road_strips.intersects(q) or under_decks.intersects(q) or (not wet.is_empty and wet.intersects(q)))]
    if not pieces:
        return notes
    strips = unary_union(pieces)

    corridor = _cells_touched(upper, strips)
    # ... "moved" being what the four corners of a square come to between them
    meant = corridor & ((size[:-1, :-1] + size[:-1, 1:] + size[1:, :-1] + size[1:, 1:]) / 4.0 > LOW_NEED)
    if not meant.any():
        return notes
    far = ndimage.distance_transform_edt(~_corners(meant)) * CELL
    share = np.where(_corners(corridor), 1.0 - _smoothstep((far - LOW_FLAT) / LOW_ON), 0.0)
    mouths = _crossings(road_lines, road_reach * 1.5, kept) + \
        _crossings(path_lines, np.full(len(paths), LOW_SIDE["foot"] * 1.5), walked)
    if mouths:
        gate = _corners(_cells_round(upper, mouths))
        share = share * _smoothstep(ndimage.distance_transform_edt(~gate) * CELL / LOW_JOIN)
    give = share * lift
    low = np.where(np.abs(give) >= LOW_SNAP, (high - give).astype(np.float32).astype(np.float64), high)
    apart = np.abs(high - low)
    active = corridor & _any_corner(apart > 0.0)
    if not active.any():
        return notes
    tall = active & (_most_corner(apart) >= WALL_MIN)
    # only the strips where the two grounds differ are worth keeping
    live = _squares(upper, active)
    shapely.prepare(live)
    pieces = [q for q in _polys_of(strips) if live.intersects(q)]
    strips = unary_union(pieces)
    terrain.grid = low
    decks.low = strips
    decks.low_pieces = _polys_of(strips)
    decks.low_tree = STRtree(decks.low_pieces)
    decks.low_active = active
    edge = strips.boundary
    every = edge.intersection(live)
    walls = edge.intersection(_squares(upper, tall)) if tall.any() else LineString()
    decks.low_lines = (every, walls)

    # what it came to
    length = 0.0
    region = _squares(upper, active & _any_corner(apart >= LOW_NEED))
    if not region.is_empty:
        shapely.prepare(region)
        for e in roads:
            if region.intersects(e.line):
                length += float(e.line.intersection(region).intersection(strips).length)
    jb, ja = np.unravel_index(int(np.argmax(apart)), apart.shape)
    notes = {"streets_given_their_own_ground_back_m": round(length, 0),
             "most_a_street_was_given_back_m": round(float(apart.max()), 2),
             "where_that_was": {"x": round(float((upper.a0 + ja) * CELL - ORIGIN_E), 1),
                                "n": round(float((upper.b0 + jb) * CELL - ORIGIN_N), 1)},
             "walls_between_the_two_grounds_m": round(float(walls.length), 0),
             "places_such_a_street_runs_into_one_that_goes_up_to_a_bridge": len(mouths)}
    say("bridges: %.0f m of street that only passes a bridge by has its own ground back, by up to %.1f m; %.0f m of wall between the two" % (
        length, float(apart.max()), float(walls.length)))
    return notes


def finish(decks: Decks, net, terrain, surfaces, stock=None, sources=None, log=None) -> None:
    """Shapes for every deck, and its heights as built. terrain: the ground as seat() left
    it, which is the lower ground; the upper one is the decks' own. surfaces: roads.Surfaces
    with its blocks made. stock: buildings.Stock, with heights. sources: ground.Sources with
    its water worked out, for where the river is."""
    say = log or (lambda _text: None)
    chains = decks.chains
    by_number = decks.by_number
    upper = decks.upper if decks.upper is not None else terrain
    stood_on = decks.ground(terrain)
    lifted = 0
    for d in decks.decks:
        f = d.raw
        a0, b0, na, nb = f.a0, f.b0, f.na, f.nb
        grid = f.grid.copy()
        ee, nn = np.meshgrid((a0 + np.arange(na)) * CELL - ORIGIN_E, (b0 + np.arange(nb)) * CELL - ORIGIN_N)
        # Where the deck takes over from a street it is the ground, exactly, at every grid point
        # the triangles along that line use. seat() has given the upper ground the deck's
        # heights there, so this changes nothing unless two decks wanted the same ground; what
        # the two then differ by is carried on along the deck and fades out.
        ground = upper.y(ee.ravel(), nn.ravel()).reshape(grid.shape)
        if d.caps:
            seams = unary_union([c["seam"] for c in d.caps])
            dist = shapely.distance(shapely.points(ee.ravel(), nn.ravel()), seams).reshape(grid.shape)
            held = dist <= SEAM_REACH
            if held.any():
                differ = (ground - grid)[held]
                _d, k = cKDTree(np.stack([ee[held], nn[held]], axis=1)).query(np.stack([ee.ravel(), nn.ravel()], axis=1))
                carried = differ[k].reshape(grid.shape)
                fade = 1.0 - _smoothstep((dist - SEAM_REACH) / BLEND)
                grid = np.where(held, ground, grid + fade * carried)
        lifted += int((grid < ground - 1e-9).sum())
        grid = np.maximum(grid, ground)
        d.field = Terrain(a0, b0, grid)

    # how well two decks agree where they meet
    worst = 0.0
    for d in decks.decks:
        for nid, x, n, reach in d.handovers:
            for k in sorted({e.deck for e in (net.edges[i] for i in net.nodes[nid].edges) if e.deck}):
                if k <= d.number:
                    continue
                o = by_number[k]
                aa = np.arange(math.floor((x - reach + ORIGIN_E) / CELL), math.ceil((x + reach + ORIGIN_E) / CELL) + 1)
                bb = np.arange(math.floor((n - reach + ORIGIN_N) / CELL), math.ceil((n + reach + ORIGIN_N) / CELL) + 1)
                gx, gn = np.meshgrid(aa * CELL - ORIGIN_E, bb * CELL - ORIGIN_N)
                worst = max(worst, float(np.abs(d.field.y(gx.ravel(), gn.ravel()) - o.field.y(gx.ravel(), gn.ravel())).max()))
    decks.notes["worst_step_where_two_decks_meet_m"] = round(worst, 3)

    # the shapes. The widest road goes first: where two decks meet, the other one fits round it.
    low = list(surfaces.low_strips) + list(decks.stubs)
    low_tree = STRtree(low) if low else None
    order = sorted(decks.decks, key=lambda d: -float(sum(net.edges[i].width * net.edges[i].line.length for i in d.edges)))
    rank = {d.number: k for k, d in enumerate(order)}
    rings = {}
    for d in order:
        rings[d.number] = tuple(
            unary_union([g for k in d.chains for a, b in d.ranges[k] for g in _range_strips(net, chains[k], a, b, extra)])
            for extra in (0.0, PAVE, PAVE + PARAPET_W))
    neighbours = {d.number: sorted({e.deck for nid, _x, _n, _r in d.handovers
                                    for e in (net.edges[i] for i in net.nodes[nid].edges)
                                    if e.deck and e.deck != d.number}) for d in decks.decks}
    under = {}
    over = {}
    ways = shut = 0.0
    for d in order:
        road, pave_ring, full = rings[d.number]
        for k in neighbours[d.number]:
            if rank[k] < rank[d.number]:
                road = road.difference(by_number[k].road)
        side = full.difference(rings[d.number][0])
        for k in neighbours[d.number]:
            side = side.difference(rings[k][0].buffer(KERB_RUN + 0.02, join_style="mitre"))
            if rank[k] < rank[d.number]:
                side = side.difference(by_number[k].foot)
        # a street that runs into the deck near where it begins comes through its pavement and
        # its parapet; one that passes under it there does not
        beside_street = Polygon()
        if d.caps and low_tree is not None:
            zone = unary_union([Point(c["x"], c["n"]).buffer(40.0, quad_segs=4) for c in d.caps])
            near = [low[int(k)] for k in low_tree.query(zone, predicate="intersects")]
            if near:
                beside_street = unary_union(near).intersection(zone)
                passing = decks.low_near(zone)
                if not passing.is_empty:
                    beside_street = beside_street.difference(passing)
                side = side.difference(beside_street.buffer(KERB_RUN + 0.02, join_style="mitre"))
        # a building that stands higher than the deck is beside it, and the pavement stops at its wall
        if stock is not None and stock.tree is not None:
            for k in sorted(int(k) for k in stock.tree.query(full, predicate="intersects")):
                u = stock.units[k]
                c = u.poly.representative_point()
                base = float(stood_on.y1(c.x, c.y)) + KERB_H
                c = shapely.ops.nearest_points(u.poly, rings[d.number][0])[0]
                deck_y = float(d.field.y1(c.x, c.y))
                if u.min_height > 0.0 and base + u.min_height >= deck_y + HEADROOM:
                    over.setdefault(k, []).append(d.number)       # a walkway across, high over the road
                elif base + u.height >= deck_y + LOW_BUILDING:
                    side = side.difference(u.poly.buffer(0.3, quad_segs=2))
                else:
                    under.setdefault(k, []).append(d.number)
        d.road = _clean(road)
        side = side.difference(d.road)
        d.walk = _clean(side.intersection(pave_ring))
        d.parapet = _clean(side.difference(pave_ring))
        d.foot = unary_union([g for g in (d.road, d.walk, d.parapet) if not g.is_empty])
        # the hairline outside the deck that its side faces hang in: not where it meets a street or another deck
        edge = d.foot.buffer(FACE_RUN, join_style="mitre").difference(d.foot)
        for c in d.caps:
            edge = edge.difference(c["seam"].buffer(0.6, cap_style="flat"))
        if not beside_street.is_empty:
            edge = edge.difference(beside_street.buffer(0.3, quad_segs=2))
        for nid, x, n, reach in d.handovers:
            mouth = Point(x, n).buffer(reach + SEAM_REACH, quad_segs=4)
            for k in neighbours[d.number]:
                other = by_number[k].foot if rank[k] < rank[d.number] else rings[k][2]
                edge = edge.difference(other.intersection(mouth).buffer(0.01))
        d.edge = _clean(edge, least=0.001)
        whole = unary_union([d.foot, d.edge]) if not d.edge.is_empty else d.foot
        # Where the deck is near the ground there is no ground under it: it stands on a block,
        # closed by its own sides and by a wall across the far end. Over the river what it has
        # to clear is the water, not the bed of the survey. A street that passes under the
        # deck goes through the block, wherever there is room for it to.
        f = d.field
        fe, fn_ = np.meshgrid((f.a0 + np.arange(f.na)) * CELL - ORIGIN_E, (f.b0 + np.arange(f.nb)) * CELL - ORIGIN_N)
        below = upper.y(fe.ravel(), fn_.ravel()).reshape(f.grid.shape)
        d.wet = Polygon()
        all_water = np.zeros((f.nb - 1, f.na - 1), dtype=bool)          # squares with nothing but river in them
        if sources is not None:
            river = [r["wet"] for r in sources.wet_near("river", box(*whole.bounds).buffer(2.0 * CELL))]
            if river:
                river = unary_union(river)
                inside = shapely.contains_xy(river, fe.ravel(), fn_.ravel()).reshape(f.grid.shape)
                jj, ii = np.nonzero(inside[:-1, :-1] & inside[:-1, 1:] & inside[1:, :-1] & inside[1:, 1:])
                if len(jj):
                    # a pier or a jetty can stand in a square whose four corners are all in the water
                    shapely.prepare(river)
                    all_water[jj, ii] = shapely.contains(river, shapely.box(fe[jj, ii], fn_[jj, ii], fe[jj, ii] + CELL, fn_[jj, ii] + CELL))
                d.wet = river.intersection(whole.buffer(1.0, quad_segs=2))

        def least(g):
            return np.minimum(np.minimum(g[:-1, :-1], g[:-1, 1:]), np.minimum(g[1:, :-1], g[1:, 1:]))

        low_cell = np.where(all_water, least(f.grid - RIVER_LEVEL), least(f.grid - below)) < PIT_CLEAR
        d.skirt = _squares(f, low_cell)
        passing = decks.low_near(whole) if low_cell.any() else Polygon()
        if not passing.is_empty:
            own = terrain.y(fe.ravel(), fn_.ravel()).reshape(f.grid.shape)
            room = _squares(f, low_cell & (least(f.grid - own) >= WAY_UNDER))
            through = passing.intersection(room) if not room.is_empty else Polygon()
            if not through.is_empty:
                d.skirt = _clean(d.skirt.difference(through), least=0.001)
                ways += float(through.intersection(whole).area)
            shut += float(passing.intersection(d.skirt).intersection(whole).area)
        d.pit = _filled(_clean(d.skirt.intersection(whole))) if not d.skirt.is_empty else Polygon()
        d.wall = d.posts = Polygon()
        if not d.pit.is_empty:
            # the deck's pieces leave hairlines between them that are no part of its outline
            solid = _filled(whole.buffer(0.01, join_style="mitre", mitre_limit=2.0).buffer(-0.01, join_style="mitre", mitre_limit=2.0))
            line = d.pit.boundary.intersection(solid.buffer(-0.02, join_style="mitre"))
            if not line.is_empty:
                d.wall = _clean(line.buffer(FACE_RUN, cap_style="flat").intersection(d.pit), least=0.001)
                d.posts = _posts(line, solid)
    decks.low_units = under
    decks.over_units = over
    decks.tree = STRtree([d.foot.buffer(FACE_RUN + 0.5) for d in decks.decks]) if decks.decks else None
    decks.pits = [d.pit for d in decks.decks if not d.pit.is_empty]
    decks.pit_tree = STRtree(decks.pits) if decks.pits else None
    decks.notes["ways_through_the_blocks_under_decks_m2"] = round(ways, 0)
    decks.notes["street_under_a_deck_with_no_room_to_pass_m2"] = round(shut, 0)
    stopped = []
    if decks.pit_tree is not None:
        for e in net.edges:
            if e.kind == "foot" or not _passes_by(e):
                continue
            for k in sorted(int(k) for k in decks.pit_tree.query(e.line, predicate="intersects")):
                inside = e.line.intersection(decks.pits[k])
                if inside.length > 0.5:
                    c = inside.representative_point()
                    stopped.append({"edge": int(e.id), "name": e.name or "", "kind": e.kind, "m": round(float(inside.length), 1),
                                    "x": round(float(c.x), 1), "n": round(float(c.y), 1)})
    decks.notes["streets_that_run_into_the_block_a_deck_stands_on"] = stopped
    say("bridges: %.0f m2 of way through the blocks decks stand on; %d streets run into one" % (ways, len(stopped)))
    _walls(decks, net, terrain, sources, say)
    decks.notes["grid_points_lifted_to_the_ground"] = lifted
    decks.notes["deck_area_m2"] = round(float(sum(d.foot.area for d in decks.decks)), 0)
    decks.notes["deck_area_on_a_solid_block_m2"] = round(float(sum(d.pit.area for d in decks.decks)), 0)
    say("bridges: %d decks, %.0f m2 of them, %.0f m2 of that on solid blocks at their ends" % (
        len(decks.decks), decks.notes["deck_area_m2"], decks.notes["deck_area_on_a_solid_block_m2"]))


def _walls(decks: Decks, net, terrain, sources, say) -> None:
    """Where the ground's mesh has to be cut for the drop between the two grounds.

    The ground is one surface (Ground), but it bends along lines that nothing else is cut on:
    the edge of each strip that kept its own ground, the far side of the hairline inside it
    where the ground comes down, and the outline of each wall's top and of the hairline round
    that. So the shapes between those lines are kept, by name, and ground.make_parts cuts
    whatever surface lies in them:

        top      a wall's top: as wide as a parapet, on the upper side of the edge, wherever
                 the two grounds are more than a step apart. It stops short of water
        inner    the hairline round a top, on the upper side: the wall's other face and its ends
        beside   the hairline inside the strip, along a top: the wall's face
        turn     ... and the hair's breadth of it past each end of a top, or of the drop itself
        high     ... and the rest of it where the drop is a wall's worth, with no top over it
        step     ... and where it is only a step: a strip of whatever surface it crosses, on end
    """
    decks.walls, decks.wall_trees = {}, {}
    decks._ground = decks._walled = decks.wall_lines = None
    if decks.low_lines is None or decks.low.is_empty:
        return
    # the side of a block a deck stands on is the wall where a strip runs along it
    every, tall = (_off_the_blocks(g, decks.pits) for g in decks.low_lines)
    decks.wall_lines = (every, tall)
    strips = decks.low
    mitre = dict(join_style="mitre", mitre_limit=2.0)

    def along(lines, reach, cap="flat"):
        if lines is None or lines.is_empty:
            return Polygon()
        found = _lines_of(shapely.line_merge(lines) if lines.geom_type == "MultiLineString" else lines)
        return unary_union([g.buffer(reach, cap_style=cap, **mitre) for g in found if g.length > 0.01]) if found else Polygon()

    dry = tall
    if sources is not None and not tall.is_empty:
        bounds = box(*tall.bounds).buffer(2.0 + DRY_END)
        wet = [r["wet"] for kind in sources.wet for r in sources.wet_near(kind, bounds)]
        if wet:
            dry = tall.difference(unary_union(wet).buffer(DRY_END, quad_segs=2))
    top = on_grain(along(dry, PARAPET_W).difference(strips))
    # the ground comes down within a hair's breadth of the line, and so round the line's end too
    hair = along(every, FACE_RUN, "square").intersection(strips)
    if top.is_empty:
        round_top = beside = Polygon()
    else:
        round_top = top.buffer(FACE_RUN, **mitre)
        beside = hair.intersection(along(dry, FACE_RUN))
    turn = hair.intersection(round_top).difference(beside) if not top.is_empty else Polygon()
    high = hair.intersection(along(tall, FACE_RUN)).difference(beside).difference(turn)
    shapes = {
        "top": top,
        "inner": round_top.difference(top).difference(strips) if not top.is_empty else Polygon(),
        "beside": beside,
        "turn": turn,
        "high": high,
        "step": hair.difference(beside).difference(turn).difference(high),
    }
    for name, shape in shapes.items():
        found = [q for q in _polys_of(on_grain(shape)) if q.area > 1e-5] if not shape.is_empty else []
        if found:
            decks.walls[name] = found
            decks.wall_trees[name] = STRtree(found)
    # the streets a wall stands across: there is no way along them
    shut = []
    if "top" in decks.walls:
        tops = unary_union(decks.walls["top"])
        shapely.prepare(tops)
        for e in net.edges:
            if e.kind in ("drive", "ped") and not e.deck and tops.intersects(e.line):
                c = e.line.intersection(tops).representative_point()
                shut.append({"edge": int(e.id), "name": e.name or "", "x": round(float(c.x), 1), "n": round(float(c.y), 1)})
    decks.notes["streets_a_wall_stands_across"] = shut
    decks.notes["wall_tops_m2"] = round(float(sum(q.area for q in decks.walls.get("top", []))), 0)
    say("bridges: walls between the two grounds take up %.0f m2; %d streets have one across them" % (
        decks.notes["wall_tops_m2"], len(shut)))


def _filled(g, least: float = 1.0):
    """A shape without the holes in it that are smaller than this, in square metres."""
    polys = _polys_of(g)
    if not any(p.interiors for p in polys):
        return g
    out = [Polygon(p.exterior, [r for r in p.interiors if Polygon(r).area >= least]) for p in polys]
    return unary_union(out) if len(out) > 1 else out[0]


def _posts(line, solid):
    """The piers at the corners of the block a deck stands on. line: the block's edges under
    the deck. solid: the deck's outline. Every wall here leans a hair's breadth, and where a
    wall under the deck meets the deck's own side the two lean apart, and the side stops being
    a slab's depth and becomes a wall down to the ground: that leaves a slit from the ground up.
    A square pier stands over each such corner, as one does at the end of a real bridge."""
    rings = [r for p in _polys_of(solid) for r in [p.exterior, *p.interiors]]
    if not rings:
        return Polygon()
    found = []
    for g in _lines_of(shapely.line_merge(line) if line.geom_type == "MultiLineString" else line):
        c = list(g.coords)
        if len(c) < 2 or c[0] == c[-1]:
            continue
        for end in (c[0], c[-1]):
            here = Point(end)
            ring = min(rings, key=lambda r: r.distance(here))
            if ring.distance(here) > 0.1:
                continue
            corner = nearest_points(ring, here)[0]
            u = ring.project(corner)
            a, b = ring.interpolate((u - 0.2) % ring.length), ring.interpolate((u + 0.2) % ring.length)
            far = math.hypot(b.x - a.x, b.y - a.y)
            tx, tn = ((b.x - a.x) / far, (b.y - a.y) / far) if far > 1e-6 else (1.0, 0.0)
            h = POST / 2.0
            found.append(Polygon([(corner.x + h * (sx * tx - sn * tn), corner.y + h * (sx * tn + sn * tx))
                                  for sx, sn in ((-1, -1), (1, -1), (1, 1), (-1, 1))]))
    return _clean(unary_union(found), least=0.001) if found else Polygon()


def _off_the_blocks(lines, pits):
    """Lines, less the stretches that run along the block a deck stands on. A line is cut a few
    millimetres short of the block, and its end is then put on the block's own corner, which
    is a point of the ground's mesh."""
    if lines is None or lines.is_empty or not len(pits):
        return lines
    blocks = unary_union(list(pits))
    near = blocks.buffer(2.0 * ON_LINE, quad_segs=2)
    if not lines.intersects(near):
        return lines
    corners = shapely.get_coordinates(blocks)
    tree = cKDTree(corners)
    out = []
    for line in _lines_of(shapely.line_merge(lines) if lines.geom_type == "MultiLineString" else lines):
        if not line.intersects(near):
            out.append(line)
            continue
        for piece in _lines_of(line.difference(near)):
            pts = [tuple(c) for c in piece.coords]
            for end in (0, -1):
                if Point(pts[end]).distance(blocks) > 4.0 * ON_LINE:
                    continue
                found = [(math.hypot(corners[k][0] - pts[end][0], corners[k][1] - pts[end][1]), k)
                         for k in tree.query_ball_point(pts[end], 0.25)
                         if line.distance(Point(corners[k])) < 0.75 * ON_LINE]
                if found:
                    corner = tuple(float(v) for v in corners[min(found)[1]])
                    if corner != pts[end]:
                        pts.insert(0, corner) if end == 0 else pts.append(corner)
            if len(pts) >= 2 and LineString(pts).length > 0.002:
                out.append(LineString(pts))
    return shapely.union_all(out) if out else LineString()


def _split_wet(deck: Deck, band):
    """(the part of a hairline that stands on dry ground, the part that stands in the river)."""
    if band.is_empty or deck.wet is None or deck.wet.is_empty:
        return band, Polygon()
    return band.difference(deck.wet), band.intersection(deck.wet)


def parts(deck: Deck, window=None) -> list:
    """A deck as surfaces for ground.build_mesh, which knows its heights by its name.
    window: a rectangle (x0, n0, x1, n1); only what is in it is wanted."""
    g = deck.name
    low, top, all_, under = "low_" + g, "top_" + g, "all_" + g, "under_" + g
    out = [Part("road", deck.road, 0.0, key=low, field=g)]
    if not deck.walk.is_empty:
        kerb = deck.walk.intersection(deck.road.buffer(KERB_RUN, join_style="mitre", mitre_limit=2.0))
        out.append(Part("kerb", kerb, KERB_H, toward=low, run=KERB_RUN, field=g))
        out.append(Part("pavement", deck.walk.difference(kerb), KERB_H, field=g))
    if not deck.parapet.is_empty:
        crown = deck.parapet.buffer(-FACE_RUN, join_style="mitre", mitre_limit=2.0)
        out.append(Part("stone", crown, KERB_H + PARAPET_H, key=top, crisp=True, field=g))
        out.append(Part("stone", deck.parapet.difference(crown), KERB_H, toward=top, run=FACE_RUN, crisp=True, field=g))
    sides = deck.foot.difference(deck.road)
    out.append(Part("stone", sides, KERB_H, key=all_, ghost=True, field=g))
    whole = deck.foot
    if not deck.edge.is_empty:
        whole = unary_union([deck.foot, deck.edge])
        by_road = deck.edge.intersection(deck.road.buffer(FACE_RUN * 1.5, join_style="mitre", mitre_limit=2.0))
        for band, base in ((by_road, low), (deck.edge.difference(by_road), all_)):
            if band.is_empty or (base == all_ and sides.is_empty):
                continue
            hang = band.difference(deck.skirt) if not deck.skirt.is_empty else band
            out.append(Part("stone", hang, -SLAB, toward=base, run=FACE_RUN, crisp=True, field=g))
            if not deck.skirt.is_empty:
                dry, wet = _split_wet(deck, band.intersection(deck.skirt))
                out.append(Part("stone", dry, -(PIT + 0.1), toward=base, run=FACE_RUN, crisp=True))
                out.append(Part("stone", wet, RIVER_BED, toward=base, run=FACE_RUN, crisp=True, field="sea"))
    span = whole.difference(deck.pit) if not deck.pit.is_empty else whole
    out.append(Part("stone", span, -SLAB, key=under, under=True, field=g))
    if deck.wall is not None and not deck.wall.is_empty and not span.is_empty:
        dry, wet = _split_wet(deck, deck.wall)
        out.append(Part("stone", dry, -(PIT + 0.1), toward=under, run=FACE_RUN, crisp=True, under=True))
        out.append(Part("stone", wet, RIVER_BED, toward=under, run=FACE_RUN, crisp=True, under=True, field="sea"))
    posts = getattr(deck, "posts", None)
    if posts is not None and not posts.is_empty:
        pier = deck.name + "_pier"
        out.append(Part("stone", posts, KERB_H + PARAPET_H + POST_OVER, key=pier, crisp=True, field=g))
        dry, wet = _split_wet(deck, posts.buffer(FACE_RUN, join_style="mitre", mitre_limit=2.0).difference(posts))
        out.append(Part("stone", dry, -(PIT + 0.1), toward=pier, run=FACE_RUN, crisp=True))
        out.append(Part("stone", wet, RIVER_BED, toward=pier, run=FACE_RUN, crisp=True, field="sea"))
    if window is not None:
        area = box(*window)
        for part in out:
            if not part.geom.is_empty:
                part.geom = part.geom.intersection(area)
    return [part for part in out if not part.geom.is_empty]
