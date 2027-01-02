"""Read the OSM extract and keep only what the map needs.

Names are dropped here, on import: the only `name` values that survive are
those of streets (highway ways). Buildings, shops, venues and every other
named thing come through as bare geometry. A few fixed place keys
(centre_point and friends) are located by tag while reading and then carried
only under those keys.
"""
from __future__ import annotations

import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path

from shapely.geometry import LineString, Polygon
from shapely.ops import polygonize, unary_union
from shapely.validation import make_valid

from common import ll_to_plan

DRIVABLE = {
    "motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
    "residential", "service", "living_street",
    "motorway_link", "trunk_link", "primary_link", "secondary_link", "tertiary_link",
}
FOOT = {"footway", "path", "pedestrian", "cycleway", "steps"}


@dataclass
class Way:
    id: int
    refs: list[int]
    tags: dict


@dataclass
class Building:
    id: str                 # "w123" / "r45": only used for stable hashing, never written out
    poly: Polygon           # plan frame
    levels: float | None
    height: float | None    # tagged height, metres
    min_height: float
    is_part: bool
    kind: str               # building=* value
    material: str           # building:material / building:colour hints, lower case
    has_shop: bool = False
    place_key: str = ""     # e.g. "centre_point"


@dataclass
class OsmData:
    nodes: dict = field(default_factory=dict)        # id -> (x, n)
    node_tags: dict = field(default_factory=dict)    # id -> tags (only nodes that have any)
    ways: dict = field(default_factory=dict)         # id -> Way
    relations: list = field(default_factory=list)    # (id, members[(type, ref, role)], tags)
    highways: list = field(default_factory=list)     # Way
    buildings: list = field(default_factory=list)    # Building
    greens: list = field(default_factory=list)       # Polygon (parks, gardens, grass)
    waters: list = field(default_factory=list)       # Polygon
    water_kinds: list = field(default_factory=list)  # one for each of waters: "river", "canal", "lake", ...
    bridges: list = field(default_factory=list)      # Polygon: the mapped outline of a bridge's deck
    rail_land: list = field(default_factory=list)    # Polygon: land a railway runs over
    rails: list = field(default_factory=list)        # (LineString, "bridge" | "tunnel" | ""): one track
    ped_areas: list = field(default_factory=list)    # Polygon (highway=pedestrian area=yes)
    poi_points: list = field(default_factory=list)   # (x, n) of shops/food/venues, no names
    counts: dict = field(default_factory=dict)
    converted_by: str = ""                           # how latitude and longitude were turned into the grid


def _num(text):
    if text is None:
        return None
    t = str(text).strip().lower().replace(",", ".")
    for suffix in ("metres", "meters", "metre", "meter", "m"):
        if t.endswith(suffix):
            t = t[: -len(suffix)].strip()
            break
    try:
        return float(t.split(";")[0])
    except ValueError:
        return None


def _ring_poly(coords):
    if len(coords) < 4:
        return None
    try:
        p = Polygon(coords)
    except Exception:
        return None
    if not p.is_valid:
        p = make_valid(p)
        if p.geom_type != "Polygon":
            polys = [g for g in getattr(p, "geoms", []) if g.geom_type == "Polygon"]
            if not polys:
                return None
            p = max(polys, key=lambda g: g.area)
    if p.is_empty or p.area < 0.5:
        return None
    return p


def _relation_polys(members, ways, nodes):
    """Multipolygon relation -> list of Polygons (outers minus inners)."""
    outer_lines, inner_lines = [], []
    for mtype, ref, role in members:
        if mtype != "way" or ref not in ways:
            continue
        pts = [nodes[r] for r in ways[ref].refs if r in nodes]
        if len(pts) < 2:
            continue
        (inner_lines if role == "inner" else outer_lines).append(LineString(pts))
    if not outer_lines:
        return []
    outers = list(polygonize(unary_union(outer_lines)))
    inners = list(polygonize(unary_union(inner_lines))) if inner_lines else []
    out = []
    hole = unary_union(inners) if inners else None
    for o in outers:
        p = o.difference(hole) if hole is not None else o
        if p.is_empty:
            continue
        if p.geom_type == "Polygon":
            out.append(p)
        else:
            out.extend(g for g in getattr(p, "geoms", []) if g.geom_type == "Polygon" and g.area > 0.5)
    return out


