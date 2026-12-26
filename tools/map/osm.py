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
    ped_areas: list = field(default_factory=list)    # Polygon (highway=pedestrian area=yes)
    poi_points: list = field(default_factory=list)   # (x, n) of shops/food/venues, no names
    counts: dict = field(default_factory=dict)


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


def load(path: Path) -> OsmData:
    d = OsmData()
    root = ET.parse(path).getroot()
    raw_nodes = {}
    n_named_poi = 0
    for el in root:
        if el.tag == "node":
            nid = int(el.get("id"))
            raw_nodes[nid] = (float(el.get("lat")), float(el.get("lon")))
            tags = {t.get("k"): t.get("v") for t in el.findall("tag")}
            if tags:
                is_poi = ("shop" in tags) or tags.get("amenity") in SHOP_AMENITIES
                if "name" in tags and any(k in tags for k in POI_KEYS + ("office",)):
                    n_named_poi += 1
                # keep only the tags the map needs; names of shops and venues stop here
                keep = {k: v for k, v in tags.items()
                        if k in ("highway", "crossing", "crossing:markings", "traffic_signals:direction",
                                 "direction", "barrier", "entrance")}
                if keep:
                    d.node_tags[nid] = keep
                if is_poi:
                    d.poi_points.append(nid)
        elif el.tag == "way":
            wid = int(el.get("id"))
            d.ways[wid] = Way(wid, [int(nd.get("ref")) for nd in el.findall("nd")],
                              {t.get("k"): t.get("v") for t in el.findall("tag")})
        elif el.tag == "relation":
            d.relations.append((int(el.get("id")),
                                [(m.get("type"), int(m.get("ref")), m.get("role")) for m in el.findall("member")],
                                {t.get("k"): t.get("v") for t in el.findall("tag")}))

    for nid, (lat, lon) in raw_nodes.items():
        d.nodes[nid] = ll_to_plan(lat, lon)
    d.poi_points = [d.nodes[n] for n in d.poi_points]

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
        poly = None
        if t.get("leisure") in ("park", "garden") or t.get("landuse") in ("grass", "village_green", "flowerbed") \
                or t.get("natural") in ("shrubbery", "scrub", "wood"):
            poly = _ring_poly([d.nodes[r] for r in w.refs if r in d.nodes])
            if poly is not None:
                d.greens.append(poly)
        elif t.get("natural") == "water" or t.get("amenity") == "fountain":
            poly = _ring_poly([d.nodes[r] for r in w.refs if r in d.nodes])
            if poly is not None:
                d.waters.append(poly)
        elif t.get("highway") == "pedestrian" and t.get("area") == "yes":
            poly = _ring_poly([d.nodes[r] for r in w.refs if r in d.nodes])
            if poly is not None:
                d.ped_areas.append(poly)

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
        elif t.get("leisure") in ("park", "garden") or t.get("landuse") == "grass":
            d.greens.extend(_relation_polys(members, d.ways, d.nodes))
        elif t.get("natural") == "water":
            d.waters.extend(_relation_polys(members, d.ways, d.nodes))
        elif t.get("highway") == "pedestrian":
            d.ped_areas.extend(_relation_polys(members, d.ways, d.nodes))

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


def shift(d: OsmData, dx: float, dn: float) -> None:
    """Move every OSM coordinate (used when the LiDAR alignment check finds an offset)."""
    from shapely.affinity import translate

    d.nodes = {k: (x + dx, n + dn) for k, (x, n) in d.nodes.items()}
    for b in d.buildings:
        b.poly = translate(b.poly, dx, dn)
    d.greens = [translate(g, dx, dn) for g in d.greens]
    d.waters = [translate(g, dx, dn) for g in d.waters]
    d.ped_areas = [translate(g, dx, dn) for g in d.ped_areas]
    d.poi_points = [(x + dx, n + dn) for x, n in d.poi_points]
