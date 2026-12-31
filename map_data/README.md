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
| `raw/lidar_dsm_1m.tif` | EA LIDAR Composite Last Return DSM, 1 m, 2022: tiles TQ28se and TQ38sw cut to E 528960–530020, N 180480–181480 | 2026-12-31T18:35:27Z | 2,915,613 | `4b427ef11551e749dabcdd3789adbfdb0051e9c2fb2917c88e43b08cf6a85642` |
| `raw/lidar_dtm_1m.tif` | EA LIDAR Composite DTM, 1 m, 2022: the same two tiles, the same rectangle | 2026-12-31T18:35:47Z | 2,342,507 | `cb92de4c535f0502b3e49f9c966f2a167b365025d4b0fc6842e7db4f8d7bc39e` |

The two LiDAR files are cut from these four whole tiles, which are too big for
git and stay in `cache/lidar_tiles/`:

| Tile | Bytes | sha256 |
| --- | --- | --- |
| `lidar_composite_last_return_dsm-2022-1-TQ28se.zip` | 72,675,407 | `975c28f358bb6bfa1665cc71b863130c4502553d3b8c14ff4d7dd117f9c5e296` |
| `lidar_composite_last_return_dsm-2022-1-TQ38sw.zip` | 70,703,486 | `82ab71c7bd59cd1bd87d9bdbf539db44c235e75b0a40facdaf95ef79e74c8a70` |
| `lidar_composite_dtm-2022-1-TQ28se.zip` | 66,438,547 | `c2eb56e1954877702f23d55e1235cc82f2577ba2c3ca12b24325a645aeef390c` |
| `lidar_composite_dtm-2022-1-TQ38sw.zip` | 63,013,968 | `d01e0020ff21433394225ebcba79028b7b568e614ae27774860d86b9841fc303` |

`raw/sources.json` is the machine-readable copy of these tables, with the
address each tile came from, and is updated by `tools/map/fetch.py` and
`tools/map/crop_lidar.py`, refusals included.

The 2022 composite is the newest survey published for this square (the
single-flight National LIDAR Programme tile is from 2020). It is stitched from
flights made between February 2003 and May 2022, so some of what it shows is
older than the rest; the tiles' own metadata asks for the credit
"© Environment Agency copyright and/or database right 2022. All rights reserved."

### Getting the LiDAR

`tools/map/fetch.py` has two ways and tries them in this order:

1. The Environment Agency's coverage service, which would cut out exactly the
   map rectangle. It has answered "too many requests" every time it was asked
   (four times, each listed in `raw/sources.json`). It is asked at most once
   per model and not at all within 24 hours of a refusal.
2. The whole 5 km tiles that the Defra survey download page hands out, from
   the address that page itself uses: **LIDAR Composite Last Return DSM** and
   **LIDAR Composite DTM**, 1 m, 2022, tiles **TQ28se** and **TQ38sw**. The map
   crosses easting 530000, where one tile stops and the next begins, so both
   are needed. Four zips of 60 to 70 MB each go into `cache/lidar_tiles/`.

`tools/map/crop_lidar.py` then cuts the tiles down to the map rectangle and
writes `raw/lidar_dsm_1m.tif` and `raw/lidar_dtm_1m.tif` (2 to 3 MB each),
noting in `raw/sources.json` which tiles they came from, with size and sha256.
Those two files are committed, so a fresh checkout builds the same map without
downloading anything. `raw/.gitignore` keeps everything else in that folder out
of git.

If neither way works on some machine, fetch the tiles by hand from
<https://environment.data.gov.uk/survey>: draw a small box round Soho, pick
**LIDAR Composite Last Return DSM** and then **LIDAR Composite DTM** (newest
year, 1 m) and take the links that end in **TQ28se** and **TQ38sw**. Put the
zips (or the `.tif`/`.asc` files inside them) into `map_data/raw/`. File names
must contain `dsm` or `dtm`. Mind the square: the page offers every tile the
box touches and every year a product was flown, and a tile for the square next
door looks just the same. Without TQ38sw the easternmost 20 m of the map
(x > 510) has no LiDAR; there the ground is continued level and heights stay
on floor counts.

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
game and is never merged. It has not been needed so far.

### What the build does with it

The build has two height paths and picks one by itself. Without the LiDAR the
ground is flat at y = 0 and heights come from the OSM `height` tag, else
`building:levels` x 3.5 m, else the median of the known heights within 60 m.
With it (now), `report.json` says what was measured:

**Lining up.** The OSM outlines are laid over everything the survey shows
standing more than 3 m high and slid about until they fit best. They fit best
0.97 m further west and 0.30 m further south, so all OSM geometry is moved by
that (it is moved whenever the answer is more than 0.5 m). Measured on parts of
the map one at a time the answer is between 0.3 and 1.5 m west nearly
everywhere, so it is a real offset and not noise.

**The ground.** The terrain model is sound on the streets and a guess under
buildings: the survey never saw the ground there, so the published ground is
strung between whatever low points the laser reached, which in Soho means light
wells, basement areas and, where a site was open on the day, the bottom of the
excavation. Taken as it comes it would put pits up to 13.5 m deep into the
blocks and pull the roads beside them down too. So `tools/map/lidar.py`
believes the terrain model only on ground that