PLACE_BUILDING_NAMES = {
    "centre point tower": "centre_point",
    "centre point": "centre_point",
}

POI_KEYS = ("shop", "amenity", "tourism", "leisure", "craft")
SHOP_AMENITIES = {"restaurant", "cafe", "pub", "bar", "fast_food", "bank", "pharmacy", "nightclub",
                  "theatre", "cinema", "bureau_de_change", "ice_cream", "casino", "biergarten"}


GREEN_LEISURE = ("park", "garden", "common", "recreation_ground")
GREEN_LANDUSE = ("grass", "village_green", "flowerbed", "meadow", "recreation_ground", "cemetery", "forest")
GREEN_NATURAL = ("shrubbery", "scrub", "wood", "grassland", "heath")


def _area_kind(t: dict) -> str:
    """What an outline is to the map: "green", "water", "plaza", "bridge" or ""."""
    if t.get("natural") == "water" or t.get("waterway") in ("riverbank", "dock", "canal") \
            or t.get("landuse") in ("basin", "reservoir") or t.get("amenity") == "fountain":
        return "water"
    if t.get("leisure") in GREEN_LEISURE or t.get("landuse") in GREEN_LANDUSE or t.get("natural") in GREEN_NATURAL:
        return "green"
    if t.get("highway") == "pedestrian" and (t.get("area") == "yes" or t.get("type") == "multipolygon"):
        return "plaza"
    if t.get("man_made") == "bridge":
        return "bridge"
    if t.get("landuse") == "railway":
        return "rail"
    return ""


def _water_kind(t: dict) -> str:
    if t.get("amenity") == "fountain":
        return "fountain"
    kind = t.get("water") or t.get("waterway") or t.get("landuse") or "water"
    if kind in ("riverbank", "river") or t.get("tidal") == "yes":
        return "river"
    if kind in ("canal", "dock", "basin", "lock"):
        return "canal"
    return "lake"


def _add_area(d: OsmData, kind: str, poly, t: dict) -> None:
    if kind == "green":
        d.greens.append(poly)
    elif kind == "water":
        d.waters.append(poly)
        d.water_kinds.append(_water_kind(t))
    elif kind == "plaza":
        d.ped_areas.append(poly)
    elif kind == "bridge":
        d.bridges.append(poly)
    elif kind == "rail":
        d.rail_land.append(poly)


NODE_KEYS = ("highway", "crossing", "crossing:markings", "traffic_signals:direction", "direction",
             "barrier", "entrance")
# Ways are kept if they carry one of these keys, or a multipolygon relation needs them.
WAY_KEYS = ("highway", "building", "building:part", "leisure", "landuse", "natural", "amenity",
            "waterway", "man_made", "water", "railway")
RAILWAYS = ("rail", "light_rail", "subway", "narrow_gauge", "tram")


def _note_node(d: OsmData, nid: int, tags: dict, counts: dict) -> None:
    """Keep what the map needs of a node's tags; names of shops and venues stop here."""
    is_poi = ("shop" in tags) or tags.get("amenity") in SHOP_AMENITIES
    if "name" in tags and any(k in tags for k in POI_KEYS + ("office",)):
        counts["named_poi"] += 1
    keep = {k: v for k, v in tags.items() if k in NODE_KEYS}
    if keep:
        d.node_tags[nid] = keep
    if is_poi:
        d.poi_points.append(nid)


