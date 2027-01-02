"""Named places, cordon exits, kerbside parking slots and helipad roofs."""
from __future__ import annotations

import math
import re

import numpy as np
import shapely
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import substring, unary_union
from shapely.strtree import STRtree

import ground as ground_mod
from common import BOUNDARY_INSET, heading_deg, hash01, r2
from roads import _is_carriage

EDGE_BAND = 6.0      # a street leaves the map when it gets this far past the edge: one that only dips over it has not
EXIT_INSET = 17.0    # how far inside the edge a street that leaves is closed, measured along it
ARM_INSET = 15.0     # and how far from a junction that has been given up, a street that leads into it
PARK_CLASSES = ("unclassified", "residential", "tertiary", "living_street")
SLOT = {"car": (5.0, 1.9), "van": (5.8, 2.1), "scooter": (0.9, 2.0)}    # along the kerb, across
KERB_GAP = 0.15
CLEAR_MIN = 3.2
JUNCTION_SETBACK = 12.0
PARK_REACH = 30.0           # metres beyond a tile that its roads are looked at for parking
PARK_TWIST = 0.05           # how far out of one plane the ground under a parked vehicle's wheels may be, metres
PARK_STEEP = 0.10           # and the steepest it may be, along or across: 1 in 10
CLEAR_OF_PLACE = 12.0       # no parking this close to a named place: a vehicle is put there
CLEAR_OF_EXIT = 11.0        # nor this close to a cordon: the police have cleared the kerb
PLACE_TITLES = {
    "oxford_circus": "Oxford Circus", "cambridge_circus": "Cambridge Circus", "piccadilly_circus": "Piccadilly Circus",
    "st_giles_circus": "St Giles Circus", "regent_street_curve": "Regent Street", "centre_point": "Centre Point",
    "marble_arch": "Marble Arch", "hyde_park_corner": "Hyde Park Corner", "kings_cross": "King's Cross",
    "elephant_and_castle": "Elephant and Castle", "aldwych": "Aldwych", "bank": "Bank",
    # the two parks are found by the road through them, and listed as what they are
    "outer_circle": "Regent's Park", "west_carriage_drive": "Hyde Park",
}
CAR_ROAD = 5.5         # a road out this wide or wider is closed with a patrol car across it
CAR_SETBACK = 3.4      # which stands this far in from the tape
# A closure as the game puts it up (src/world/cordon.gd): tape between posts across the whole
# street, and the tape is where everything stops: what is solid stands right behind it.
TAPE_PAST_STREET = 0.4  # how far the tape runs on past the street's width, at each end
WALL_PAST_TAPE = 1.0    # how far out from the tape the far face of what is solid stands
DECK_EDGE = 0.5         # on a bridge the end posts stand this far in from the edge of the road
CAR_YAW = 0.12         # and this far off square to the road, in radians
CAR_ROOM = 6.0         # and no nearer than this to the next one
STREET = ("drive", "ped")    # the kinds of way a closure is made for
STOP_SHORT = 2.5       # a tape stands at least this far from the middle of a junction,
AT_KERB = 0.3          # at least this far clear of the streets that meet there,
PAST_KERB = 1.5        # and this far if there is room
ALONGSIDE = 0.35       # two streets run alongside one another if they are within this of parallel (the sine: 20 degrees)
JOIN_GAP = 4.0         # an end of a tape this near another tape is run on to meet it,
JOIN_RUN = 6.0         # if that takes no more than this


def playable_boundary(area) -> Polygon:
    """The edge of where the player can go: the detailed tiles, less a strip all round, so
    that from the cordon the streets are still seen running on."""
    x0, n0, x1, n1 = area.play_rect()
    m = BOUNDARY_INSET
    return box(x0 + m, n0 + m, x1 - m, n1 - m)


def _parts(geom) -> list:
    """The simple shapes a shape is made of."""
    return list(geom.geoms) if hasattr(geom, "geoms") else [geom]


def _tangent(line: LineString, s: float):
    a = line.interpolate(max(0.0, s - 0.5))
    b = line.interpolate(min(line.length, s + 0.5))
    dx, dn = b.x - a.x, b.y - a.y
    ln = math.hypot(dx, dn) or 1.0
    return dx / ln, dn / ln


class Placer:
    def __init__(self, net, terrain, height=None):
        """height(edge, x, n): how high a road is at a point, for one that is on a bridge there."""
        self.net = net
        self.terrain = terrain
        self.height = height
        self.carriage = [e for e in net.edges if _is_carriage(e)]
        self.names_at = {}
        for e in self.carriage:
            if e.name:
                self.names_at.setdefault(e.a, set()).add(e.name)
                self.names_at.setdefault(e.b, set()).add(e.name)

    def junction(self, names_a, names_b):
        pts = [(self.net.nodes[i].x, self.net.nodes[i].n) for i, s in self.names_at.items()
               if (s & set(names_a)) and (s & set(names_b))]
        if not pts:
            return None
        return float(np.mean([p[0] for p in pts])), float(np.mean([p[1] for p in pts]))

    def spot(self, target, names=None, face=None, lane_offset=True):
        """Nearest point of a named carriageway to `target`, facing along the road.

        face: optional (dx, dn) the heading should agree with."""
        tp = Point(target)
        best = None
        for e in self.carriage:
            if names and e.name not in names:
                continue
            if e.kind != "drive" and not names:
                continue
            d = e.line.distance(tp)
            s = e.line.project(tp)
            tx, tn = _tangent(e.line, s)
            if e.oneway == -1:
                tx, tn = -tx, -tn
            penalty = 0.0
            if face is not None:
                dot = tx * face[0] + tn * face[1]
                if e.oneway != 0:
                    if dot < 0.2:
                        penalty = 25.0          # this half runs the other way
                elif dot < 0:
                    tx, tn = -tx, -tn
            if best is None or d + penalty < best[0]:
                best = (d + penalty, e, s, tx, tn)
        if best is None:
            return None
        _d, e, s, tx, tn = best
        p = e.line.interpolate(s)
        x, n = p.x, p.y
        if lane_offset and e.oneway == 0 and e.pair < 0 and e.kind == "drive" and e.width >= 5.0:
            x += -tn * e.width / 4.0        # left of the heading: UK traffic keeps left
            n += tx * e.width / 4.0
        y = self.terrain.y1(x, n) if self.height is None else \
            float(self.height(e, np.array([x]), np.array([n]))[0])
        return {"x": r2(x), "y": r2(y), "z": r2(-n), "heading_deg": round(heading_deg(tx, tn), 1),
                "street": e.name, "edge": e.id}


