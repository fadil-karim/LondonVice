# Map data

Everything the game knows about London comes from here. The folder is kept apart
from the game code on purpose: it holds third-party data under its own licences.

| Folder | What | In git |
| --- | --- | --- |
| `raw/` | `sources.json`: every download, with its address, the time, its size and its sha256 | yes |
| `built/` | What the game loads: `map.json`, `roads.bin`, `report.json` and 414 files in `tiles/`, about 125 MB in all | yes |
| `cache/` | The downloads themselves (about 1.8 GB), the survey unpacked (2.3 GB) and each stage of the build (about 1 GB) | no |

## What it covers

A rectangle of central London 9.7 km from west to east and 7.2 km from south to
north, 69.7 km²: British National Grid eastings 525312 to 535040, northings
177152 to 184320. Hyde Park, Kensington Gardens, Regent's Park and Primrose Hill
are inside it whole, and so is the Thames from Battersea Bridge to Tower Bridge
with every road bridge between them. Battersea Park is cut by the southern edge.

It is built in square tiles of 512 m, named by their south-west corner over 512
(`1033_353` is the tile with Oxford Circus in it), so a tile keeps its name if
the map grows. 266 tiles can be driven and walked in. A ring two tiles deep
round them, 148 more, is scenery: buildings and plain ground, so the city does
not stop where the cordon does. `common.LONDON` in `tools/map/common.py` says
which tiles are built.

The rectangle is our own, drawn on the grid round the parks and the river. No
other game's map was looked at, traced or fetched to make it.

## Sources and licences

**OpenStreetMap**: street layout, street names, building outlines, floor
counts, water, parks, railways. © OpenStreetMap contributors, Open Database
Licence (ODbL) 1.0, <https://www.openstreetmap.org/copyright>. The data built
from it in `built/` is offered under the same licence. It is read from the
Greater London extract that OpenStreetMap France keeps at
<https://download.openstreetmap.fr/extracts/europe/united_kingdom/england/>,
one file of about 150 MB.

**Environment Agency LIDAR Composite, 1 m, 2022**: ground levels from the
terrain model (DTM) and roof and bridge heights from the last-return surface
model (DSM). Open Government Licence v3.0,
<https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/>.
"Contains public sector information licensed under the Open Government
Licence v3.0. © Environment Agency copyright and/or database right 2022. All
rights reserved." The map touches twelve of the survey's 5 km squares: TQ27ne,
TQ27nw, TQ28ne, TQ28nw, TQ28se, TQ28sw, TQ37ne, TQ37nw, TQ38ne, TQ38nw, TQ38se
and TQ38sw. That is 24 archives of 60 to 75 MB, 1.6 GB together. The composite
is stitched from flights made over many years, so some of what it shows is
older than the rest.

Both must be credited in the game and in `CREDITS.md`.
No Google Maps, Street View or Google 3D tiles were used at any point.

`raw/sources.json` lists the extract and each of the 24 archives with the
address it came from, when, its size and its sha256, and says what day the
street data is of. `tools/map/fetch.py` writes it. Nothing else in `raw/` is
versioned: the downloads are too big for git and are fetched again when needed.

## Rebuilding

```
pip install -r tools/requirements.txt
pip install --use-pep517 osgb        # the exact grid conversion; see tools/requirements.txt
tools/map/build_map.sh               # fetch what is missing, then build
```

or a step at a time:

```
python3 tools/map/fetch.py --list                 # what the map needs and what is already there
python3 tools/map/fetch.py                        # fetch what is missing into cache/
python3 tools/map/build.py                        # every stage not yet done
python3 tools/map/build.py --from roads           # again from that stage on
python3 tools/map/build.py --tiles 1033_353       # those tiles again, then the files about the whole map
python3 tools/map/build.py --area 1033:1037,355:357,1 --out out/try    # a few tiles, somewhere else
```

The fetch asks the survey's download page for one archive at a time with a
pause between, and leaves alone whatever is already there, whole. The survey
also has a service that cuts a rectangle to size; it refused every request made
for this map, so it is not asked. The build itself never touches the network.

The build runs in twelve stages and keeps each one's work in
`cache/build/`, so a run starts where the last one stopped and `--from` does a
stage and everything after it again. From nothing it takes about a quarter of
an hour on four cores and wants about 10 GB of memory and 6 GB of disk.