def _read_xml(path: Path, d: OsmData, counts: dict) -> dict:
    """An OSM XML file, as the editing API returns it. Returns {node id: (lat, lon)}."""
    root = ET.parse(path).getroot()
    raw_nodes = {}
    for el in root:
        if el.tag == "node":
            nid = int(el.get("id"))
            raw_nodes[nid] = (float(el.get("lat")), float(el.get("lon")))
            tags = {t.get("k"): t.get("v") for t in el.findall("tag")}
            if tags:
                _note_node(d, nid, tags, counts)
        elif el.tag == "way":
            wid = int(el.get("id"))
            d.ways[wid] = Way(wid, [int(nd.get("ref")) for nd in el.findall("nd")],
                              {t.get("k"): t.get("v") for t in el.findall("tag")})
        elif el.tag == "relation":
            d.relations.append((int(el.get("id")),
                                [(m.get("type"), int(m.get("ref")), m.get("role")) for m in el.findall("member")],
                                {t.get("k"): t.get("v") for t in el.findall("tag")}))
    return raw_nodes


def _wanted_relation(tags: dict) -> bool:
    kind = tags.get("type", "")
    if kind.startswith("restriction"):
        return True
    if kind != "multipolygon":
        return False
    return any(k in tags for k in ("building", "building:part", "natural", "leisure", "landuse", "highway",
                                   "waterway", "man_made", "water"))


def _read_pbf(path: Path, ll_box: tuple, d: OsmData, counts: dict) -> dict:
    """A regional extract in PBF. Only what touches ll_box (west, south, east, north) is kept,
    and of that only the kinds of thing the map is made from. Returns {node id: (lat, lon)}."""
    import osmium

    west, south, east, north = ll_box
    member_types = {"n": "node", "w": "way", "r": "relation"}
    relations = []
    member_ways = set()
    for o in osmium.FileProcessor(str(path), osmium.osm.RELATION):
        tags = {t.k: t.v for t in o.tags}
        if not _wanted_relation(tags):
            continue
        members = [(member_types.get(m.type, m.type), m.ref, m.role) for m in o.members]
        relations.append((o.id, members, tags))
        member_ways.update(ref for typ, ref, _role in members if typ == "way")

    noted = {}
    for o in osmium.FileProcessor(str(path), osmium.osm.NODE).with_filter(osmium.filter.EmptyTagFilter()):
        loc = o.location
        if west <= loc.lon <= east and south <= loc.lat <= north:
            before = (len(d.node_tags), len(d.poi_points))
            _note_node(d, o.id, {t.k: t.v for t in o.tags}, counts)
            if (len(d.node_tags), len(d.poi_points)) != before:
                noted[o.id] = (loc.lat, loc.lon)

    raw_nodes = {}
    inside_ways = set()
    ways_with_places = osmium.FileProcessor(str(path), osmium.osm.NODE | osmium.osm.WAY).with_locations() \
        .with_filter(osmium.filter.EntityFilter(osmium.osm.WAY))
    for o in ways_with_places:
        member = o.id in member_ways
        if not member and not any(k in o.tags for k in WAY_KEYS):
            continue
        refs, pts, inside = [], [], False
        for nd in o.nodes:
            loc = nd.location
            if not loc.valid():
                continue
            lat, lon = loc.lat, loc.lon
            refs.append(nd.ref)
            pts.append((lat, lon))
            if west <= lon <= east and south <= lat <= north:
                inside = True
        if not inside and not member:
            continue
        if inside:
            inside_ways.add(o.id)
        d.ways[o.id] = Way(o.id, refs, {t.k: t.v for t in o.tags})
        for ref, pt in zip(refs, pts):
            raw_nodes[ref] = pt

    # a relation is kept when one of its ways reaches the box; the ways only it needed go again
    for rid, members, tags in relations:
        ways = [ref for typ, ref, _role in members if typ == "way"]
        if tags.get("type", "").startswith("restriction"):
            if all(ref in inside_ways for ref in ways) and ways:
                d.relations.append((rid, members, tags))
        elif any(ref in inside_ways for ref in ways):
            d.relations.append((rid, members, tags))
    needed = {ref for _rid, members, _tags in d.relations for typ, ref, _role in members if typ == "way"}
    for wid in [w for w in d.ways if w not in inside_ways and w not in needed]:
        del d.ways[wid]
    used = {r for w in d.ways.values() for r in w.refs}
    out = {nid: pt for nid, pt in raw_nodes.items() if nid in used}
    out.update(noted)
    return out