def make_places(net, terrain, units, height=None):
    pl = Placer(net, terrain, height)
    out = {}
    notes = []

    def offset(c, direction, dist):
        ln = math.hypot(*direction) or 1.0
        return c[0] + direction[0] / ln * dist, c[1] + direction[1] / ln * dist

    oc = pl.junction(["Oxford Street"], ["Regent Street"])
    cc = pl.junction(["Shaftesbury Avenue"], ["Charing Cross Road"])
    if oc:
        p = pl.spot(offset(oc, (1.0, 0.25), 30.0), ["Oxford Street"], face=(1.0, 0.2))
        if p:
            p["junction_x"], p["junction_z"] = r2(oc[0]), r2(-oc[1])
            out["oxford_circus"] = p
    if cc:
        p = pl.spot(offset(cc, (-0.35, 1.0), 30.0), ["Charing Cross Road"], face=(0.35, -1.0))
        if p:
            p["junction_x"], p["junction_z"] = r2(cc[0]), r2(-cc[1])
            out["cambridge_circus"] = p
    pc_edges = [e for e in net.edges if e.name == "Piccadilly Circus" and e.kind == "drive"]
    if pc_edges:
        e = max(pc_edges, key=lambda q: q.line.length)
        m = e.line.interpolate(0.5, normalized=True)
        p = pl.spot((m.x, m.y), ["Piccadilly Circus"])
        if p:
            cx = float(np.mean([q.line.centroid.x for q in pc_edges]))
            cn = float(np.mean([q.line.centroid.y for q in pc_edges]))
            p["junction_x"], p["junction_z"] = r2(cx), r2(-cn)
            out["piccadilly_circus"] = p
    sg = pl.junction(["Charing Cross Road"], ["Oxford Street", "New Oxford Street", "Tottenham Court Road"])
    if sg:
        p = pl.spot(offset(sg, (0.1, -1.0), 28.0), ["Charing Cross Road"], face=(-0.1, 1.0))
        if p:
            p["junction_x"], p["junction_z"] = r2(sg[0]), r2(-sg[1])
            out["st_giles_circus"] = p
    for key, name in (("soho_square", "Soho Square"), ("golden_square", "Golden Square"),
                      ("old_compton_street", "Old Compton Street")):
        es = [e for e in net.edges if e.name == name and e.kind == "drive"]
        if es:
            cx = float(np.mean([q.line.centroid.x for q in es]))
            cn = float(np.mean([q.line.centroid.y for q in es]))
            e = min(es, key=lambda q: q.line.centroid.distance(Point(cx, cn))) if key == "old_compton_street" \
                else max(es, key=lambda q: q.line.length)
            m = e.line.interpolate(0.5, normalized=True)
            p = pl.spot((m.x, m.y), [name])
            if p:
                out[key] = p
    # the Regent Street curve: where the street runs most east-west, south of the middle
    best = None
    for e in net.edges:
        if e.name != "Regent Street" or e.kind != "drive":
            continue
        for s in np.arange(2.0, e.line.length, 5.0):
            p = e.line.interpolate(float(s))
            if p.y > -150.0 or p.x > 0.0:
                continue
            tx, tn = _tangent(e.line, float(s))
            score = abs(tn) + abs(p.x + 120.0) / 400.0
            if best is None or score < best[0]:
                best = (score, p.x, p.y)
    if best:
        p = pl.spot((best[1], best[2]), ["Regent Street"])
        if p:
            out["regent_street_curve"] = p
    cps = [u for u in units if u.place_key == "centre_point"]
    if cps:
        tower = max(cps, key=lambda u: u.height)
        c = tower.poly.centroid
        p = pl.spot((c.x, c.y))
        if p:
            p["building_x"], p["building_z"] = r2(c.x), r2(-c.y)
            p["building_height"] = r2(tower.height)
            out["centre_point"] = p
    else:
        notes.append("Centre Point building not found by tag")
    # the wider map: a handful of well-known junctions, and every road bridge over the river
    for key, names_a, names_b in (
            ("marble_arch", ["Oxford Street"], ["Park Lane"]),
            ("hyde_park_corner", ["Piccadilly"], ["Hyde Park Corner", "Park Lane", "Duke of Wellington Place"]),
            ("kings_cross", ["Euston Road"], ["Pentonville Road", "York Way", "Gray's Inn Road"]),
            ("elephant_and_castle", ["Newington Causeway", "Elephant and Castle"], ["New Kent Road", "Walworth Road"]),
            ("aldwych", ["Aldwych"], ["Kingsway"]),
            ("bank", ["Threadneedle Street", "Cornhill"], ["Poultry", "Princes Street", "Lombard Street"])):
        c = pl.junction(names_a, names_b)
        if c:
            p = pl.spot(c, names_a)
            if p:
                p["junction_x"], p["junction_z"] = r2(c[0]), r2(-c[1])
                out[key] = p
    for key, name in (("trafalgar_square", "Trafalgar Square"), ("parliament_square", "Parliament Square"),
                      ("outer_circle", "Outer Circle"), ("west_carriage_drive", "West Carriage Drive"),
                      ("the_mall", "The Mall"), ("strand", "Strand"), ("euston_road", "Euston Road"),
                      ("kings_road", "King's Road"), ("bayswater_road", "Bayswater Road"),
                      ("fleet_street", "Fleet Street"), ("borough_high_street", "Borough High Street")):
        es = [e for e in net.edges if e.name == name and e.kind == "drive"]
        if es:
            e = max(es, key=lambda q: q.line.length)
            m = e.line.interpolate(0.5, normalized=True)
            p = pl.spot((m.x, m.y), [name])
            if p:
                out[key] = p
    by_bridge = {}
    for e in net.edges:
        if e.kind == "drive" and e.bridge and e.name.endswith(" Bridge"):
            by_bridge.setdefault(e.name, []).append(e)
    for name, es in sorted(by_bridge.items()):
        if sum(e.line.length for e in es) < 120.0:
            continue
        e = max(es, key=lambda q: q.line.length)
        m = e.line.interpolate(0.5, normalized=True)
        p = pl.spot((m.x, m.y), [name])
        if p:
            out[re.sub(r"[^a-z]+", "_", name.lower()).strip("_")] = p
    for required in ("oxford_circus", "cambridge_circus", "piccadilly_circus", "st_giles_circus",
                     "soho_square", "golden_square", "centre_point"):
        if required not in out:
            notes.append("place %s could not be located" % required)
    # What each is called where the game lists them: a street or a bridge by its own name,
    # a junction by the name it goes by.
    for key, p in out.items():
        p["title"] = PLACE_TITLES.get(key) or p["street"] or key.replace("_", " ").capitalize()
    return out, notes