| Stage | What it does |
| --- | --- |
| `osm` | Reads the street data out of the extract. Every name that is not a street's is dropped here |
| `shift` | Moves the street data, place by place, to sit on the survey |
| `roads` | The road network and how wide each carriageway is |
| `ground0` | The height of the ground, a first time, knowing nothing about bridges |
| `bridges` | How high every bridge is, which stand clear of that ground, and where each meets its street |
| `blocks` | The blocks between the roads, and the water |
| `terrain` | The ground again, held up to each bridge's end and given back to what only passes a bridge by |
| `units` | The buildings and how tall each is |
| `decks` | The bridges' heights and shapes |
| `places` | Named places, the cordon's roads out, helipads, street names for the corner map |
| `tiles` | One file for each tile, four at a time |
| `finish` | `map.json`, `roads.bin`, `report.json` |

## What the build does with it

`built/report.json` has the count behind every figure below.

**Lining up.** The street data was drawn over aerial pictures, each district
over its own, and the survey is the better measured of the two. So the streets
are moved onto the survey: the drawn buildings are laid over everything the
survey shows standing tall and slid about until they fit best, one 1,024 m
square at a time, 108 squares. The answers run from 0.5 m west to 1.3 m east
and from 0.2 m south to 0.7 m north. A square that disagrees with all its
neighbours is put right, and between the middles of the squares the move is
blended, so nothing tears along the edge of one. `map.json` carries the moves
as `shift`, for anything in the game that was placed on the map as first drawn.

**The ground.** The terrain model is sound on the streets and a guess under
buildings, where the survey never saw the ground and strung a surface between
whatever low points the laser reached: light wells, basement areas, the bottom
of every building site open on the day. Taken as it comes it would put pits
tens of metres deep into the blocks. So `tools/map/lidar.py` believes the
terrain model only on ground that

* nothing stood on (the two models agree within 0.5 m),
* is 2 m clear of every wall, a wall being a drawn building or anything the
  survey shows standing more than 2.5 m high,
* can be reached from a carriageway without stepping more than 0.2 m between
  one square metre and the next, which lets in a square or a churchyard that
  opens off the street and keeps out a sunken yard or a roof terrace,
* agrees with the believed ground round about, and
* is not carried by a structure or cut below the streets: water and its
  banks, bridges, railway tracks, and the open cuttings of the underpasses the
  game leaves out.

That is about three tenths of the map. Everywhere else the ground is carried
smoothly from the believed ground on every side. The whole is smoothed over
3.5 m and read off on a grid 8 m apart that is counted from the National Grid's
own zero, in 143 overlapping blocks, so every tile reads the same height where
two of them meet. The top of Primrose Hill, 67 m above sea level, is the
highest ground that can be played on; the scenery beyond it rises to 97 m
towards Hampstead.

**The surface.** Each 8 m cell of that grid is two flat triangles, split from
its south-west corner to its north-east one, and the ground is exactly those
triangles. The ground's mesh is cut along the same lines, road paint is cut
along them too, and every height in the files is read off the same triangles,
so they all agree to the millimetre.

**Bridges.** A road bridge is a deck: a second ground with heights of its own
on the same grid, cut into the same triangles. Its height is read along the
middle of the road from the surface model, which has the top of every bridge
in it. 177 roads on bridges were read; 49 of them stand clear of the ground
and are built, as 40 decks; the rest are streets on the ground. Where a deck
meets its street the two are at the same height on a straight line across the
road, and the street's ground is held up to it. A street or a stretch of water
that only passes under a bridge keeps the ground it had. What is built is the
road, a pavement and a parapet each side and a slab under them: piers, arches
and towers only where the street data has them as buildings, as it does at
Tower Bridge. `tools/map/decks.py` has the whole account.

**Water.** The Thames stands at one level, 1 m above sea level, about the
middle of its tide at Westminster. Canals, lakes and fountains lie on the
ground as built.

**Buildings.** A building is one or more pieces, each with the height the
survey gives it: the 75th percentile of the surface model inside the outline,
which finds the main roof and not the plant standing on it, measured from the
ground along its walls. Where the street data draws a building in parts (a
tower on a podium, a walkway between two towers) the parts are built as drawn,
and a part that starts above the street stays a bridge over it. The street
data's own figure is used where the survey has none, where the building went
up after the aircraft passed (549 of them), and for a piece the survey could
not see because another stands over it. Centre Point comes out at 113.5 m to
its main roof; the published 117 m is to the very top.

