# Map data

Everything the game knows about Soho comes from here. The folder is kept apart
from the game code on purpose: it holds third-party data under its own licences.

| Folder | What | In git |
| --- | --- | --- |
| `raw/` | The downloads, untouched, plus `sources.json` (where, when, size, sha256) | yes |
| `built/` | What the game loads: `soho.scn`, `roads.json`, `places.json`, `atlas.json`, `report.json` | yes |
| `cache/` | Intermediate arrays, probe results, unpacked LiDAR tiles, self-test output | no |

## Sources and licences

**OpenStreetMap** street layout, building outlines, floor counts.
© OpenStreetMap contributors, Open Database Licence (ODbL) 1.0,
<https://www.openstreetmap.org/copyright>. `raw/soho_osm.xml` and the data
derived from it in `built/` are offered under the same licence.

**Environment Agency LiDAR Composite, 1 m DSM and DTM** building heights and
ground levels. Open Government Licence v3.0,
<https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/>.
"Contains public sector information licensed under the Open Government
Licence v3.0. © Environment Agency copyright and/or database right."

Both must be credited in the game and in `CREDITS.md`.
No Google Maps, Street View or Google 3D tiles were used at any point.

### Raw files

| File | Source | Downloaded (UTC) | Bytes | sha256 |
| --- | --- | --- | --- | --- |
| `raw/soho_osm.xml` | `https://api.openstreetmap.org/api/0.6/map?bbox=-0.1425,51.5095,-0.1280,51.5170` | 2026-12-25T23:26:31Z | 11,794,333 | `71578f08da814f6f345a0d3b1f627988186495466fb9bb2fe22e75faf79087cb` |
| `raw/lidar_dsm_1m.tif` | EA WCS, DSM 1 m, E 528960–530020, N 180480–181480 | **not yet**: refused three times on 2026-12-25 and once more on 2026-12-31 (HTTP 429) | | |
| `raw/lidar_dtm_1m.tif` | EA WCS, DTM 1 m, same rectangle | **not yet**: not asked after the DSM was refused | | |

`raw/sources.json` is the machine-readable copy of this table and is updated
by `tools/map/fetch.py`, refusals included.

### The LiDAR is missing: what that means

The build has two height paths and picks one by itself:

* **LiDAR present**: ground follows the terrain model (smoothed, about 3.5 m),
  each roof is the 75th percentile of the surface model inside the footprint,
  OSM is cross-checked against the LiDAR and shifted if it sits more than
  0.5 m off, helipad roofs are tested for flatness.
* **LiDAR missing (now)**: flat ground at y = 0, heights from the OSM `height`
  tag, else `building:levels` x 3.5 m, else the median of the known heights
  within 60 m. `report.json` says how many buildings took which route.

To add the LiDAR later, either

1. run `python3 tools/map/fetch.py --force-lidar` (the service rate-limits;
   the script asks once per model and backs off), or
2. download the tiles by hand from <https://environment.data.gov.uk/survey>:
   draw a small box round Soho, pick **LIDAR Composite Last Return DSM** and
   then **LIDAR Composite DTM** (newest year, 1 m) and take the links that end
   in **TQ28se**. Put the zips (or the `.tif`/`.asc` files inside them) into
   `map_data/raw/`. File names must contain `dsm` or `dtm`. TQ28SE stops at
   easting 530000, so the easternmost 20 m of the map (x > 510) has no LiDAR
   unless tile TQ38SW is added too; there the ground is continued level and
   heights stay on floor counts. Mind the square: the page offers every tile
   the box touches and every year a product was flown, and a tile for the
   square next door looks just the same.

Then run `tools/map/build_map.sh` again. Nothing else changes.

If the tiles are on a computer that cannot hand them to the machine doing the
build (a cloud session takes no files that size), `tools/map/send_tiles.sh`
carries them through the repository. Run on the computer that has them, it
finds the TQ28SE and TQ38SW tiles on the Desktop or in Downloads (a tile for
any other square is left alone, with a line saying so), cuts them into pieces
and pushes those one at a time to a branch of their own, `lidar-upload`, with
a list of checksums last. A run that is interrupted carries on, the same day,
from the piece that did not arrive. `tools/map/send_tiles.sh --receive` on
the build machine puts the files into `map_data/raw/` and checks every byte;
`--done` deletes the branch again. That branch shares no history with the
game and is never merged.

A full tile is about 100 MB per model, far too big for git. The script
therefore runs `tools/map/crop_lidar.py` first, which cuts the tiles down to
the map rectangle and writes `raw/lidar_dsm_1m.tif` and `raw/lidar_dtm_1m.tif`
(a few megabytes each, the same two files the download would have given) and
notes in `raw/sources.json` which tiles they came from, with size and sha256.
Those two files are what gets committed; `raw/.gitignore` keeps everything
else in the folder out of git, and the tiles can be moved away afterwards.
Add the new rows to the table above when that happens.

`python3 tools/map/selftest_lidar.py` exercises all of this with made-up rasters.

## Rebuilding

```
pip install -r tools/requirements.txt
pip install --use-pep517 osgb        # recommended: exact OSTN15 grid conversion
tools/map/build_map.sh               # fetch if missing, build, bake, check
```

or step by step:

```
python3 tools/map/fetch.py                                   # raw data, only if missing
python3 tools/map/crop_lidar.py                              # only when LiDAR tiles were added by hand
python3 tools/map/build.py                                   # -> built/*.json, cache/bake/
godot --headless --path . --script res://tools/godot/bake_map.gd   # -> built/soho.scn
python3 tools/map/checks.py                                  # pictures in out/map/, probe -> report.json
```