class _Cordon:
    """Works out where the roads out of the playable map are closed: see make_exits. It goes
    round several times, because each answer changes the question: place() closes every
    street that leaves and every street into a junction that has been given up, merge()
    makes one closure of those that close the same street, reachable() leaves out the ones
    nobody can come to, trim() keeps every tape out of the streets that are still open,
    corners() and join() make tapes that cross or nearly touch meet, and solve() gives up
    the junctions where that cannot be done and starts again."""

    def __init__(self, net, boundary: Polygon, start):
        self.net = net
        self.edges = net.edges
        # The line a street has to cross to count as leaving the map: a little way outside
        # its edge, so that a street which only dips over the edge and comes back stays open.
        # What is solid round the whole map stands beyond this line (src/world/cordon.gd).
        self.inside = boundary.buffer(EDGE_BAND, join_style="mitre")
        self.ring = self.inside.exterior
        self.edge_in = boundary.buffer(-0.5).exterior       # a tape stands inside the map's own edge where it can
        self.alone: set = set()         # closures that are not to be made one with their neighbours
        self._clear: dict = {}          # how near each junction a tape can stand, as it is worked out
        self.tree = STRtree([e.line for e in net.edges])
        self.street = [e.kind in STREET for e in net.edges]          # what a closure is made for
        self.degree = {nd.id: sum(1 for i in nd.edges if self.street[i]) for nd in net.nodes}
        self.given_up: set = set()      # junctions left outside the cordon
        self.forced: set = set()        # crossings of the edge that are closed where they leave, come what may
        self.crossings = self._crossings()
        # where any way at all crosses that line: what lies outside must not join the map up
        self.edge_cuts: dict = {}
        for k in self.tree.query(self.ring, predicate="intersects"):
            k = int(k)
            for g in _parts(self.edges[k].line.intersection(self.ring)):
                if g.geom_type == "Point":
                    self.edge_cuts.setdefault(k, []).append(self.edges[k].line.project(g))
        # The streets are followed from where the player begins; from the middle of the map
        # if that is not in it, as when only a part of London is being built.
        self.start = None
        sp = Point(start) if start is not None and boundary.contains(Point(start)) else boundary.centroid
        for reach in (40.0, 200.0, 1000.0):
            near = [int(k) for k in self.tree.query(sp.buffer(reach)) if self.street[int(k)]]
            if near:
                k0 = min(near, key=lambda k: self.edges[k].line.distance(sp))
                self.start = (k0, self.edges[k0].line.project(sp))
                break

    # ---- where the streets leave ----------------------------------------------------------
    def _crossings(self) -> list:
        """Every place a street crosses the edge: (edge, distance along it, +1 if it leaves in
        its own direction, whether it only clips a corner of the map)."""
        found_all = []
        for k in sorted(int(k) for k in self.tree.query(self.ring, predicate="intersects")):
            if not self.street[k]:
                continue
            e = self.edges[k]
            found = []
            for hp in _parts(e.line.intersection(self.ring)):
                if hp.geom_type != "Point":
                    continue
                s = e.line.project(hp)
                ahead = e.line.interpolate(min(e.line.length, s + 1.5))
                behind = e.line.interpolate(max(0.0, s - 1.5))
                if self.inside.contains(behind) and not self.inside.contains(ahead):
                    found.append((s, 1.0))
                elif self.inside.contains(ahead) and not self.inside.contains(behind):
                    found.append((s, -1.0))
            found.sort()
            found_all.extend([e, s, sign, False] for s, sign in found)
        # A way that only clips a corner of the map (in and straight out again) is not an
        # exit, unless it turns out that the corner can be reached. It may come in on one
        # piece of a street and go out on the next.
        on_edge: dict = {}
        for c in found_all:
            on_edge.setdefault(c[0].id, []).append(c)
        for c in found_all:
            e, s, sign = c[0], c[1], c[2]
            gone = 0.0
            for _ in range(8):
                # the next crossing on this piece, going in from here
                ahead = [o for o in on_edge.get(e.id, []) if o is not c and (s - o[1]) * sign > 1e-6]
                if ahead:
                    o = min(ahead, key=lambda o: (s - o[1]) * sign)
                    if o[2] == -sign and gone + (s - o[1]) * sign < 40.0:
                        c[3] = o[3] = True
                    break
                gone += s if sign > 0 else e.line.length - s
                nid = e.a if sign > 0 else e.b
                onward = self._arms(nid, e.id)
                if gone >= 40.0 or self.degree[nid] != 2 or len(onward) != 1:
                    break
                e = onward[0]
                s, sign = (e.line.length, 1.0) if e.b == nid else (0.0, -1.0)
        return [tuple(c) for c in found_all]

    def _arms(self, nid: int, but: int = -1) -> list:
        return [self.edges[i] for i in self.net.nodes[nid].edges if i != but and self.street[i]]

    def _least(self, e, nid: int, own=()) -> float:
        """How far along one street from a junction the nearest place is where a tape across
        it, as wide as the street, stands clear of every other street. Not counted: the
        street's own other pieces, a street that only carries it on beyond the junction, and
        one that runs alongside it, which is the other half of the same street or is closed
        with it. Infinite if there is no such place on this piece of the street."""
        key = (e.id, nid)
        if key in self._clear:
            return self._clear[key]
        length = e.line.length
        ex, en = self._leaving(e, nid)
        node = self.net.nodes[nid]
        others = []
        for k in self.tree.query(Point(node.x, node.n).buffer(45.0)):
            k = int(k)
            o = self.edges[k]
            if not self.street[k] or k == e.id or k in own:
                continue
            if nid in (o.a, o.b):
                ox, on = self._leaving(o, nid)
                if abs(ex * on - en * ox) < 0.5 and ex * ox + en * on < 0.0:
                    continue
            others.append(o)
        found = math.inf
        d = STOP_SHORT
        while d <= min(length - 0.1, 45.0):
            s_at = d if e.a == nid else length - d
            at = e.line.interpolate(s_at)
            tx, tn = _tangent(e.line, s_at)
            h = e.width / 2.0
            across = LineString([(at.x + tn * h, at.y - tx * h), (at.x - tn * h, at.y + tx * h)])
            for o in others:
                if across.distance(o.line) >= o.width / 2.0 + AT_KERB:
                    continue
                ox, on = _tangent(o.line, o.line.project(at))
                if abs(tx * on - tn * ox) >= ALONGSIDE:
                    break
            else:
                found = d
                break
            d += 0.25
        self._clear[key] = found
        return found

    @staticmethod
    def _leaving(e, nid: int):
        """The way an edge sets off from one of its ends."""
        tx, tn = _tangent(e.line, 0.5 if e.a == nid else max(e.line.length - 0.5, 0.0))
        return (tx, tn) if e.a == nid else (-tx, -tn)

    def _gate(self, e, s: float, sign: float):
        """How far along an edge, going in from distance s, a street comes inside the map's
        own edge. None if it does not on this edge."""
        best = None
        for g in _parts(e.line.intersection(self.edge_in)):
            if g.geom_type != "Point":
                continue
            run = (s - e.line.project(g)) * sign
            if run >= -0.01 and (best is None or run < best):
                best = max(run, 0.0)
        return best

    def walk_in(self, e, s: float, sign: float, from_edge: bool, start_clear: float):
        """Where a street is closed: along it from distance s on edge e, against the way out
        (sign: +1 if the way out is towards the edge's far end). from_edge: the walk starts
        where the street leaves the map, and goes EXIT_INSET metres on from where it comes
        inside the map's own edge; otherwise it starts at a junction given up and goes
        ARM_INSET metres. It stops short of a junction: clear of the streets that meet there,
        with room for a patrol car in front of the tape if there is any, and outside the
        map's own edge only if there is nowhere else. start_clear: how near the start it may
        stand. Returns (edge, distance along it, sign, the junction it stopped short of or -1,
        whether it is nearer that junction than a tape can be, whether a car has room, how far
        nearer the start it could have stood)."""
        left = None if from_edge else ARM_INSET
        first = True
        gone = 0.0
        own = []
        for _ in range(10):
            avail = s if sign > 0 else e.line.length - s
            gate = None
            if left is None:
                gate = self._gate(e, s, sign)
                if gate is not None and gate <= avail:
                    left = gate + EXIT_INSET
                else:
                    gate = None
            nid = e.a if sign > 0 else e.b
            onward = self._arms(nid, e.id)
            clear = start_clear if first else 0.0
            if self.degree[nid] != 2 or len(onward) != 1:        # a junction, or where the street ends
                least = self._least(e, nid, own)
                want = least + PAST_KERB - AT_KERB + CAR_SETBACK
                if left is not None and avail - left >= want:
                    return e, s - sign * left, sign, -1, False, True, gone + left - clear
                most = min(max(avail - clear, avail / 2.0), e.line.length - 0.1)
                best = max(avail - gate, 0.0) if gate is not None else most
                back = min(want, best)
                if back < least:
                    back = min(least, most)
                return (e, (back if sign > 0 else e.line.length - back), sign, nid,
                        back < least - 0.01, back > want - 0.01, max(gone + avail - back - clear, 0.0))
            if left is not None and avail >= left:
                return e, s - sign * left, sign, -1, False, True, gone + left - clear
            if left is not None:
                left -= avail
            gone += avail
            first = False
            own.append(e.id)
            nxt = onward[0]
            if nxt.b == nid:
                e, s, sign = nxt, nxt.line.length, 1.0
            else:
                e, s, sign = nxt, 0.0, -1.0
        return e, s, sign, -1, False, True, 0.0

    def place(self) -> list:
        """A closure for each street that leaves, and for each street into a junction given up."""
        raw, seen = [], set()

        def add(e, s, sign, number, must, start_clear):
            at_the_edge = number >= 0
            e2, s_in, sign2, stop, tight, car_room, out_room = self.walk_in(e, s, sign, at_the_edge, start_clear)
            if stop in self.given_up and not must:
                return              # it would stand at a junction that has been given up
            p = e2.line.interpolate(s_in)
            if not at_the_edge and not self.inside.contains(p):
                return              # that street out of the junction leaves the map straight away
            key = (e2.id, round(s_in, 1))
            if key in seen:
                return
            seen.add(key)
            tx, tn = _tangent(e2.line, s_in)
            raw.append({"x": p.x, "n": p.y, "dx": tx * sign2, "dn": tn * sign2, "width": e2.width,
                        "name": e2.name or e.name, "edge": e2.id, "at_the_edge": at_the_edge,
                        "keys": [key], "numbers": {number} - {-1}, "out_room": out_room,
                        "stops": {stop} - {-1}, "tight": {stop} if tight and not must else set(),
                        "car_room": car_room, "kind": "road" if e.kind == "drive" else "pedestrian",
                        # From wall to wall of the buildings either side. A road carried over
                        # the ground has nothing either side: there the closure is as wide as
                        # the road, less a little so that its end posts stand on it.
                        "street_width": e2.width - 2.0 * (TAPE_PAST_STREET + DECK_EDGE) if e2.deck
                        else min(40.0, max(e2.width + 2.4, 2.0 * e2.clearance)) if e2.clearance > 0
                        else e2.width + 2.4})
        for number, (e, s, sign, clipped) in enumerate(self.crossings):
            if number in self.forced:
                add(e, s, sign, number, True, 0.3)
            elif not clipped:
                add(e, s, sign, number, False, 0.3)
        for nid in sorted(self.given_up):
            for e in self._arms(nid):
                clear = min(self._least(e, nid), max(e.line.length / 2.0, STOP_SHORT))
                if e.b == nid:
                    add(e, e.line.length, 1.0, -1, False, clear)
                if e.a == nid:
                    add(e, 0.0, -1.0, -1, False, clear)
        return raw

    def merge(self, raw: list) -> list:
        """One barrier per street: the two halves of a dual carriageway become one closure."""
        merged = []
        used = [False] * len(raw)
        for i, a in enumerate(raw):
            if used[i]:
                continue
            group = [a]
            members = [i]
            used[i] = True
            for j in range(i + 1, len(raw)):
                b = raw[j]
                if used[j] or a["keys"][0] in self.alone or b["keys"][0] in self.alone:
                    continue
                # Two halves of one street may come together at quite an angle where they
                # meet; two that only lie side by side have to run the same way, and with
                # nothing built between them: the room each has from wall to wall has to
                # reach the other's.
                same_street = bool(a["name"]) and a["name"] == b["name"]
                either = same_street or not a["name"] or not b["name"]
                aside = abs((b["x"] - a["x"]) * a["dn"] - (b["n"] - a["n"]) * a["dx"])
                if either and math.hypot(a["x"] - b["x"], a["n"] - b["n"]) < 24.0 \
                        and (a["dx"] * b["dx"] + a["dn"] * b["dn"]) > (0.6 if same_street else 0.8) \
                        and aside <= (a["street_width"] + b["street_width"]) / 2.0 + 1.0:
                    group.append(b)
                    members.append(j)
                    used[j] = True
            while len(group) > 1:
                cx = float(np.mean([g["x"] for g in group]))
                cn = float(np.mean([g["n"] for g in group]))
                dx = float(np.mean([g["dx"] for g in group]))
                dn = float(np.mean([g["dn"] for g in group]))
                ln = math.hypot(dx, dn) or 1.0
                dx, dn = dx / ln, dn / ln
                # As far out as the one of them that stands furthest out: anywhere nearer in,
                # the one tape would be nearer some junction than that one was put. That
                # only works if the others can be moved that far out along their streets:
                # one that cannot is left to stand by itself.
                out = [(g["x"] - cx) * dx + (g["n"] - cn) * dn for g in group]
                far = max(out)
                short = [far - o - g["out_room"] * (g["dx"] * dx + g["dn"] * dn) for o, g in zip(out, group)]
                worst = int(np.argmax(short))
                if short[worst] <= 0.01:
                    break
                if worst == 0:
                    worst = int(np.argmax(out))
                used[members[worst]] = False
                del group[worst], members[worst]
            if len(group) == 1:
                merged.append(dict(a))
                continue
            lat = [((g["x"] - cx) * -dn + (g["n"] - cn) * dx) for g in group]
            lo = min(l - g["width"] / 2.0 for l, g in zip(lat, group))
            hi = max(l + g["width"] / 2.0 for l, g in zip(lat, group))
            mid = (lo + hi) / 2.0
            merged.append({"x": cx + -dn * mid + dx * far, "n": cn + dx * mid + dn * far, "dx": dx, "dn": dn, "width": hi - lo,
                           "edge": group[0]["edge"], "at_the_edge": any(g["at_the_edge"] for g in group),
                           "keys": [g["keys"][0] for g in group], "numbers": set().union(*[g["numbers"] for g in group]),
                           "out_room": 0.0,
                           "stops": set().union(*[g["stops"] for g in group]),
                           "tight": set().union(*[g["tight"] for g in group]),
                           "car_room": all(g["car_room"] for g in group),
                           "name": next((g["name"] for g in group if g["name"]), ""),
                           "kind": "road" if any(g["kind"] == "road" for g in group) else "pedestrian",
                           "street_width": max(g["street_width"] for g in group) + (hi - lo) - max(g["width"] for g in group)})
        return merged

    # ---- a closure's tape -----------------------------------------------------------------
    @staticmethod
    def frame(m: dict):
        """The middle of a closure, the way out, and the way along its tape: to the right for
        someone looking out of the map, as the game has it."""
        return (m["x"], m["n"]), (m["dx"], m["dn"]), (m["dn"], -m["dx"])

    @staticmethod
    def half(m: dict) -> float:
        return max(m["street_width"], 3.0) / 2.0 + TAPE_PAST_STREET

    def tape(self, m: dict, span=None) -> LineString:
        c, _out, right = self.frame(m)
        lo, hi = span if span is not None else (-self.half(m), self.half(m))
        return LineString([(c[0] + right[0] * lo, c[1] + right[1] * lo), (c[0] + right[0] * hi, c[1] + right[1] * hi)])

    # ---- following the ways from the start -------------------------------------------------
    def flood(self, closures: list, spans: list, on_foot: bool):
        """Cuts every way where a tape or the edge of the map crosses it and follows what is
        left from the start: the streets, and the footpaths as well if asked. A tape that
        ends part of the way across a street does not close it."""
        cuts = {k: list(v) for k, v in self.edge_cuts.items()}
        made = []           # for each closure: (way, distance along it, +1 if further along it is the way out)
        for m, span in zip(closures, spans):
            tape = self.tape(m, span)
            c, out, right = self.frame(m)
            mine = []
            for k in self.tree.query(tape, predicate="intersects"):
                k = int(k)
                if not on_foot and not self.street[k]:
                    continue
                e = self.edges[k]
                for g in _parts(e.line.intersection(tape)):
                    if g.is_empty:
                        continue
                    for xy in ([g.coords[0]] if g.geom_type == "Point" else list(g.coords)):
                        s_at = e.line.project(Point(xy))
                        tx, tn = _tangent(e.line, s_at)
                        along = tx * out[0] + tn * out[1]
                        if self.street[k]:
                            t = (xy[0] - c[0]) * right[0] + (xy[1] - c[1]) * right[1]
                            reach = (e.width / 2.0) / max(abs(along), 0.2) - 0.8
                            if t - span[0] < reach or span[1] - t < reach:
                                continue
                        cuts.setdefault(k, []).append(s_at)
                        mine.append((k, s_at, 1.0 if along > 0.0 else -1.0))
            made.append(mine)
        parent: dict = {}

        def find(v):
            while parent.setdefault(v, v) != v:
                parent[v] = parent[parent[v]]
                v = parent[v]
            return v

        def join(u, v):
            ru, rv = find(u), find(v)
            if ru != rv:
                parent[ru] = rv

        for k, e in enumerate(self.edges):
            if on_foot or self.street[k]:
                join(("n", e.a), ("p", k, 0))
                join(("n", e.b), ("p", k, len(cuts.get(k, ()))))

        def piece(k, s_at):
            return ("p", k, sum(1 for c in cuts.get(k, ()) if c < s_at))

        home = find(piece(*self.start))
        sides = []          # for each closure: what is before its tape, and what is past it
        for mine in made:
            ins, outs = set(), set()
            for k, s_at, way in mine:
                before, after = find(piece(k, s_at - 0.02)), find(piece(k, s_at + 0.02))
                ins.add(before if way > 0 else after)
                outs.add(after if way > 0 else before)
            sides.append((ins, outs))
        return {"cuts": cuts, "made": made, "find": find, "piece": piece, "home": home, "sides": sides}

    def reachable(self, closures: list, told: dict) -> list:
        """Leaves out the closures nobody can come to. One on a street into a given-up
        junction that no way leads to, street or footpath, faces a stretch nobody is on. One
        where a street leaves the map is left out only if it is past another closure's tape:
        otherwise it stands, whether or not a mapped way leads to it, because there is open
        ground between buildings that no map shows."""
        closures = list(closures)
        told["left_out_as_out_of_reach"] = 0
        for _ in range(8):
            f = self.flood(closures, [(-self.half(m), self.half(m)) for m in closures], True)
            home = f["home"]
            touched = [home in ins or home in outs for ins, outs in f["sides"]]
            drop = {i for i, m in enumerate(closures) if not touched[i] and not m["at_the_edge"]}
            if not drop:
                past = {}           # what lies past the tape of a closure that can be come to
                for i, (ins, outs) in enumerate(f["sides"]):
                    if home in ins:
                        for root in outs:
                            past.setdefault(root, set()).add(i)
                drop = {i for i, (ins, _outs) in enumerate(f["sides"])
                        if not touched[i] and any(past.get(root, set()) - {i} for root in ins)}
            if not drop:
                told["stand_where_no_mapped_way_comes"] = touched.count(False)
                # Footpaths are not closed: the unseen wall round the map is what stops
                # anyone who follows one out, or round the back of a tape.
                told["footpaths_lead_round_behind"] = sum(1 for _ins, outs in f["sides"] if home in outs)
                break
            told["left_out_as_out_of_reach"] += len(drop)
            closures = [m for i, m in enumerate(closures) if i not in drop]
        return closures

    def own(self, mine: list, f: dict):
        """The streets one closure is what closes: those its tape cuts with the start on one
        side only, as (way, distance along it); and those ways together with the ones that
        lead up to the tape with no junction between."""
        home, find = f["home"], f["find"]
        cut, lead = [], set()
        for k, s_at, way in mine:
            if (find(f["piece"](k, s_at - 0.02)) == home) == (find(f["piece"](k, s_at + 0.02)) == home):
                continue
            cut.append((k, s_at))
            lead.add(k)
            e = self.edges[k]
            nid = e.a if way > 0 else e.b
            for _ in range(4):
                onward = self._arms(nid, e.id)
                if self.degree[nid] != 2 or len(onward) != 1:
                    break
                e = onward[0]
                lead.add(e.id)
                nid = e.b if e.a == nid else e.a
        return cut, lead

    def lanes(self, shape, f: dict, but: set, spare: float) -> list:
        """The carriageways of the streets near a shape that can still be driven, each made
        narrower by spare metres; not those of the ways in but."""
        out = []
        for k in self.tree.query(shape, predicate="dwithin", distance=25.0):
            k = int(k)
            e = self.edges[k]
            if not self.street[k] or k in but or e.line.distance(shape) > e.width / 2.0 - spare:
                continue
            bounds = [0.0] + sorted(f["cuts"].get(k, ())) + [e.line.length]
            for p in range(len(bounds) - 1):
                if bounds[p + 1] - bounds[p] >= 0.05 and f["find"](("p", k, p)) == f["home"]:
                    out.append(substring(e.line, bounds[p], bounds[p + 1]).buffer(e.width / 2.0 - spare, cap_style="flat"))
        return out

    def car_fits(self, m: dict, mine: list, f: dict) -> bool:
        """Whether a patrol car in front of a closure's tape stands clear of every street that
        is still open, other than the one it is there to close."""
        c, out, right = self.frame(m)
        turn = math.pi / 2.0 + CAR_YAW
        # the way the car points, as the game turns it (src/world/cordon.gd), z being south
        lx = -out[0] * math.cos(turn) + out[1] * math.sin(turn)
        ln = -(out[0] * math.sin(turn) + out[1] * math.cos(turn))
        mx, mn = c[0] - out[0] * CAR_SETBACK, c[1] - out[1] * CAR_SETBACK
        car = Polygon([(mx + lx * a - ln * b, mn + ln * a + lx * b)
                       for a, b in ((-2.4, -1.0), (2.4, -1.0), (2.4, 1.0), (-2.4, 1.0))])
        return not any(car.intersects(lane) for lane in self.lanes(car, f, self.own(mine, f)[1], 0.2))

    def trim(self, closures: list, f: dict) -> list:
        """How far each tape runs to either side of the middle of its road: as far as the
        buildings, or as far as a street that is open, whichever comes first. A tape is for
        the street it closes and never lies in the next one."""
        spans = []
        for m, mine in zip(closures, f["made"]):
            c, out, right = self.frame(m)
            half = self.half(m)
            lo, hi = -half, half
            # What it has to cover whatever else happens: its own road, and the whole width of
            # every street that it is what closes.
            least = [-min(m["width"] / 2.0, half), min(m["width"] / 2.0, half)]
            cut, lead = self.own(mine, f)
            for k, s_at in cut:
                e = self.edges[k]
                at = e.line.interpolate(s_at)
                tx, tn = _tangent(e.line, s_at)
                t = (at.x - c[0]) * right[0] + (at.y - c[1]) * right[1]
                reach = (e.width / 2.0) / max(abs(tx * out[0] + tn * out[1]), 0.2)
                least = [max(min(least[0], t - reach), -half), min(max(least[1], t + reach), half)]
            tape = self.tape(m)
            for zone in self.lanes(tape, f, lead, -0.3):
                for g in _parts(tape.intersection(zone)):
                    if g.is_empty or g.geom_type != "LineString":
                        continue
                    ts = [(x - c[0]) * right[0] + (y - c[1]) * right[1] for x, y in g.coords]
                    t0, t1 = min(ts), max(ts)
                    if t0 < least[0]:
                        lo = max(lo, min(t1, least[0]))
                    if t1 > least[1]:
                        hi = min(hi, max(t0, least[1]))
            spans.append((lo, hi))
        return spans

    def corners(self, closures: list, spans: list):
        """Where two tapes cross, each is ended at the other, so that they meet at a corner.
        Returns the pairs that cannot be: one would end on the other's carriageway, or they
        face opposite ways."""
        spans = list(spans)
        stuck, made = [], 0
        tree = STRtree([self.tape(m, s) for m, s in zip(closures, spans)])
        for i in range(len(closures)):
            for j in sorted(int(j) for j in tree.query(self.tape(closures[i], spans[i]), predicate="intersects")):
                if j <= i:
                    continue
                hit = self.tape(closures[i], spans[i]).intersection(self.tape(closures[j], spans[j]))
                if hit.is_empty:
                    continue
                if hit.geom_type != "Point":
                    stuck.append((i, j))
                    continue
                at, inward, fits = [], [], True
                for m in (closures[i], closures[j]):
                    c, _out, right = self.frame(m)
                    t = (hit.x - c[0]) * right[0] + (hit.y - c[1]) * right[1]
                    at.append(t)
                    # from the crossing back along the tape towards the middle of its road
                    inward.append((-right[0], -right[1]) if t >= 0.0 else right)
                    fits = fits and abs(t) >= min(m["width"] / 2.0, self.half(m)) + 0.3
                out_i, out_j = self.frame(closures[i])[1], self.frame(closures[j])[1]
                past_i = inward[1][0] * out_i[0] + inward[1][1] * out_i[1] > 0.0     # j's tape runs on past i's
                past_j = inward[0][0] * out_j[0] + inward[0][1] * out_j[1] > 0.0
                if not fits or past_i != past_j:
                    stuck.append((i, j))
                    continue
                for k, t in ((i, at[0]), (j, at[1])):
                    spans[k] = (spans[k][0], min(spans[k][1], t)) if t >= 0.0 else (max(spans[k][0], t), spans[k][1])
                made += 1
        return spans, stuck, made

    def join(self, closures: list, spans: list, f: dict):
        """An end of one tape that stops a little short of another tape is run on until the
        two meet, so that nobody walks out between them. Not across a street that is open."""
        spans = [list(sp) for sp in spans]
        made = 0
        for _ in range(3):              # an end that has moved may bring another within reach
            tapes = [self.tape(m, sp) for m, sp in zip(closures, spans)]
            tree = STRtree(tapes)
            moved = False
            for i, m in enumerate(closures):
                c, _out, right = self.frame(m)
                for side in (0, 1):
                    t_end = spans[i][side]
                    end = Point(c[0] + right[0] * t_end, c[1] + right[1] * t_end)
                    for j in sorted(int(j) for j in tree.query(end.buffer(JOIN_GAP))):
                        if j == i or not 0.02 < end.distance(tapes[j]) <= JOIN_GAP:
                            continue
                        cj, _oj, rj = self.frame(closures[j])
                        det = rj[0] * right[1] - right[0] * rj[1]
                        if abs(det) < 0.2:
                            continue        # they run side by side and never meet
                        qx, qn = cj[0] - c[0], cj[1] - c[1]
                        t = (rj[0] * qn - qx * rj[1]) / det
                        u = (right[0] * qn - right[1] * qx) / det
                        grow = t - t_end if side == 1 else t_end - t
                        past = max(spans[j][0] - u, u - spans[j][1], 0.0)
                        if not 0.0 < grow <= JOIN_RUN or past > JOIN_RUN:
                            continue
                        meet = (c[0] + right[0] * t, c[1] + right[1] * t)
                        added = [LineString([(end.x, end.y), meet])]
                        if past > 0.0:
                            t_j = spans[j][0] if u < spans[j][0] else spans[j][1]
                            added.append(LineString([(cj[0] + rj[0] * t_j, cj[1] + rj[1] * t_j), meet]))
                        if any(self._crosses_open_street(line, f) for line in added):
                            continue
                        spans[i][side] = t
                        if past > 0.0:
                            spans[j][0 if u < spans[j][0] else 1] = u
                        elif u - spans[j][0] < 1.0:
                            spans[j][0] = u         # the other ended just past the meeting place: a corner
                        elif spans[j][1] - u < 1.0:
                            spans[j][1] = u
                        moved = True
                        made += 1
                        break
            if not moved:
                break
        return [tuple(sp) for sp in spans], made

    def _crosses_open_street(self, line: LineString, f: dict) -> bool:
        """Whether a line crosses the middle of a street where it can still be driven."""
        for k in self.tree.query(line, predicate="intersects"):
            k = int(k)
            if not self.street[k]:
                continue
            for g in _parts(self.edges[k].line.intersection(line)):
                if g.is_empty:
                    continue
                s_at = self.edges[k].line.project(Point(g.coords[0]))
                if f["find"](f["piece"](k, s_at)) == f["home"]:
                    return True
        return False

    def solve(self, told: dict):
        """The closures and how far each one's tape runs."""
        kept, spans, stuck, leaks = [], [], [], []
        for _ in range(40):
            raw = self.place()
            # A junction where all but one of the streets are closed at its mouth is only the
            # end of that one street: the street is closed a little way back instead.
            shut: dict = {}
            for r in raw:
                for nid in r["stops"]:
                    shut.setdefault(nid, set()).add(r["edge"])
            dead = {nid for nid, arms in shut.items()
                    if self.degree[nid] >= 3 and self.degree[nid] - len(arms) < 2} - self.given_up
            if dead:
                self.given_up |= dead
                continue
            merged = self.merge(raw)
            kept = self.reachable(merged, told) if self.start is not None else merged
            # a closure too near a junction to stand clear of the streets that meet there
            tight = set().union(*[m["tight"] for m in kept]) - self.given_up if kept else set()
            if tight:
                self.given_up |= tight
                continue
            full = [(-self.half(m), self.half(m)) for m in kept]
            spans = self.trim(kept, self.flood(kept, full, False)) if self.start is not None else full
            spans, stuck, made = self.corners(kept, spans)
            told["corners_where_two_tapes_meet"] = made
            more = set()
            for i, j in stuck:
                more |= kept[i]["stops"] | kept[j]["stops"]
            more -= self.given_up
            if more:
                self.given_up |= more
                continue
            if self.start is None:
                break
            spans, joined = self.join(kept, spans, self.flood(kept, spans, False))
            told["tape_ends_run_on_to_meet_another"] = joined
            f = self.flood(kept, spans, False)
            leaks = [number for number, (e, s, _sign, _clipped) in enumerate(self.crossings)
                     if f["find"](f["piece"](e.id, s - 0.02)) == f["home"] or f["find"](f["piece"](e.id, s + 0.02)) == f["home"]]
            new = set(leaks) - self.forced
            # One made of several that still lets a street out is taken apart again.
            lone = set()
            for m in kept:
                if len(m["keys"]) > 1 and m["numbers"] & set(leaks) & self.forced:
                    lone |= set(m["keys"])
            lone -= self.alone
            if not new and not lone:
                break
            self.forced |= new
            self.alone |= lone
        told["junctions_given_up"] = len(self.given_up)
        told["closed_where_they_leave_after_all"] = len(self.forced)
        told["streets_out_with_no_tape"] = len(leaks)
        told["pairs_of_tapes_that_cross"] = len(stuck)
        told["tapes_not_their_street's_width"] = sum(
            1 for m, sp in zip(kept, spans) if abs(sp[0] + self.half(m)) > 0.005 or abs(sp[1] - self.half(m)) > 0.005)
        if self.start is not None and kept:
            f = self.flood(kept, spans, False)
            for m, mine in zip(kept, f["made"]):
                m["car_room"] = m["car_room"] and self.car_fits(m, mine, f)
        told["closures"] = len(kept)
        return kept, spans