**Names.** Real street names are kept. Every shop, venue, office and building
name is dropped the moment the extract is read (`tools/map/osm.py`), so none
can reach `built/`: 24,480 named points, 13,413 named outlines and 18,658
named buildings in this area. Shopfronts in the game are plain coloured
fascias with no lettering.

## World frame

X east, Y up, Z south (north is −Z), metres. Origin at British National Grid
(529490, 180980): `x = E − 529490`, `z = −(N − 180980)`, and `y` is metres
above sea level. Headings are degrees clockwise from north: 0 faces −Z, 90
faces +X. The part that can be played in is x −4178 to 5550, z −3340 to 3828.
The edge the police hold is 96 m inside that (`boundary` in `map.json`), so the
streets are seen running on beyond the tape.

## What is in `built/`

**`tiles/<i>_<j>.tile`**: one tile, read by the game in one go
(`src/world/tile_file.gd`): a short header and one compressed block of plain
arrays. Every tile has its ground heights, a small picture of the ground for
drawing it from far off, its buildings and any bridge that crosses it. A tile
that can be played in has as well the ground's mesh with what is solid and
what kind of surface each part is, the water, the road paint, the kerbside
parking places and the cordon's roads out. `tools/map/tile.py` lists every
array and `tools/map/tilefile.py` the layout of the file.

**`roads.bin`**: the road network as plain arrays: junctions, edges with
their kind, class, width, name and the points along them, and lists that find
the streets near a point and the edges in a tile. Laid out like a tile;
`tools/map/netfile.py` lists the arrays. A road on a bridge has the bridge's
heights.

**`map.json`**: what is true of the whole map:

```
origin_bng, frame, tile_m, cell_m
tiles        [[i, j, 1 if it can be played in], ...]
rect         the whole map in the world frame; play_rect the part that can be played in
boundary     the edge of the part that can be played in
wall_out_m   how far outside that the unseen wall round the map stands: behind every closure
kinds, kind_colours, surfaces, paint_colours, kerb_m, river_level_m
shift        how far the streets were moved, on a grid
places       {key: {x, y, z, heading_deg, street, edge, ...}}   on a carriageway, facing along it
helipads     [{x, y, z, radius, height_above_ground, roof_clear_radius, key?}]
exits        [{x, y, z, dir_x, dir_z, width, name, kind, street_width, car, tape?}]   dir points out of the map
```

There are 39 named places: Oxford Circus and the rest of the Soho set, the two
ends of the test drives, and every road bridge over the river.

An exit is a road out, closed by the police. Its tape runs the width of its
street from wall to wall (`street_width`) and 0.4 m more at each end, centred
on the road, unless `tape` says otherwise: `[from, to]` in metres from the
middle of the road, to the right for someone looking out of the map. That is
there where the tape was cut short at a street that is still open, or made to
meet the next tape. `car` is 1 where a patrol car stands in front of the tape:
the road is wide enough, there is room between the tape and the junction, no
other stands within 6 m, the car would not stand in a street that is still
open, and the ground is level enough to stand a car on. `tools/map/places.py`
(`make_exits`) says how the closures are placed, and the build's log and
`report.json` say what it did: how many junctions on the edge were left
outside, how many tapes meet at a corner, and that no street is left open.

**`report.json`**: the counts: what was read and what was dropped, how far
each square was moved, how much of the terrain model was believed, where each
building's height came from, every bridge and how it was built, whether any
two tiles disagree along an edge (none does), and everything that had to be
squeezed to fit.

## Checks

The build compares every pair of neighbouring tiles along their shared edge,
ground and decks, and says so in its last lines: 499 edges of ground and 19 of
decks, all the same to the last bit but one that runs along the block a bridge
stands on, and none with a crack.

The game's own checks are in the project's `README.md`: `tests/probe_world.tscn`
visits every tile at the edge of the map and every named place and measures
what stands there against the ground under it, and `tests/drive_route.tscn`
drives the car from one named place to another.

## Known to be rough

* Underpasses and tunnels are left out: the road stops at the mouth and the
  cutting is filled in. Where a bridge's far side was such a road, the deck
  ends in the air (5 places).
* Railways are flat gravel. Rail bridges and footbridges are not built.
* The ground is one grid 8 m apart, so a wall holding up a street comes out as
  a bank, and a narrow street beside one leans: about 600 m of road in all
  leans more than 10° from side to side, the worst 21°.
* Canals and lakes follow the ground as it was filled in, and a low road
  across one is a causeway. A dock that opens into the river is closed by a
  quay.
* Steps are ramps.
* Six service streets run into the block a bridge's end stands on.