* nothing stood on (the surface model is within 0.5 m of the terrain model),
* is at least 2 m clear of every wall, a wall being an OSM outline or anything
  the survey itself shows standing more than 2.5 m high,
* can be reached from a carriageway without ever stepping more than 0.2 m
  between one cell and the next, which lets in a square or a churchyard that
  opens off the street and keeps out a sunken yard or a roof terrace, and
* agrees with the believed ground round about (within 1.0 m of the middle
  height of the 20 m around it and 0.4 m of the average close by).

That is 19 % of the map. Everywhere else the ground is carried smoothly from
the believed ground on every side, and the whole is then smoothed over about
3.5 m and sampled on an 8 m grid. Where the survey saw bare carriageway, the
game's ground ends up within 0.15 m of it for 99.1 % of cells and within 0.3 m
for 99.8 %.

**The surface.** Each 8 m cell of that grid is two flat triangles, split from
its south-west corner to its north-east one, and the ground is exactly those
triangles. The ground mesh is cut along the same lines, road paint is cut along
them too, and every height in `roads.json` and `places.json` is read off the
same triangles, so they all agree. (A smooth patch across each cell would do on
flat ground. On real ground the mesh's triangles sit as much as 8 cm off it,
which is enough to bury paint laid 2 cm above the road.)

**Roofs.** Each roof is the 75th percentile of the surface model inside the
footprint, which finds the main roof and not the plant standing on it, measured
from the game's ground along the building's outline. Where that comes to less
than half of a height of 10 m or more stated in OSM, the building went up after
the aircraft passed, and OSM's figure is used (9 buildings). Centre Point
measures 113.5 m to its main roof and 116.2 m to the top of the plant on it;
the published 117 m is to the very top. Helipad roofs are tested for flatness.

`python3 tools/map/selftest_lidar.py` exercises all of this with made-up
rasters that are wrong in the ways the real ones are: a terrain model that is
nonsense under every building, a 14 m building site, a known offset to find.

## Rebuilding

```
pip install -r tools/requirements.txt
pip install --use-pep517 osgb        # recommended: exact OSTN15 grid conversion
tools/map/build_map.sh               # fetch if missing, build, bake, check
```

or step by step:

```
python3 tools/map/fetch.py                                   # raw data, only if missing
python3 tools/map/crop_lidar.py                              # cuts whole tiles to size; nothing to do once that is done
python3 tools/map/build.py                                   # -> built/*.json, cache/bake/
godot --headless --path . --script res://tools/godot/bake_map.gd   # -> built/soho.scn
python3 tools/map/checks.py                                  # pictures in out/map/, probe -> report.json
```

`GODOT=/path/to/godot` if Godot 4.8 is not on the PATH. `checks.py --no-shots`
skips the pictures (they need a display, or `xvfb-run` on a headless Linux box).
The build takes about 25 seconds, the whole script about a minute.

The same input gives the same output: the JSON files come out byte for byte
the same, and the bake leaves `soho.scn` alone when its input has not changed
(Godot gives the nodes of a packed scene random ids, so a second bake would
differ by a few kilobytes for no reason; the bake therefore stores a
fingerprint of its input on the root node, meta `bake_input`, and compares).
`godot --headless --path . --script res://tools/godot/bake_map.gd -- --force`
bakes regardless. Timings (how long the scene takes to load) are the one thing
that differs between runs, so they are written to `out/map/timings.json` and
kept out of `report.json`.

`tools/map/build_map.sh` downloads nothing while the raw files are there. When
the LiDAR is missing it asks each service at most once per model, and not at
all within 24 hours of a refusal. `python3 tools/map/build.py` and the bake
never touch the network.

## World frame

X east, Y up, Z south (north is −Z), metres. Origin at British National Grid
(529490, 180980): `x = E − 529490`, `z = −(N − 180980)`,
`y = height above Ordnance Datum − base_elevation` (`base_elevation` is in
`places.json`: 12 m with the survey in, 0 when the ground is flat). Soho is
highest along Oxford Street, about y = 15 to 16, and falls to the south and
south-east: Piccadilly Circus is at about y = 9. Headings are degrees clockwise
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
alignment shift, how much of the terrain model was believed and how deep the
deepest pit was that it filled, how many buildings went up after the survey,
triangle and chunk counts, how far above the road the paint lies, the narrowest
corridor of every drivable edge, building passages, everything that was
clamped, and the result of the checks.

## Names

Real street names are kept. Every shop, venue, amenity, office and building
name is dropped the moment the OSM file is read (`tools/map/osm.py`), so none
can reach `built/`. `report.json` counts what was dropped. Shopfronts in the
game are plain coloured fascias with no lettering.

## Checks

`tools/map/checks.py` renders the baked scene from straight above and lays the
raw OSM outlines over it (`out/map/top_overlay.png`), takes street-level
pictures at the named places, and runs `tools/godot/map_probe.gd`: a ray down
every 2 m of every drivable road (there must be road within 3 cm of the
expected height), and a 2.0 m wide, 1.2 m high box swept 0.35 m above the
surface along every drivable road and along two routes from Oxford Circus to
Cambridge Circus. It also fails the map if any road paint lies less than 1 cm
or more than 4 cm above the ground.