def make_exits(net, terrain, boundary: Polygon, height=None, start=None, notes=None):
    """Where the roads out of the playable map are closed. height(edge, x, n): how high a road
    is at a point of it, for a road that is on a bridge there; the ground's height if not
    given. start: (x, n) of where the player begins. notes: a dict to be told what was done.

    A street has left the map when it is EDGE_BAND metres past the edge: one that only dips
    over the edge and comes back stays open. A street that leaves is closed EXIT_INSET metres
    inside the edge, or short of the first junction if that comes sooner: at the nearest
    place where a tape across it stands clear of every other street, and further back, with
    room for a patrol car in front of the tape, if there is room inside the edge. A junction
    too near the edge for that, one left with a single street open, or one where two
    closures would stand in one another, is given up to the outside instead, and the streets
    that lead into it are closed a little way back. The streets are then followed from the
    start. A closure nobody can come to is left out. A tape stops short of any street that
    is still open; where two tapes cross they are made to meet at a corner, and an end that
    stops just short of another tape is run on to it. A street that comes to the edge with
    no tape across it after all that is closed where it leaves.

    Each closure: x, y, z of the middle of its road, dir_x and dir_z the way out of the map,
    width of the road, street_width from wall to wall, and car: 1 if a patrol car stands in
    front of it. Its tape runs street_width and a little more, centred on the road, unless
    "tape" says from where to where (tape_span)."""
    told: dict = {}
    cordon = _Cordon(net, boundary, start)
    merged, spans = cordon.solve(told)
    if notes is not None:
        look = notes.pop("_look", None)
        notes.update(told)
        if look is not None:          # for whoever is looking into a closure: how each came about
            notes["_look"] = {"given_up": sorted(cordon.given_up), "forced": sorted(cordon.forced),
                              "crossings": cordon.crossings,
                              "closures": [{"x": m["x"], "n": m["n"], "name": m["name"], "edge": m["edge"], "span": span,
                                            "stops": sorted(m["stops"]), "at_the_edge": m["at_the_edge"]}
                                           for m, span in zip(merged, spans)]}
    out = []
    for m, span in zip(merged, spans):
        y = terrain.y1(m["x"], m["n"]) if height is None else \
            float(height(net.edges[m["edge"]], np.array([m["x"]]), np.array([m["n"]]))[0])
        q = {"x": r2(m["x"]), "y": r2(y), "z": r2(-m["n"]),
             "dir_x": round(m["dx"], 4), "dir_z": round(-m["dn"], 4), "width": r2(m["width"]),
             "name": m["name"], "kind": m["kind"], "street_width": r2(m["street_width"])}
        half = _Cordon.half(m)
        if abs(span[0] + half) > 0.005 or abs(span[1] - half) > 0.005:
            # Not from wall to wall: cut short at a street that is open, or at another tape,
            # or run on to one. From here to here along the tape, in metres from the middle
            # of the road, to the right for someone looking out of the map.
            q["tape"] = [r2(span[0]), r2(span[1])]
        q["_car_room"] = m["car_room"]
        out.append(q)
    out.sort(key=lambda q: (q["name"], q["x"], q["z"]))
    # A patrol car across every road wide enough to take one, the widest roads first, none
    # where another already stands, none where it would stand in a street that is open, and
    # none where it could not stand on its wheels: across a ramp, or on ground that folds
    # under it. Said here and not worked out by the game, so that it comes out the same
    # whichever tile the game happens to load first.
    turn = math.pi / 2.0 + CAR_YAW
    stood = []
    for k in sorted(range(len(out)), key=lambda k: (-max(out[k]["street_width"], 3.0), k)):
        q = out[k]
        q["car"] = 0
        if q["kind"] != "road" or max(q["street_width"], 3.0) < CAR_ROAD or not q.pop("_car_room"):
            continue
        sx, sz = q["x"] - q["dir_x"] * CAR_SETBACK, q["z"] - q["dir_z"] * CAR_SETBACK
        if not all(math.hypot(sx - ox, sz - oz) >= CAR_ROOM for ox, oz in stood):
            continue
        # The way the car points, as the game turns it (src/world/cordon.gd): the way back
        # into the map, turned about the upright by a quarter turn and a little more.
        lx = -q["dir_x"] * math.cos(turn) - q["dir_z"] * math.sin(turn)
        lz = q["dir_x"] * math.sin(turn) - q["dir_z"] * math.cos(turn)
        on_a_bridge = abs(terrain.y1(q["x"], -q["z"]) - q["y"]) > 1.0      # as level as it was made
        if on_a_bridge or _stands_level(terrain, sx, -sz, lx, -lz, "car"):
            stood.append((sx, sz))
            q["car"] = 1
    for q in out:
        q.pop("_car_room", None)
    return out


