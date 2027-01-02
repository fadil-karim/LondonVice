#!/usr/bin/env python3
"""Build the map from the raw data, a stage at a time.

    python3 tools/map/build.py                       # whatever is not built yet
    python3 tools/map/build.py --from roads          # again from that stage on
    python3 tools/map/build.py --tiles 1034_353      # those tiles again, then the files about the whole map
    python3 tools/map/build.py --area 1033:1035,352:354,1 --out out/try     # a few tiles, somewhere else

Stages, each kept in map_data/cache/build/ so that the next run starts where this one stopped:

    osm      the street data, read from the extract
    shift    moved, place by place, to sit on the height survey
    roads    the road network and its widths
    ground0  the height of the ground, a first time, with nothing known about the bridges
    bridges  how high every bridge is, which of them stand clear of that ground, and where
             each meets the street
    blocks   the blocks between the roads, and the water, for the whole map
    terrain  the height of the ground, with the street held up to each bridge's end, and
             given back to the streets and the water that only pass a bridge by
    units    the buildings and how tall each is
    decks    the bridges' heights on the grid, and their shapes
    places   named places, the cordon's exits, helipads, street names for the corner map
    tiles    one file for each tile: ground, water, paint, buildings, bridges, parking
    finish   the files about the whole map: map.json, roads.bin, report.json

Reads   map_data/cache/osm/greater_london.osm.pbf and the survey in map_data/cache/lidar_tiles/
Writes  map_data/built/map.json, roads.bin, report.json and tiles/<i>_<j>.tile
"""
from __future__ import annotations

import argparse
import json
import multiprocessing
import os
import pickle
import sys
import time
from pathlib import Path

import numpy as np
from shapely.strtree import STRtree

import align
import atlas as atlas_mod
import buildings as buildings_mod
import common
import decks as decks_mod
import ground as ground_mod
import lidar as lidar_mod
import markings as markings_mod
import netfile
import osm as osm_mod
import places as places_mod
import roads as roads_mod
import terrain as terrain_mod
import tile as tile_mod
from common import BUILT, CACHE, MARGIN, ORIGIN_E, ORIGIN_N, OSM_EXTRACT, r2, tile_name, tile_of, write_json

STAGES = ["osm", "shift", "roads", "ground0", "bridges", "blocks", "terrain", "units", "decks", "places", "tiles", "finish"]
STONE_STREETS = ("Regent Street", "Whitehall", "Kingsway", "Aldwych", "Piccadilly", "Pall Mall")


def log(msg: str) -> None:
    print("[build] " + msg, flush=True)


def dump(path: Path, value) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".part")
    with open(tmp, "wb") as f:
        pickle.dump(value, f, protocol=pickle.HIGHEST_PROTOCOL)
    tmp.replace(path)


def load(path: Path):
    with open(path, "rb") as f:
        return pickle.load(f)