def load(path: Path, plan_box: tuple | None = None) -> OsmData:
    """path: an OSM XML file, or a .pbf extract, of which only what touches plan_box
    (x0, n0, x1, n1 in the plan frame) is read."""
    import numpy as np

    import common

    d = OsmData()
    counts = {"named_poi": 0}
    if str(path).endswith(".pbf"):
        x0, n0, x1, n1 = plan_box
        corners = [common.plan_to_ll(x, n) for x in (x0, x1) for n in (n0, n1)]
        ll_box = (min(c[1] for c in corners), min(c[0] for c in corners),
                  max(c[1] for c in corners), max(c[0] for c in corners))
        raw_nodes = _read_pbf(path, ll_box, d, counts)
    else:
        raw_nodes = _read_xml(path, d, counts)
    n_named_poi = counts["named_poi"]

    if raw_nodes:
        ids = np.fromiter(raw_nodes.keys(), dtype=np.int64, count=len(raw_nodes))
        ll = np.array(list(raw_nodes.values()), dtype=np.float64)
        if len(ids) > 20000:
            proj = common.Projection(ll[:, 1].min(), ll[:, 0].min(), ll[:, 1].max(), ll[:, 0].max())
            xs, ns = proj.plan(ll[:, 0], ll[:, 1])
            common.CONVERTER_NAME += " read off a 0.001 degree lattice"
        else:
            both = [ll_to_plan(lat, lon) for lat, lon in ll]
            xs, ns = [b[0] for b in both], [b[1] for b in both]
        d.nodes = {int(i): (float(x), float(n)) for i, x, n in zip(ids, xs, ns)}
        d.converted_by = common.CONVERTER_NAME
    d.poi_points = [d.nodes[n] for n in d.poi_points if n in d.nodes]
    d.node_tags = {nid: t for nid, t in d.node_tags.items() if nid in d.nodes}

    def make_building(bid, poly, tags, is_part):
        levels = _num(tags.get("building:levels"))
        roof_levels = _num(tags.get("roof:levels")) or 0.0
        if levels is not None:
            levels += roof_levels
        height = _num(tags.get("height")) or _num(tags.get("building:height"))
        min_h = _num(tags.get("min_height"))
        if min_h is None:
            ml = _num(tags.get("building:min_level"))
            min_h = ml * 3.5 if ml else 0.0
        name = (tags.get("name") or "").strip().lower()
        has_shop = ("shop" in tags) or tags.get("amenity") in SHOP_AMENITIES \
            or tags.get("building") in ("retail", "commercial")
        return Building(
            id=bid, poly=poly, levels=levels, height=height, min_height=min_h, is_part=is_part,
            kind=tags.get("building:part" if is_part else "building", "yes"),
            material=(tags.get("building:material", "") + " " + tags.get("building:colour", "")).strip().lower(),
            has_shop=has_shop, place_key=PLACE_BUILDING_NAMES.get(name, ""))

    n_bw = n_br = n_pw = n_pr = n_named_b = n_named_poi_w = 0
    for w in d.ways.values():
        t = w.tags
        if "highway" in t:
            d.highways.append(w)
        closed = len(w.refs) >= 4 and w.refs[0] == w.refs[-1]
        if "name" in t and any(k in t for k in POI_KEYS + ("office",)):
            n_named_poi_w += 1
        if t.get("railway") in RAILWAYS:
            pts = [d.nodes[r] for r in w.refs if r in d.nodes]
            if len(pts) >= 2:
                under = t.get("tunnel", "no") != "no" or t.get("covered", "no") != "no" \
                    or (_num(t.get("layer")) or 0.0) < 0
                over = t.get("bridge", "no") != "no"
                d.rails.append((LineString(pts), "tunnel" if under else ("bridge" if over else "")))
        if not closed:
            continue
        is_b = "building" in t and t["building"] != "no"
        is_p = "building:part" in t and t["building:part"] != "no"
        if is_b or is_p:
            poly = _ring_poly([d.nodes[r] for r in w.refs if r in d.nodes])
            if is_b:
                n_bw += 1
                if "name" in t:
                    n_named_b += 1
            else:
                n_pw += 1
            if poly is not None:
                d.buildings.append(make_building("w%d" % w.id, poly, t, is_part=not is_b))
            continue
        kind = _area_kind(t)
        if not kind:
            continue
        poly = _ring_poly([d.nodes[r] for r in w.refs if r in d.nodes])
        if poly is not None:
            _add_area(d, kind, poly, t)

    for rid, members, t in d.relations:
        if t.get("type") != "multipolygon":
            continue
        is_b = "building" in t and t["building"] != "no"
        is_p = "building:part" in t and t["building:part"] != "no"
        if is_b or is_p:
            if is_b:
                n_br += 1
                if "name" in t:
                    n_named_b += 1
            else:
                n_pr += 1
            for i, poly in enumerate(_relation_polys(members, d.ways, d.nodes)):
                d.buildings.append(make_building("r%d_%d" % (rid, i), poly, t, is_part=not is_b))
            continue
        kind = _area_kind(t)
        if kind:
            for poly in _relation_polys(members, d.ways, d.nodes):
                _add_area(d, kind, poly, t)

    drv = [w for w in d.highways if w.tags.get("highway") in DRIVABLE]
    d.counts = {
        "nodes": len(d.nodes),
        "ways": len(d.ways),
        "relations": len(d.relations),
        "buildings": n_bw + n_br,
        "building_ways": n_bw,
        "building_relations": n_br,
        "building_parts": n_pw + n_pr,
        "buildings_with_levels": sum(1 for w in d.ways.values() if "building" in w.tags and "building:levels" in w.tags)
        + sum(1 for _r, _m, t in d.relations if "building" in t and "building:levels" in t),
        "buildings_with_height": sum(1 for w in d.ways.values() if "building" in w.tags and "height" in w.tags)
        + sum(1 for _r, _m, t in d.relations if "building" in t and "height" in t),
        "drivable_ways": len(drv),
        "drivable_oneway": sum(1 for w in drv if w.tags.get("oneway") in ("yes", "1", "true", "-1")),
        "turn_restrictions": sum(1 for _r, _m, t in d.relations if t.get("type", "").startswith("restriction")),
        "traffic_signal_nodes": sum(1 for t in d.node_tags.values() if t.get("highway") == "traffic_signals"),
        "crossing_nodes": sum(1 for t in d.node_tags.values() if t.get("highway") == "crossing"),
        "names_stripped": {
            "poi_nodes": n_named_poi,
            "poi_ways": n_named_poi_w,
            "buildings": n_named_b,
        },
    }
    return d