def wall_out(exits: list, boundary: Polygon) -> float:
    """How far outside the edge of the map the unseen wall round it has to stand, to stand
    behind every closure: some are in the band past the edge, and a wide tape across a
    street that leaves at a slant reaches a good way further."""
    far = EDGE_BAND + WALL_PAST_TAPE
    for q in exits:
        for xy in closure_ground(q).exterior.coords:
            corner = Point(xy)
            if not boundary.contains(corner):
                far = max(far, boundary.exterior.distance(corner))
    return float(math.ceil(far + 1.0))


def tape_span(exit: dict):
    """How far a closure's tape runs to either side of the middle of its road."""
    half = max(exit.get("street_width", exit["width"]), 3.0) / 2.0 + TAPE_PAST_STREET
    span = exit.get("tape")
    return (float(span[0]), float(span[1])) if span else (-half, half)


def closure_ground(exit: dict) -> Polygon:
    """The ground one closure takes up, from a metre inside its tape to the far side of what
    is solid behind it, and a little beyond the last post at either end. Nothing is parked in
    it: a vehicle there would have the tape through it, or be shoved aside by what is solid.
    A closure can be several times wider than the kerb the police clear round its middle."""
    cx, cn = exit["x"], -exit["z"]
    ox, on = exit["dir_x"], -exit["dir_z"]
    ax, an = on, -ox
    lo, hi = tape_span(exit)
    return Polygon([(cx + ax * a + ox * b, cn + an * a + on * b)
                    for a, b in ((lo - 0.7, -1.0), (hi + 0.7, -1.0), (hi + 0.7, WALL_PAST_TAPE + 0.6), (lo - 0.7, WALL_PAST_TAPE + 0.6))])