`GODOT=/path/to/godot` if Godot 4.8 is not on the PATH. `checks.py --no-shots`
skips the pictures (they need a display, or `xvfb-run` on a headless Linux box).
The build takes about 15 seconds, the whole script about a minute.

The same input gives the same output: the JSON files come out byte for byte
the same, and the bake leaves `soho.scn` alone when its input has not changed
(Godot gives the nodes of a packed scene random ids, so a second bake would
differ by a few kilobytes for no reason; the bake therefore stores a
fingerprint of its input on the root node, meta `bake_input`, and compares).
`godot --headless --path . --script res://tools/godot/bake_map.gd -- --force`
bakes regardless. Timings (how long the scene takes to load) are the one thing
that differs between runs, so they are written to `out/map/timings.json` and
kept out of `report.json`.

`tools/map/build_map.sh` asks the LiDAR service at most once per model, and
not at all within 24 hours of a refusal. `python3 tools/map/build.py` and the
bake never touch the network.

## World frame

X east, Y up, Z south (north is −Z), metres. Origin at British National Grid
(529490, 180980): `x = E − 529490`, `z = −(N − 180980)`,
`y = height above Ordnance Datum − base_elevation` (`base_elevation` is in
`places.json`; 0 while the ground is flat). Headings are degrees clockwise
from north: 0 faces −Z, 90 faces +X.

The ground mesh covers the LiDAR rectangle, x −530…530, z −500…500. OSM was
asked for a latitude/longitude box, which in grid metres is a slightly tilted
rectangle inside that: `places.json` gives it as `boundary`, and its bounding
box as `bounds`. Outside it there are roads but few buildings.

## What is in `built/`

**`soho.scn`** root `Soho` (Node3D) with three children:

* `Ground` 64 m chunks. MeshInstance3D `ground_XX_ZZ`, and one StaticBody3D
  per chunk and surface, `ground_XX_ZZ_road|pavement|grass`, with
  `get_meta("surface")` = `road`, `pavement` or `grass`. Pedestrianised
  streets are road-level paving and count as `pavement`.
* `Buildings` 128 m chunks. MeshInstance3D `buildings_XX_ZZ` and StaticBody3D
  `buildings_XX_ZZ_col` with meta `surface` = `building` (walls and flat roofs).
* `Markings` 64 m chunks of road paint, no collision, no shadows.

All bodies are static, on physics layer 1, with one `ConcavePolygonShape3D`
child called `Shape`. Materials are not embedded: the scene points at
`res://src/world/{ground,building,marking}_material.tres`. The shaders read the
global uniforms `wetness` and `night` (0…1).

**`roads.json`**

```
nodes        [{id, x, y, z, signal}]
edges        [{id, a, b, name, class, oneway (0, 1 = a→b only, -1 = b→a only), width, lanes,
               maxspeed_mph, bus_only, drivable, kind ("road" | "pedestrian" | "footway"),
               corridor, pts [[x, y, z], ...]}]
restrictions [{from_edge, via_node, to_edge, type}]      type as in OSM: no_left_turn, only_straight_on, ...
crossings    [{x, y, z, kind ("signal" | "zebra" | "unmarked"), edge}]
```

`width` is the carriageway as built, kerb to kerb. `corridor` is the narrowest
gap between buildings along the edge. `drivable` is the legal answer for
ordinary traffic; pedestrianised streets (`kind` "pedestrian") are still
road-level and physically drivable. Footways and alleys are included as
non-drivable edges with a nominal width. Traffic keeps left.

**`places.json`** `origin_bng`, `base_elevation`, `bounds`, `boundary`,
`map_rect`, and

```
places   {key: {x, y, z, heading_deg, street, edge, ...}}   on a carriageway, facing along it
exits    [{x, y, z, dir_x, dir_z, width, name, kind, street_width}]   15 m inside the boundary, dir points out
parking  [{x, y, z, heading_deg, kind ("car" | "van" | "scooter"), street, edge}]   centre of the slot
helipads [{x, y, z, radius, height_above_ground, roof_clear_radius, key?}]
```

Place keys: `oxford_circus`, `cambridge_circus`, `piccadilly_circus`,
`st_giles_circus`, `soho_square`, `golden_square`, `centre_point`,
`old_compton_street`, `regent_street_curve`. The four circuses also carry
`junction_x`/`junction_z`, the middle of the junction itself.

**`atlas.json`** for the minimap: `buildings`, `parks`, `water`, `plazas` as
flat rings `[x, z, x, z, ...]`, `building_heights` (one per building ring) and
`labels` `[{text, x, z, angle_deg, cls}]`, one or two per named street.

**`report.json`** counts against expectations, which height path was used,
alignment shift, triangle and chunk counts, the narrowest corridor of every
drivable edge, building passages, everything that was clamped, and the result
of the checks.

## Names

Real street names are kept. Every shop, venue, amenity, office and building
name is dropped the moment the OSM file is read (`tools/map/osm.py`), so none
can reach `built/`. `report.json` counts what was dropped. Shopfronts in the
game are plain coloured fascias with no lettering.

## Checks

`tools/map/checks.py` renders the baked scene from straight above and lays the
raw OSM outlines over it (`out/map/top_overlay.png`), takes street-level
pictures at the named places, and runs `tools/godot/map_probe.gd`: a ray down
every 2 m of every drivable road (there must be road at the expected height),
and a 2.0 m wide, 1.2 m high box swept 0.35 m above the surface along every
drivable road and along two routes from Oxford Circus to Cambridge Circus.