def _one_tile(tile):
    try:
        return tile, tile_mod.build_tile(tile), None
    except Exception:                                    # one bad tile must not lose the others
        import traceback

        return tile, None, traceback.format_exc()


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--area", default="", help="i0:i1,j0:j1[,ring]: build these tiles and not the whole map")
    ap.add_argument("--out", default="", help="write the built files here and not in map_data/built")
    ap.add_argument("--from", dest="start", default="", choices=[""] + STAGES, help="do this stage and the ones after it again")
    ap.add_argument("--until", default="", choices=[""] + STAGES, help="stop once this stage is done")
    ap.add_argument("--tiles", default="", help="only these tiles of the tiles stage, as i_j,i_j")
    ap.add_argument("--workers", type=int, default=max(1, min(4, os.cpu_count() or 1)))
    args = ap.parse_args()

    area = common.parse_area(args.area) if args.area else common.LONDON
    tag = ("area_" + args.area.replace(":", "-").replace(",", "_")) if args.area else "london"
    work = CACHE / "build" / tag
    out = Path(args.out) if args.out else BUILT
    work.mkdir(parents=True, exist_ok=True)
    (out / "tiles").mkdir(parents=True, exist_ok=True)
    start = STAGES.index(args.start) if args.start else len(STAGES)
    state = {"again": False}
    t_begin = time.time()

    def kept(stage: str, *files: str) -> bool:
        """True when a stage's own work from an earlier run is still good to use."""
        if state["again"] or STAGES.index(stage) >= start or not all((work / f).exists() for f in files):
            state["again"] = True
            return False
        return True

    fx0, fn0, fx1, fn1 = area.full_rect()
    rect = (fx0 - MARGIN, fn0 - MARGIN, fx1 + MARGIN, fn1 + MARGIN)
    store = lidar_mod.Store()

    # ---- the street data, and where it sits ---------------------------------------------------
    t = time.time()
    if kept("osm", "osm.pkl") and kept("shift", "moved.pkl", "shift.json"):
        data = load(work / "moved.pkl")
        shift_doc = json.loads((work / "shift.json").read_text())
        log("street data from the last run (%.0f s)" % (time.time() - t))
    else:
        if (work / "osm.pkl").exists() and STAGES.index("osm") < start:
            data = load(work / "osm.pkl")
        else:
            if not OSM_EXTRACT.exists():
                log("missing %s: run tools/map/fetch.py first" % OSM_EXTRACT)
                return 2
            data = osm_mod.load(OSM_EXTRACT, rect)
            dump(work / "osm.pkl", data)
        log("street data read in %.0f s via %s: %d buildings, %d drivable ways" % (
            time.time() - t, common.CONVERTER_NAME, data.counts["buildings"], data.counts["drivable_ways"]))
        t = time.time()
        field, found = align.measure(store, [b.poly for b in data.buildings if not b.is_part],
                                     (fx0, fn0, fx1, fn1), workers=args.workers, log=log)
        osm_mod.warp(data, field)
        shift_doc = {"field": field.to_dict(), "report": found}
        dump(work / "moved.pkl", data)
        (work / "shift.json").write_text(json.dumps(shift_doc))
        state["again"] = True
        log("moved onto the survey in %.0f s" % (time.time() - t))
    footprints = [b.poly for b in data.buildings if not b.is_part]

    # ---- roads --------------------------------------------------------------------------------
    t = time.time()
    if kept("roads", "net.pkl"):
        net = load(work / "net.pkl")
    else:
        net = roads_mod.build(data, footprints, rect, log=log)
        dump(work / "net.pkl", net)
    log("roads (%.0f s): %d junctions, %d edges" % (time.time() - t, len(net.nodes), len(net.edges)))

    # ---- the ground, a first time ----------------------------------------------------------------
    t = time.time()
    ground_rect = (fx0 - 16.0, fn0 - 16.0, fx1 + 16.0, fn1 + 16.0)
    carried = None
    if kept("ground0", "terrain0.npz", "terrain0.json"):
        terrain0 = terrain_mod.Terrain.load(work / "terrain0.npz")
        terrain_stats = json.loads((work / "terrain0.json").read_text())
    else:
        carried = terrain_mod.carried_shapes(data.waters, data.bridges, data.rails, net.edges, roads_mod.cuttings(data))
        src = terrain_mod.Sources(store, net.surfaces.rough, footprints, carried)
        terrain0, terrain_stats = terrain_mod.build(src, ground_rect, workers=args.workers, log=log)
        terrain0.save(work / "terrain0.npz")
        (work / "terrain0.json").write_text(json.dumps(terrain_stats))
        terrain0 = terrain_mod.Terrain.load(work / "terrain0.npz")      # as every later run will read it
    log("ground, first time (%.0f s): %d x %d points" % (time.time() - t, terrain0.na, terrain0.nb))

    # ---- bridges ------------------------------------------------------------------------------
    t = time.time()
    if kept("bridges", "bridges.pkl"):
        decks = load(work / "bridges.pkl")
    else:
        decks = decks_mod.decide(net, decks_mod.read_profiles(net, store, log), terrain0, data.waters, store, log)
        dump(work / "bridges.pkl", decks)
    decks.mark(net)
    log("bridges (%.0f s): %d decks, the ground held up in %d places" % (time.time() - t, len(decks.decks), len(decks.supports)))
    if args.until == "bridges":
        return 0

    # ---- the blocks between the roads, and the water ------------------------------------------
    t = time.time()
    ground_sources = ground_mod.Sources(data.greens, data.ped_areas, data.waters, data.water_kinds, data.rail_land)
    if kept("blocks", "blocks.pkl"):
        saved = load(work / "blocks.pkl")
        net.surfaces.set_blocks(saved["blocks"])
        ground_sources.set_wet(saved["wet"])
    else:
        net.surfaces.make_blocks(rect, decked=decks.edge_numbers(), stubs=decks.stubs, say=log)
        ground_sources.make_wet(net.surfaces, say=log)
        dump(work / "blocks.pkl", {"blocks": net.surfaces.blocks_state(), "wet": ground_sources.wet})
    log("blocks and water (%.0f s): %d blocks" % (time.time() - t, len(net.surfaces.low_blocks)))

    # ---- the ground as it is built ------------------------------------------------------------
    t = time.time()
    if kept("terrain", "terrain.npz", "terrain.json", "seat.pkl"):
        terrain = terrain_mod.Terrain.load(work / "terrain.npz")
        terrain_stats = json.loads((work / "terrain.json").read_text())
    else:
        if carried is None:
            carried = terrain_mod.carried_shapes(data.waters, data.bridges, data.rails, net.edges, roads_mod.cuttings(data))
        src = terrain_mod.Sources(store, net.surfaces.rough, footprints, carried, supports=decks.supports)
        terrain, again = terrain_mod.build(src, ground_rect, workers=args.workers, log=log, first=terrain0)
        seated = decks_mod.seat(decks, net, terrain, terrain0, log, ground_sources)
        terrain_stats = dict(terrain_stats, blocks_done_again_for_the_bridges=again["blocks"],
                             cells_held_up_to_a_bridge=again.get("cells_held_up_to_a_bridge", 0), **seated)
        terrain.save(work / "terrain.npz")
        (work / "terrain.json").write_text(json.dumps(terrain_stats))
        dump(work / "seat.pkl", decks.seat_state())
        terrain = terrain_mod.Terrain.load(work / "terrain.npz")
    # Near a bridge's end there are two grounds: terrain is the lower, the decks keep the upper,
    # and `ground` is the two together, which is what everything but a deck stands on. Both
    # are read back from their files, so that this run and every later one use the same numbers.
    decks.set_seat(load(work / "seat.pkl"))
    ground = decks.ground(terrain)
    log("terrain (%.0f s): %d x %d points, %.1f to %.1f m above the sea" % (
        time.time() - t, terrain.na, terrain.nb, terrain.grid.min(), terrain.grid.max()))
    if args.until == "terrain":
        (work / "bridge_notes.json").write_text(json.dumps(decks.notes, indent=1))
        return 0

    # ---- buildings ----------------------------------------------------------------------------
    t = time.time()
    if kept("units", "units.pkl"):
        units, height_counts = load(work / "units.pkl")
    else:
        units = buildings_mod.make_units(data.buildings)
        buildings_mod.survey_heights(units, store, ground, workers=args.workers)
        height_counts = buildings_mod.assign_heights(units)
        dump(work / "units.pkl", (units, height_counts))
    log("buildings (%.0f s): %d of them, heights from %s" % (time.time() - t, len(units), height_counts))
    stock = buildings_mod.Stock(units, _passage_cuts(net, footprints))

    # ---- the bridges' heights and shapes ------------------------------------------------------
    t = time.time()
    if kept("decks", "decks.pkl"):
        decks = load(work / "decks.pkl")
        decks.mark(net)
    else:
        decks_mod.finish(decks, net, terrain, net.surfaces, stock, ground_sources, log)
        dump(work / "decks.pkl", decks)
    ground = decks.ground(terrain)
    log("decks (%.0f s)" % (time.time() - t))
    if args.until == "decks":
        (work / "bridge_notes.json").write_text(json.dumps(decks.notes, indent=1))
        return 0

    # ---- places, exits, helipads, street names ------------------------------------------------
    t = time.time()
    boundary = places_mod.playable_boundary(area)
    if kept("places", "places.json"):
        doc = json.loads((work / "places.json").read_text())
    else:
        def road_height(e, x, n):
            return decks.height(ground, e, x, n)
        place_list, notes = places_mod.make_places(net, ground, units, road_height)
        # The roads out are closed as they are found from where the player starts.
        begin = place_list.get("oxford_circus")
        cordon = {}
        doc = {"places": place_list, "notes": notes, "cordon": cordon,
               "exits": places_mod.make_exits(net, ground, boundary, road_height,
                                              (begin["x"], -begin["z"]) if begin else None, cordon),
               "helipads": places_mod.make_helipads(units, ground, boundary, store),
               "labels": atlas_mod.street_labels(net)}
        (work / "places.json").write_text(json.dumps(doc))
    # How far outside the edge the unseen wall round the map stands: behind every closure.
    wall_out = places_mod.wall_out(doc["exits"], boundary)
    log("places (%.0f s): %d places, %d exits, %d helipads, %d street names set" % (
        time.time() - t, len(doc["places"]), len(doc["exits"]), len(doc["helipads"]), len(doc["labels"])))
    log("cordon: " + ", ".join("%s %s" % (k.replace("_", " "), v) for k, v in doc.get("cordon", {}).items())
        + ", the wall round the map %.0f m outside its edge" % wall_out)

    # ---- tiles --------------------------------------------------------------------------------
    t = time.time()
    keep_clear = [(p["x"], -p["z"], places_mod.CLEAR_OF_PLACE) for p in doc["places"].values()]
    keep_clear += [(e["x"], -e["z"], places_mod.CLEAR_OF_EXIT) for e in doc["exits"]]
    stone = [e.line for e in net.edges if e.kind == "drive" and e.name in STONE_STREETS]
    deep = [w for w, kind in zip(data.waters, data.water_kinds) if kind in ("river", "canal")]
    tile_mod.CTX = tile_mod.Context(
        area=area, out_dir=out, terrain=terrain, net=net,
        look=roads_mod.Lookup(net, data.node_tags),
        ground_sources=ground_sources, stock=stock, decks=decks,
        boundary=boundary, keep_clear=keep_clear,
        keep_out=[places_mod.closure_ground(e) for e in doc["exits"]],
        exits=_by_tile(doc["exits"]), labels=_by_tile(doc["labels"]),
        stone_tree=STRtree(stone) if stone else None, wet_tree=STRtree(deep) if deep else None)
    results_path = work / "tiles.json"
    results = {}
    if results_path.exists() and not state["again"] and STAGES.index("tiles") < start:
        results = {tuple(v["tile"]): v for v in json.loads(results_path.read_text())}
    wanted = area.all_tiles()
    if args.tiles:
        chosen = {tuple(int(v) for v in name.split("_")) for name in args.tiles.split(",")}
        todo = [tl for tl in wanted if tl in chosen]
    else:
        todo = [tl for tl in wanted if tl not in results or not (out / "tiles" / (tile_name(*tl) + ".tile")).exists()]
    # the playable tiles are the slow ones: hand them out first, and one at a time
    todo.sort(key=lambda tl: (not area.is_play(*tl), tl[1], tl[0]))
    failed = []
    if todo:
        log("tiles: %d to build with %d workers" % (len(todo), args.workers))
        done = 0
        if args.workers > 1 and len(todo) > 1:
            with multiprocessing.get_context("fork").Pool(args.workers) as pool:
                for tl, stats, error in pool.imap_unordered(_one_tile, todo, chunksize=1):
                    done += 1
                    if error:
                        failed.append((tl, error))
                        log("tile %s FAILED:\n%s" % (tile_name(*tl), error))
                    else:
                        results[tl] = stats
                    if done % 20 == 0 or done == len(todo):
                        log("tiles: %d of %d (%.0f s)" % (done, len(todo), time.time() - t))
                        results_path.write_text(json.dumps([tile_mod.slim(v) for v in results.values()]))
        else:
            for tl in todo:
                tl, stats, error = _one_tile(tl)
                if error:
                    failed.append((tl, error))
                    log("tile %s FAILED:\n%s" % (tile_name(*tl), error))
                else:
                    results[tl] = stats
        results_path.write_text(json.dumps([tile_mod.slim(v) for v in results.values()]))
    tile_mod.CTX = None
    seams = tile_mod.check_seams(area, results, decks.pits)
    cracks = 0
    for what in ("ground", "decks"):
        found = seams[what]
        cracks += len(found["edges_with_a_crack"])
        log("tiles, %s: %d edges between tiles compared: %d the same, %d within %.1f mm, %d along the block a bridge stands on, %d with a crack" % (
            what, found["edges_compared"], found["edges_the_same"],
            found["edges_near_enough"] - found["of_those_edges_along_a_bridges_block"],
            1000.0 * found["furthest_apart_of_those_m"], found["of_those_edges_along_a_bridges_block"],
            len(found["edges_with_a_crack"])))
    log("tiles (%.0f s): %d built" % (time.time() - t, len(results)))

    # ---- the files about the whole map --------------------------------------------------------
    t = time.time()
    px0, pn0, px1, pn1 = area.play_rect()

    def lift(_coords, edge):
        """Footways lie on the pavement, a kerb's height above the road."""
        return ground_mod.KERB_H if edge.kind == "foot" else 0.0

    net_stats = netfile.write(out / "roads.bin", net, ground, rect, lift, decks)
    write_json(out / "map.json", {
        "origin_bng": [ORIGIN_E, ORIGIN_N],
        "frame": "x east, y up (metres above sea level), z south; heading_deg clockwise from north, 0 faces -z",
        "tile_m": common.TILE, "cell_m": terrain_mod.CELL,
        "tiles": sorted([[tl[0], tl[1], 1 if area.is_play(*tl) else 0] for tl in results]),
        "rect": {"xmin": r2(fx0), "xmax": r2(fx1), "zmin": r2(-fn1), "zmax": r2(-fn0)},
        "play_rect": {"xmin": r2(px0), "xmax": r2(px1), "zmin": r2(-pn1), "zmax": r2(-pn0)},
        "boundary": [[r2(x), r2(-n)] for x, n in list(boundary.exterior.coords)[:-1]],
        # how far outside that the unseen wall round the map stands: behind every closure
        "wall_out_m": wall_out,
        "kinds": ground_mod.KINDS,
        "kind_colours": [[round(c, 3) for c in ground_mod.KIND_COLOUR[k]] for k in ground_mod.KINDS],
        "surfaces": ground_mod.SURFACES,
        "paint_colours": [list(c) for c in markings_mod.COLOURS],
        "kerb_m": ground_mod.KERB_H,
        "river_level_m": ground_mod.RIVER_LEVEL,
        "shift": _shift_for_game(shift_doc["field"]),
        "places": doc["places"], "helipads": doc["helipads"],
        "exits": doc["exits"],
    }, indent=1)

    play = [r for r in results.values() if r["play"]]
    sizes = np.array([r["bytes"] for r in results.values()]) if results else np.zeros(1)
    report = {
        "generated_by": "tools/map/build.py",
        # Said by the street data itself, which may have been read on an earlier run.
        "projection": getattr(data, "converted_by", "") or common.CONVERTER_NAME,
        "area": area.describe(),
        "osm_counts": data.counts,
        "alignment": shift_doc["report"],
        "graph": dict(net_stats, signal_junctions=sum(1 for nd in net.nodes if nd.signal),
                      restrictions_tied_to_edges=len(net.restrictions), crossings_on_roads=len(net.crossings),
                      dual_carriageway_halves=sum(1 for e in net.edges if e.pair >= 0)),
        "heights": {"path": "lidar", "by_source": {k: v for k, v in height_counts.items() if k != "built_since_the_survey"},
                    "built_since_the_survey": height_counts.get("built_since_the_survey", 0),
                    "roof_percentile": buildings_mod.ROOF_PERCENTILE, "level_height_m": buildings_mod.LEVEL_HEIGHT,
                    "centre_point_height_m": _tallest(units, "centre_point")},
        "terrain": dict(terrain_stats, min_y=round(float(terrain.grid.min()), 2), max_y=round(float(terrain.grid.max()), 2)),
        "tiles": {
            "built": len(results), "playable": len(play), "failed": [tile_name(*tl) for tl, _e in failed],
            "bytes_total": int(sizes.sum()), "bytes_largest": int(sizes.max()), "bytes_middle": int(np.median(sizes)),
            "ground_triangles": int(sum(r["ground"]["triangles"] for r in play)),
            "deck_triangles": int(sum(r["decks"]["triangles"] for r in results.values() if "decks" in r)),
            "tiles_a_bridge_crosses": int(sum(1 for r in results.values() if "decks" in r)),
            "building_triangles": int(sum(r["buildings"]["wall_triangles"] + r["buildings"]["roof_triangles"]
                                          for r in results.values())),
            "building_pieces": int(sum(r["buildings"]["units"] for r in results.values())),
            "paint_lines": int(sum(r["markings"]["lines"] for r in play)),
            "parking_slots": int(sum(r["parking"] for r in play)),
            "exits": int(sum(r["exits"] for r in play)),
            "seconds_of_work": round(float(sum(r["seconds"] for r in results.values())), 0),
        },
        "seams": seams,
        "bridges": decks.notes,
        "places": {"count": len(doc["places"]), "notes": doc["notes"], "names": sorted(doc["places"])},
        "cordon": doc.get("cordon", {}),
        "helipads": len(doc["helipads"]),
        "clamped": net.clamps[:200],
        "names": {"note": "only street names (highway ways) reach map_data/built/",
                  "stripped": data.counts.get("names_stripped")},
    }
    write_json(out / "report.json", report, indent=1)
    log("map.json, roads.bin, report.json (%.0f s); everything %.0f s" % (time.time() - t, time.time() - t_begin))
    if failed or cracks:
        log("NOT CLEAN: %d tiles failed, %d edges between tiles have a crack" % (len(failed), cracks))
        return 1
    return 0


def _by_tile(items) -> dict:
    out = {}
    for item in items:
        out.setdefault(tile_of(item["x"], -item["z"]), []).append(item)
    return out


def _passage_cuts(net, footprints) -> list:
    cut = roads_mod.foot_passage_cut(net, footprints)
    return ground_mod._polys(cut) if cut is not None else []


def _tallest(units, key: str):
    found = [u.height for u in units if u.place_key == key]
    return round(max(found), 1) if found else None


def _shift_for_game(field: dict) -> dict:
    """The alignment field as the game reads it: how far east and north the streets were moved
    at the middle of each square, row by row from the south."""
    f = align.ShiftField.from_dict(field)
    rows, cols = f.dx.shape
    return {"x0": r2(f.x0), "n0": r2(f.n0), "step": f.step, "rows": rows, "cols": cols,
            "east": [round(float(v), 3) for v in f.dx.reshape(-1)],
            "north": [round(float(v), 3) for v in f.dn.reshape(-1)]}


if __name__ == "__main__":
    sys.exit(main())