def _stands_level(terrain, cx, cn, tx, tn, kind) -> bool:
    """True where a vehicle parked here would stand on all its wheels: the ground under them
    near enough one flat piece, and no steeper than a street is. The ground is an 8 m grid of
    flat triangles, and where the survey changes quickly (beside a railway cutting, on a ramp)
    two of them can meet in a ridge under a car, or lean a fifth of the way over."""
    length, width = SLOT[kind]
    a, b = length * 0.3, width * 0.4
    xs = np.array([cx + tx * sa * a - tn * sb * b for sa, sb in ((-1, -1), (-1, 1), (1, -1), (1, 1))] + [cx])
    ns = np.array([cn + tn * sa * a + tx * sb * b for sa, sb in ((-1, -1), (-1, 1), (1, -1), (1, 1))] + [cn])
    h = terrain.y(xs, ns)
    if abs(h[0] + h[3] - h[1] - h[2]) > PARK_TWIST:                       # not one plane
        return False
    if abs(h[4] - float(np.mean(h[:4]))) > PARK_TWIST / 2.0:                # a ridge or a dip under the middle
        return False
    along = abs((h[2] + h[3]) - (h[0] + h[1])) / (4.0 * a)
    across = abs((h[1] + h[3]) - (h[0] + h[2])) / (4.0 * b)
    return along <= PARK_STEEP and across <= PARK_STEEP