def warp(d: OsmData, move) -> None:
    """Move every coordinate of the map. move: a function from arrays (x, n) to arrays (dx, dn),
    which is how far the street data has to go to lie on the survey at each place."""
    import numpy as np
    import shapely

    def go(coords):
        c = np.asarray(coords, dtype=np.float64)
        if not len(c):
            return c
        dx, dn = move(c[:, 0], c[:, 1])
        return np.stack([c[:, 0] + dx, c[:, 1] + dn], axis=1)

    if d.nodes:
        ids = list(d.nodes.keys())
        moved = go(np.array([d.nodes[i] for i in ids]))
        d.nodes = {i: (float(x), float(n)) for i, (x, n) in zip(ids, moved)}
    if d.buildings:
        polys = shapely.transform(np.array([b.poly for b in d.buildings], dtype=object), go)
        for b, poly in zip(d.buildings, polys):
            b.poly = poly
    for name in ("greens", "waters", "bridges", "rail_land", "ped_areas"):
        shapes = getattr(d, name)
        if shapes:
            setattr(d, name, list(shapely.transform(np.array(shapes, dtype=object), go)))
    if d.rails:
        lines = shapely.transform(np.array([r[0] for r in d.rails], dtype=object), go)
        d.rails = [(line, r[1]) for line, r in zip(lines, d.rails)]
    if d.poi_points:
        d.poi_points = [(float(x), float(n)) for x, n in go(np.array(d.poi_points))]


def shift(d: OsmData, dx: float, dn: float) -> None:
    """Move every coordinate by the same amount."""
    import numpy as np

    warp(d, lambda x, n: (np.full(len(x), dx), np.full(len(x), dn)))
