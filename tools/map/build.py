#!/usr/bin/env python3
"""Build the Soho map from the raw data.

    python3 tools/map/build.py            # raw data -> map_data/built/*.json + arrays for the bake
    tools/map/build_map.sh                # fetch if missing, build, bake soho.scn, run the checks

Reads   map_data/raw/soho_osm.xml (+ LiDAR rasters if present)
Writes  map_data/built/roads.json, places.json, atlas.json, report.json
        map_data/cache/bake/    arrays for tools/godot/bake_map.gd
        map_data/cache/probe/   sample points and routes for tools/godot/map_probe.gd
"""
from __future__ import annotations

import argparse
import math
import sys
import time
from pathlib import Path

import numpy as np
import shapely
from shapely.geometry import Point
from shapely.ops import unary_union
from shapely.strtree import STRtree

import atlas as atlas_mod
import buildings as buildings_mod
import common
import ground as ground_mod
import lidar as lidar_mod
import markings as markings_mod
import meshio
import osm as osm_mod
import places as places_mod
import roads as roads_mod
from common import BUILT, CACHE, RAW, ORIGIN_E, ORIGIN_N, r2, write_json

EXPECTED = {"buildings": 1833, "drivable_ways": 563, "drivable_oneway": 338, "turn_restrictions": 46,
            "traffic_signal_nodes": 105, "buildings_with_levels": 997, "buildings_with_height": 4}


def log(msg: str) -> None:
    print("[build] " + msg, flush=True)


class Timer:
    def __init__(self):
        self.t = time.time()

    def lap(self) -> float:
        now = time.time()
        d = now - self.t
        self.t = now
        return d


def fill_lanes(edges) -> None:
    """Lane counts for edges OSM does not tag."""
    for e in edges:
        if e.kind == "foot":
            e.lanes = 0
        elif not e.lanes:
            if e.oneway != 0:
                e.lanes = 2 if e.width >= 6.4 else 1
            else:
                e.lanes = 2 if e.width >= 5.4 else 1


def corridors(net, units) -> None:
    """Narrowest clear width between buildings along each carriageway, centred on its centreline.
    The closed end of a cul-de-sac is left out: a wall across the end is not a narrowing."""
    solid = [u.poly for u in units if u.min_height < buildings_mod.PASSAGE_CLEARANCE]
    tree = STRtree(solid)
    degree = {nd.id: len(nd.edges) for nd in net.nodes}
    for e in net.edges:
        if e.kind == "foot":
            continue
        length = e.line.length
        skip = e.width / 2.0 + 0.5
        s0 = skip if (degree[e.a] == 1 and net.nodes[e.a].osm_id != 0) else 0.0
        s1 = length - skip if (degree[e.b] == 1 and net.nodes[e.b].osm_id != 0) else length
        if s1 <= s0:
            s0, s1 = length / 2.0, length / 2.0
        n = max(2, int(math.ceil((s1 - s0) / 2.0)) + 1)
        pts = shapely.line_interpolate_point(e.line, np.linspace(s0, s1, n))
        _i, dist = tree.query_nearest(pts, return_distance=True, all_matches=False)
        e.corridor = round(2.0 * float(np.min(dist)), 2)