def make_parking(look, terrain, rect, surfaces: dict, inner: Polygon, keep_clear=(), keep_out=()):
    """Kerbside slots for the tile `rect` (x0, n0, x1, n1). surfaces: roads.Surfaces.window()
    for a window that holds it. inner: where parking is allowed at all. keep_clear: (x, n,
    radius) of spots that are to stay empty. keep_out: outlines no slot may reach into, the
    ground of the closures (closure_ground). Every slot of every road near the tile is worked
    out, in the same order whichever tile asks, so that two tiles agree about which of two
    slots that would overlap is the one that stays. Returns (the tile's own slots, the
    outlines of all the slots near it)."""
    x0, n0, x1, n1 = rect
    m = PARK_REACH
    patch = box(x0 - m - 8.0, n0 - m - 8.0, x1 + m + 8.0, n1 + m + 8.0)
    blocks = [b for b in surfaces["road_blocks"] if b.intersects(patch)]
    block_tree = STRtree(blocks) if blocks else None
    window = surfaces["window"]
    shapely.prepare(inner)
    out_tree = STRtree(list(keep_out)) if len(keep_out) else None
    slots, rects = [], []
    for e in look.edges_near(rect, m):
        if e.kind != "drive" or e.cls not in PARK_CLASSES or e.pair >= 0 or e.passage or e.bridge or e.deck or e.tunnel:
            continue
        if e.line.length < 16.0:
            continue
        half = e.width / 2.0
        both = e.width - 2.0 * (KERB_GAP + SLOT["car"][1]) >= CLEAR_MIN + 1.6 and e.oneway == 0
        one = e.width - (KERB_GAP + SLOT["car"][1]) >= CLEAR_MIN
        if not one:
            continue
        pick = 1 if hash01(e.name or e.id, "side") < 0.5 else -1
        sides = [1, -1] if both else [pick]

        def setback(nid):
            if look.nodes[nid].signal or look.carriage_deg[nid] >= 3 or look.carriage_deg[nid] == 1:
                return JUNCTION_SETBACK
            return 1.0
        s_lo, s_hi = setback(e.a), e.line.length - setback(e.b)
        banned = []
        for c in look.cross_by_edge.get(e.id, []):
            cs = e.line.project(Point(c["x"], c["n"]))
            banned.append((cs - JUNCTION_SETBACK, cs + JUNCTION_SETBACK))
        for side in sides:
            s = s_lo + 2.0 * hash01(e.id, side, "start")
            run_left = 0
            run_kind = "car"
            i = 0
            while s < s_hi:
                if run_left == 0:
                    r = hash01(e.id, side, i, "run")
                    if i > 0:
                        s += 5.0 + 9.0 * hash01(e.id, side, i, "gap")
                    run_kind = "scooter" if r < 0.10 else "car"
                    run_left = (4 + int(hash01(e.id, side, i, "n") * 4)) if run_kind == "scooter" \
                        else (2 + int(hash01(e.id, side, i, "n") * 6))
                kind = run_kind
                if kind == "car" and hash01(e.id, side, i, "van") < 0.14:
                    kind = "van"
                length, width = SLOT[kind]
                s_mid = s + length / 2.0
                number = i
                i += 1
                run_left -= 1
                if s + length > s_hi:
                    break
                if any(lo < s_mid + length / 2.0 and s_mid - length / 2.0 < hi for lo, hi in banned):
                    s += length + 0.6
                    run_left = 0
                    continue
                p = e.line.interpolate(s_mid)
                if not patch.contains(p):
                    s += length + (0.15 if kind == "scooter" else 0.6)
                    continue
                tx, tn = _tangent(e.line, s_mid)
                t0 = _tangent(e.line, s)
                t1 = _tangent(e.line, s + length)
                if t0[0] * t1[0] + t0[1] * t1[1] < math.cos(math.radians(10.0)):
                    s += length + 0.6
                    continue
                lx, ln_ = -tn * side, tx * side                       # towards this kerb
                off = half - KERB_GAP - width / 2.0
                cx, cn = p.x + lx * off, p.y + ln_ * off
                hx, hn = (tx, tn)
                if e.oneway == -1 or (e.oneway == 0 and side == -1):
                    hx, hn = -tx, -tn                                 # traffic on this kerb runs b -> a
                fx, fn = (-lx, -ln_) if kind == "scooter" else (hx, hn)   # a scooter stands nose to the road
                outline = Polygon([(cx + tx * a * length / 2 + lx * b * width / 2,
                                    cn + tn * a * length / 2 + ln_ * b * width / 2)
                                   for a, b in ((-1, -1), (1, -1), (1, 1), (-1, 1))])
                inside = outline.buffer(-0.04)
                on_road = window.contains(inside) and (
                    block_tree is None or not len(block_tree.query(inside, predicate="intersects")))
                clear = all(math.hypot(cx - kx, cn - kn) > kr for kx, kn, kr in keep_clear) and (
                    out_tree is None or not len(out_tree.query(outline, predicate="intersects")))
                if on_road and clear and inner.contains(Point(cx, cn)) and _stands_level(terrain, cx, cn, tx, tn, kind):
                    slots.append({"x": r2(cx), "y": r2(terrain.y1(cx, cn)), "z": r2(-cn),
                                  "heading_deg": round(heading_deg(fx, fn), 1), "kind": kind,
                                  "id": "%d.%d.%d" % (e.id, side, number), "_at": (cx, cn)})
                    rects.append(outline)
                s += length + (0.15 if kind == "scooter" else 0.6)
    # drop slots that collide with one another (inside corners, parallel edges)
    if rects:
        tree = STRtree(rects)
        keep = [True] * len(rects)
        for i, r in enumerate(rects):
            if not keep[i]:
                continue
            for j in tree.query(r):
                j = int(j)
                if j > i and keep[j] and rects[j].intersection(r).area > 0.05:
                    keep[j] = False
        slots = [s for s, k in zip(slots, keep) if k]
        rects = [r for r, k in zip(rects, keep) if k]
    own = []
    for slot in slots:
        cx, cn = slot.pop("_at")
        if x0 <= cx < x1 and n0 <= cn < n1:
            own.append(slot)
    return own, rects


def make_helipads(units, terrain, boundary: Polygon, store=None, want: int = 40, apart: float = 450.0):
    """Flat roofs big enough for a 10 m rotor with margin, spread out, at varied heights. Plus Centre Point.
    store: the survey, to check that a roof is as flat as its outline suggests."""
    inner = boundary.buffer(-45.0)
    shapely.prepare(inner)

    def roof(u):
        circle = shapely.maximum_inscribed_circle(u.poly, tolerance=0.5)
        cc = list(circle.coords)
        return cc[0][0], cc[0][1], math.hypot(cc[1][0] - cc[0][0], cc[1][1] - cc[0][1])

    def flatness(cx, cn):
        if store is None:
            return None
        win = store.window(cx - 7.0, cn - 7.0, cx + 7.0, cn + 7.0).dsm
        if not win.size or np.isnan(win).all():
            return None
        return float(np.nanpercentile(win, 90) - np.nanpercentile(win, 10))

    chosen = []
    cp_units = [u for u in units if u.place_key == "centre_point"]
    if cp_units:
        u = max(cp_units, key=lambda q: q.height)
        cx, cn, radius = roof(u)
        chosen.append({"u": u, "x": cx, "n": cn, "r": radius, "flat": None, "key": "centre_point"})
    # the likeliest roofs first: big, and of a middling height
    likely = [u for u in units if u.min_height <= 0.0 and u.poly.area >= 380.0 and 12.0 <= u.height <= 90.0
              and u.place_key != "centre_point"]
    likely.sort(key=lambda u: (-min(u.poly.area, 4000.0), u.key))
    pool = []
    for u in likely[:6000]:
        c = u.poly.representative_point()
        if not inner.contains(c):
            continue
        cx, cn, radius = roof(u)
        if radius < 8.5:
            continue
        pool.append({"u": u, "x": cx, "n": cn, "r": radius, "flat": None})
    while pool and len(chosen) < want + (1 if cp_units else 0):
        def score(c):
            if not chosen:
                return -math.hypot(c["x"], c["n"])
            dmin = min(math.hypot(c["x"] - o["x"], c["n"] - o["n"]) for o in chosen)
            hmin = min(abs(c["u"].height - o["u"].height) for o in chosen)
            return min(dmin, 3.0 * apart) / (3.0 * apart) + 0.25 * min(hmin, 12.0) / 12.0 + 0.1 * min(c["r"], 14.0) / 14.0
        best = max(pool, key=score)
        pool.remove(best)
        best["flat"] = flatness(best["x"], best["n"])
        if best["flat"] is not None and best["flat"] >= 0.9:
            continue                                  # plant, a pitched roof or a lift tower in the way
        chosen.append(best)
        pool = [c for c in pool if math.hypot(c["x"] - best["x"], c["n"] - best["n"]) > apart]
    out = []
    for c in chosen:
        u = c["u"]
        ext = np.asarray(u.poly.exterior.coords)[:, :2]
        base_y = float(np.mean(terrain.y(ext[:, 0], ext[:, 1]))) + ground_mod.KERB_H
        item = {"x": r2(c["x"]), "y": r2(base_y + u.height), "z": r2(-c["n"]),
                "radius": r2(max(5.5, min(c["r"] - 1.0, 9.0))), "height_above_ground": r2(u.height),
                "roof_clear_radius": r2(c["r"])}
        if c.get("key"):
            item["key"] = c["key"]
        if c["flat"] is not None:
            item["lidar_roughness_m"] = r2(c["flat"])
        out.append(item)
    return out