def passages(net, footprints_union) -> list:
    """Where a way runs through a mapped building outline: the building is cut open there."""
    out = []
    shapely.prepare(footprints_union)
    for e in net.edges:
        if e.kind == "foot" and not (e.name or e.bpass):
            continue
        if e.kind == "foot" and e.cls == "steps":
            continue
        if not footprints_union.intersects(e.line):
            continue
        inside = e.line.intersection(footprints_union)
        if inside.length < 1.5:
            continue
        c = inside.centroid
        out.append({"edge": e.id, "name": e.name, "kind": {"drive": "road", "ped": "pedestrian", "foot": "footway"}[e.kind],
                    "x": r2(c.x), "z": r2(-c.y), "length_m": round(inside.length, 1),
                    "opening_m": r2(e.width + 2 * roads_mod.BUILDING_GAP) if e.kind != "foot" else 2.2,
                    "mapped_as_passage": bool(e.passage or e.bpass)})
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--lidar-dir", type=str, default="", help="look for DSM/DTM rasters here instead of map_data/raw")
    ap.add_argument("--no-lidar", action="store_true", help="ignore LiDAR even if present (floor counts, flat ground)")
    ap.add_argument("--out", type=str, default="", help="write everything under this folder instead (testing)")
    args = ap.parse_args()
    built = Path(args.out) / "built" if args.out else BUILT
    cache = Path(args.out) / "cache" if args.out else CACHE
    tm = Timer()
    t_start = time.time()

    osm_path = RAW / "soho_osm.xml"
    if not osm_path.exists():
        log("missing %s: run tools/map/fetch.py first" % osm_path)
        return 2
    data = osm_mod.load(osm_path)
    log("OSM read in %.1f s via %s: %d buildings, %d drivable ways (%d one-way), %d restrictions, %d signals"
        % (tm.lap(), common.CONVERTER_NAME, data.counts["buildings"], data.counts["drivable_ways"],
           data.counts["drivable_oneway"], data.counts["turn_restrictions"], data.counts["traffic_signal_nodes"]))

    # ---- LiDAR (optional) ------------------------------------------------------------------
    lidar = None
    if not args.no_lidar:
        if args.lidar_dir:
            lidar_mod.read_from(args.lidar_dir)
        lidar = lidar_mod.load()
    shift = {"applied": False, "dx_east_m": 0.0, "dn_north_m": 0.0,
             "note": "no LiDAR: nothing to align against"}
    if lidar is not None:
        log("LiDAR: %s, covers %.0f%% of the map" % (", ".join(lidar.files), lidar.coverage * 100))
        dx, dn, best, zero = lidar_mod.alignment_shift(lidar, [b.poly for b in data.buildings if not b.is_part])
        shift = {"applied": False, "dx_east_m": round(dx, 2), "dn_north_m": round(dn, 2),
                 "match_at_best": round(best, 4), "match_unshifted": round(zero, 4),
                 "note": "shift that moves the OSM footprints onto the LiDAR building mask (DSM - DTM > 3 m)"}
        log("alignment: OSM footprints sit best on the LiDAR when moved %.2f m east, %.2f m north "
            "(match %.3f, unshifted %.3f)" % (dx, dn, best, zero))
        if math.hypot(dx, dn) > 0.5:
            osm_mod.shift(data, dx, dn)
            shift["applied"] = True
            log("alignment: shift applied to all OSM geometry")
    else:
        log("LiDAR: not available -> flat ground, heights from tags and floor counts x %.1f m" % buildings_mod.LEVEL_HEIGHT)
    applied = (shift["dx_east_m"], shift["dn_north_m"]) if shift["applied"] else (0.0, 0.0)

    # ---- roads -------------------------------------------------------------------------------
    footprints = [b.poly for b in data.buildings if not b.is_part]
    net = roads_mod.build(data, footprints)
    fill_lanes(net.edges)
    log("roads in %.1f s: %d nodes, %d edges, carriageway %.0f m2, pedestrianised %.0f m2"
        % (tm.lap(), len(net.nodes), len(net.edges), net.carriageway.area, net.ped_level.area))

    # ---- terrain -----------------------------------------------------------------------------
    street_stats = {}
    if lidar is not None:
        street, street_stats = lidar_mod.street_ground(lidar, [net.low], footprints)
        terrain = ground_mod.Terrain(lidar, ground=street)
        log("terrain in %.1f s: %s" % (tm.lap(), street_stats))
    else:
        terrain = ground_mod.Terrain(None)

    # ---- buildings ---------------------------------------------------------------------------
    units = buildings_mod.make_units(data.buildings)
    height_counts = buildings_mod.assign_heights(units, lidar, terrain)
    built_since = height_counts.pop("built_since_the_survey")
    foot_cut = roads_mod.foot_passage_cut(net, footprints)
    units, trimmed = buildings_mod.cut_units(units, net.low, foot_cut)
    stone = [e.line for e in net.edges if e.name == "Regent Street" and e.kind == "drive"]
    b_render, b_coll, b_stats = buildings_mod.build_mesh(units, terrain, stone)
    corridors(net, units)
    log("buildings in %.1f s: %d units, %d triangles, heights %s"
        % (tm.lap(), len(units), b_stats["triangles"], height_counts))

    # ---- ground ------------------------------------------------------------------------------
    layers = ground_mod.make_layers(net.low, net.carriageway, data.greens, data.ped_areas)
    g_chunks, g_stats = ground_mod.build_mesh(layers, terrain, net.low)
    log("ground in %.1f s: %d triangles in %d chunks %s"
        % (tm.lap(), g_stats["triangles"], g_stats["chunks"], g_stats["by_kind"]))

    # ---- places, exits, parking, helipads ----------------------------------------------------
    boundary = places_mod.playable_boundary(applied)
    place_list, place_notes = places_mod.make_places(net, terrain, units)
    exits = places_mod.make_exits(net, terrain, boundary)
    parking, parking_rects = places_mod.make_parking(net, terrain, boundary)
    # keep the named places clear: a vehicle is put there
    clear = [i for i, sl in enumerate(parking)
             if all(math.hypot(sl["x"] - pl["x"], sl["z"] - pl["z"]) > 12.0 for pl in place_list.values())]
    parking_removed = len(parking) - len(clear)
    parking = [parking[i] for i in clear]
    parking_rects = [parking_rects[i] for i in clear]
    helipads = places_mod.make_helipads(units, terrain, boundary, lidar)
    routes = places_mod.make_routes(net, terrain, place_list)
    log("places in %.1f s: %d places, %d exits, %d parking slots, %d helipads, routes %s"
        % (tm.lap(), len(place_list), len(exits), len(parking), len(helipads),
           {k: v["length_m"] for k, v in routes.items()}))

    # ---- markings ----------------------------------------------------------------------------
    m_chunks, m_stats = markings_mod.build(net, terrain, parking_rects, data.node_tags)
    log("markings in %.1f s: %s" % (tm.lap(), m_stats))

    # ---- arrays for the bake -----------------------------------------------------------------
    bw = meshio.BakeWriter(cache / "bake")
    for (cx, cz), ch in sorted(g_chunks.items()):
        bw.add_mesh("ground_%02d_%02d" % (cx, cz), "Ground", "ground", ch["render"])
        for surface, tris in ch["collision"].items():
            bw.add_collider("ground_%02d_%02d_%s" % (cx, cz, surface), "Ground", surface, tris)
    for (cx, cz), arr in sorted(b_render.items()):
        bw.add_mesh("buildings_%02d_%02d" % (cx, cz), "Buildings", "building", arr)
        bw.add_collider("buildings_%02d_%02d_col" % (cx, cz), "Buildings", "building", b_coll[(cx, cz)])
    for (cx, cz), arr in sorted(m_chunks.items()):
        bw.add_mesh("markings_%02d_%02d" % (cx, cz), "Markings", "marking", arr, cast_shadow=False)
    bw.close()

    # ---- roads.json --------------------------------------------------------------------------
    low = net.low
    shapely.prepare(low)

    def lift(x, n, kind):
        if kind != "foot":
            return 0.0
        return 0.0 if low.contains(Point(x, n)) else ground_mod.KERB_H

    node_kind = {}
    for e in net.edges:
        for nid in (e.a, e.b):
            if e.kind != "foot" or nid not in node_kind:
                node_kind[nid] = e.kind if e.kind != "foot" else node_kind.get(nid, "foot")
    nodes_out = []
    for nd in net.nodes:
        nodes_out.append({"id": nd.id, "x": r2(nd.x), "y": r2(terrain.y1(nd.x, nd.n) + lift(nd.x, nd.n, node_kind.get(nd.id, "foot"))),
                          "z": r2(-nd.n), "signal": bool(nd.signal)})
    edges_out = []
    probe_samples = []
    for e in net.edges:
        line = shapely.segmentize(e.line, 8.0) if terrain.has_lidar else e.line
        c = np.asarray(line.coords)[:, :2]
        ys = terrain.y(c[:, 0], c[:, 1])
        if e.kind == "foot":
            ys = ys + np.array([lift(x, n, "foot") for x, n in c])
        edges_out.append({
            "id": e.id, "a": e.a, "b": e.b, "name": e.name, "class": e.cls, "oneway": int(e.oneway),
            "width": r2(e.width if e.kind != "foot" else (2.2 if (e.name or e.bpass) else 2.0)),
            "lanes": int(e.lanes), "maxspeed_mph": int(e.maxspeed_mph) if e.kind != "foot" else 0,
            "bus_only": bool(e.bus_only), "drivable": bool(e.drivable),
            "kind": {"drive": "road", "ped": "pedestrian", "foot": "footway"}[e.kind],
            "corridor": r2(e.corridor),
            "pts": [[r2(x), r2(y), r2(-n)] for (x, n), y in zip(c, ys)],
        })
        if e.kind == "drive":
            k = max(2, int(math.ceil(e.line.length / 2.0)) + 1)
            for d in np.linspace(0.0, e.line.length, k):
                p = e.line.interpolate(float(d))
                if min(p.x - common.RECT_X[0], common.RECT_X[1] - p.x,
                       p.y - common.RECT_NN[0], common.RECT_NN[1] - p.y) < 0.3:
                    continue                      # on the very edge of the ground mesh
                probe_samples.append([r2(p.x), round(terrain.y1(p.x, p.y), 3), r2(-p.y), e.id])
    crossings_out = [{"x": r2(c["x"]), "y": r2(terrain.y1(c["x"], c["n"])), "z": r2(-c["n"]), "kind": c["kind"],
                      "edge": c["edge"]} for c in net.crossings]
    write_json(built / "roads.json", {"nodes": nodes_out, "edges": edges_out,
                                      "restrictions": net.restrictions, "crossings": crossings_out})

    # ---- places.json -------------------------------------------------------------------------
    bx0, bn0, bx1, bn1 = boundary.bounds
    write_json(built / "places.json", {
        "origin_bng": [ORIGIN_E, ORIGIN_N],
        "base_elevation": terrain.base_elevation,
        "frame": "x east, y up, z south (north is -z), metres; heading_deg clockwise from north, 0 faces -z",
        "bounds": {"xmin": r2(bx0), "xmax": r2(bx1), "zmin": r2(-bn1), "zmax": r2(-bn0)},
        "boundary": [[r2(x), r2(-n)] for x, n in list(boundary.exterior.coords)[:-1]],
        "map_rect": {"xmin": common.RECT_X[0], "xmax": common.RECT_X[1],
                     "zmin": -common.RECT_NN[1], "zmax": -common.RECT_NN[0]},
        "places": place_list, "exits": exits, "parking": parking, "helipads": helipads,
    }, indent=1)

    # ---- atlas.json --------------------------------------------------------------------------
    atlas = atlas_mod.build(net, units, data.greens, data.waters, data.ped_areas)
    write_json(built / "atlas.json", atlas)

    # ---- probe input -------------------------------------------------------------------------
    write_json(cache / "probe" / "probe_input.json", {
        "samples": probe_samples,
        "routes": {k: {"pts": v["pts"], "length_m": v["length_m"]} for k, v in routes.items()},
    })

    # ---- report.json -------------------------------------------------------------------------
    drive = [e for e in net.edges if e.kind == "drive"]
    cp = [u for u in units if u.place_key == "centre_point"]
    counts = dict(data.counts)
    diffs = {k: {"expected": v, "found": counts.get(k)} for k, v in EXPECTED.items() if counts.get(k) != v}
    by_kind = {}
    for e in net.edges:
        by_kind[e.kind] = by_kind.get(e.kind, 0) + 1
    cross_kind = {}
    for c in net.crossings:
        cross_kind[c["kind"]] = cross_kind.get(c["kind"], 0) + 1
    park_kind = {}
    for s in parking:
        park_kind[s["kind"]] = park_kind.get(s["kind"], 0) + 1
    narrow = sorted(drive, key=lambda e: e.corridor)[:12]
    margin = min((e.corridor - e.width) for e in drive)
    report = {
        "generated_by": "tools/map/build.py",
        "projection": common.CONVERTER_NAME,
        "osm_counts": counts,
        "osm_counts_expected": EXPECTED,
        "osm_counts_differences": diffs,
        "osm_counts_note": "buildings = closed ways (%d) + multipolygon relations (%d) tagged building. Relations "
                           "tagged building but not type=multipolygon are not outlines and are not built."
                           % (counts["building_ways"], counts["building_relations"]),
        "graph": {"nodes": len(net.nodes), "edges": len(net.edges), "edges_by_kind": by_kind,
                  "signal_nodes_in_graph": sum(1 for nd in net.nodes if nd.signal),
                  "signal_nodes_note": "signal nodes in the OSM file that are missing here lie outside the map "
                                       "rectangle, or on a cycle track or pedestrianised street",
                  "restrictions_tied_to_edges": len(net.restrictions),
                  "crossings_on_roads": cross_kind,
                  "dual_carriageway_halves": sum(1 for e in net.edges if e.pair >= 0)},
        "heights": {
            "path": "lidar" if lidar is not None else "fallback",
            "by_source": height_counts,
            "fallback_count": height_counts["tag_height"] + height_counts["levels"] + height_counts["neighbourhood"],
            "built_since_the_survey": built_since,
            "roof_percentile": buildings_mod.ROOF_PERCENTILE,
            "level_height_m": buildings_mod.LEVEL_HEIGHT,
            "centre_point_height_m": round(max(u.height for u in cp), 1) if cp else None,
            "centre_point_source": max(cp, key=lambda u: u.height).source if cp else None,
            "lidar_files": lidar.files if lidar is not None else [],
            "lidar_coverage": round(lidar.coverage, 4) if lidar is not None else 0.0,
        },
        "alignment": shift,
        "terrain": {"base_elevation": terrain.base_elevation, "min_y": round(float(terrain.grid.min()), 2),
                    "max_y": round(float(terrain.grid.max()), 2), "flat": not terrain.has_lidar,
                    "street_ground": street_stats},
        "ground": g_stats,
        "buildings": dict(b_stats, footprints_trimmed=len(trimmed),
                          area_trimmed_m2=round(sum(t["area_removed_m2"] for t in trimmed), 1)),
        "markings": m_stats,
        "triangles_total": g_stats["triangles"] + b_stats["triangles"] + m_stats["triangles"],
        "chunks": {"ground": g_stats["chunks"], "buildings": b_stats["chunks"], "markings": len(m_chunks)},
        "corridors": {
            "note": "corridor = narrowest building-to-building width centred on the centreline, after the "
                    "buildings were cut back; width = carriageway as built",
            "minimum_corridor_m": min(e.corridor for e in drive),
            "minimum_carriageway_m": min(e.width for e in drive),
            "smallest_margin_corridor_minus_carriageway_m": round(margin, 2),
            "narrowest": [{"edge": e.id, "name": e.name, "class": e.cls, "width": e.width, "corridor": e.corridor}
                          for e in narrow],
            "per_drivable_edge": [[e.id, e.width, e.corridor] for e in drive],
        },
        "passages": passages(net, unary_union([p for p in footprints if p.area >= 12.0])),
        "clamped": net.clamps,
        "trimmed_buildings": trimmed,
        "places": {"count": len(place_list), "notes": place_notes,
                   "oxford_circus_surface": "pedestrianised road-level paving" if place_list.get("oxford_circus") and
                   net.edges[place_list["oxford_circus"]["edge"]].kind == "ped" else "carriageway"},
        "exits": len(exits),
        "parking": dict(park_kind, total=len(parking), removed_within_12m_of_a_place=parking_removed),
        "helipads": {"count": len(helipads), "flatness_checked_against_lidar": lidar is not None},
        "routes": {k: {"length_m": v["length_m"], "streets": v["streets"], "note": v["note"]} for k, v in routes.items()},
        "names": {"note": "only street names (highway ways) reach map_data/built/",
                  "stripped": counts["names_stripped"]},
    }
    write_json(built / "report.json", report, indent=1)
    log("data files written in %.1f s; total %.1f s" % (tm.lap(), time.time() - t_start))
    return 0


if __name__ == "__main__":
    sys.exit(main())
