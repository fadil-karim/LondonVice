extends RefCounted
## The facts about the map that the game needs at run time: named places, the roads out,
## the road network and which tiles there are.
##
## All of it is read once from the two small files the map build writes beside the tiles in
## res://map_data/built/: map.json and roads.bin. The tiles themselves come and go as the
## player moves (tiles.gd). Positions are in world metres: x east, y up, z south.

const TileFile := preload("res://src/world/tile_file.gd")

const DIR := "res://map_data/built/"
const TILE_DIR := DIR + "tiles/"
## A tile is this far across.
const TILE := 512.0
## What kind of way an edge of the network is, as roads.bin numbers them.
const KIND_NAMES: Array[String] = ["road", "pedestrian", "footway"]
const KIND_ROAD := 0
const KIND_FOOTWAY := 2
## How far a closure's tape runs on past the width of its street at each end, unless the map
## says from where to where it runs (closure_span).
const TAPE_PAST_STREET := 0.4

var available: bool = false
var places: Dictionary = {}
var helipads: Array = []
## Every road out of the playable area, where the police have closed it.
var exits: Array = []
## The rectangle everything built covers, in x and z, and the part that can be played in.
var rect: Rect2 = Rect2()
var play_rect: Rect2 = Rect2()
## Corners of the edge of the playable map, as [x, z] pairs, and how far outside it the
## unseen wall that nobody gets past stands: behind every closure.
var boundary: Array = []
var wall_out: float = 4.0
## The kinds of ground by name, in the order the tiles number them, what each is drawn
## in, and what each is to drive or walk on.
var kinds: PackedStringArray = PackedStringArray()
var kind_colours: PackedColorArray = PackedColorArray()
var paint_colours: PackedColorArray = PackedColorArray()
var surfaces: PackedStringArray = PackedStringArray()
var river_level: float = 1.0
## The tiles there are: Vector2i(east, north) -> true where the tile can be played in.
var tiles: Dictionary = {}
## The British National Grid easting and northing of the world's origin.
var origin: Vector2 = Vector2(529490.0, 180980.0)

# The road network, as roads.bin has it (tools/map/netfile.py says what each is).
var node_pos: PackedVector3Array = PackedVector3Array()
var node_info: PackedByteArray = PackedByteArray()
var edge_ab: PackedInt32Array = PackedInt32Array()
var edge_info: PackedInt32Array = PackedInt32Array()
var edge_width: PackedFloat32Array = PackedFloat32Array()
var edge_len: PackedFloat32Array = PackedFloat32Array()
var edge_pt: PackedInt32Array = PackedInt32Array()
var pts: PackedVector3Array = PackedVector3Array()
var link_at: PackedInt32Array = PackedInt32Array()
var link_edge: PackedInt32Array = PackedInt32Array()
var names: PackedStringArray = PackedStringArray()
var classes: PackedStringArray = PackedStringArray()

var _seg_pt: PackedInt32Array = PackedInt32Array()
var _seg_edge: PackedInt32Array = PackedInt32Array()
var _grid_at: PackedInt32Array = PackedInt32Array()
var _grid_seg: PackedInt32Array = PackedInt32Array()
var _grid_cell: float = 24.0
var _grid_origin: Vector2 = Vector2.ZERO
var _grid_size: Vector2i = Vector2i.ZERO
var _tile_at: PackedInt32Array = PackedInt32Array()
var _tile_edge: PackedInt32Array = PackedInt32Array()
var _tile_first: Vector2i = Vector2i.ZERO
var _tile_count: Vector2i = Vector2i.ZERO
var _exits_by_tile: Dictionary = {}
var _shift: Dictionary = {}


static func has_map() -> bool:
	return FileAccess.file_exists(DIR + "map.json") and FileAccess.file_exists(DIR + "roads.bin")


func load_map() -> bool:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DIR + "map.json"))
	var roads: RefCounted = TileFile.open(DIR + "roads.bin")
	if not parsed is Dictionary or roads == null:
		return false
	var doc: Dictionary = parsed
	places = doc.get("places", {})
	helipads = doc.get("helipads", [])
	exits = doc.get("exits", [])
	boundary = doc.get("boundary", [])
	wall_out = float(doc.get("wall_out_m", 4.0))
	rect = _rect_of(doc.get("rect", {}))
	play_rect = _rect_of(doc.get("play_rect", {}))
	var at: Array = doc.get("origin_bng", [origin.x, origin.y])
	origin = Vector2(float(at[0]), float(at[1]))
	river_level = float(doc.get("river_level_m", 1.0))
	kinds = PackedStringArray(doc.get("kinds", []))
	kind_colours = _colours(doc.get("kind_colours", []))
	paint_colours = _colours(doc.get("paint_colours", []))
	surfaces = PackedStringArray(doc.get("surfaces", []))
	_shift = doc.get("shift", {})
	tiles.clear()
	for row: Array in doc.get("tiles", []):
		tiles[Vector2i(int(row[0]), int(row[1]))] = int(row[2]) == 1
	_exits_by_tile.clear()
	for exit: Dictionary in exits:
		var key: Vector2i = tile_of(float(exit["x"]), float(exit["z"]))
		if not _exits_by_tile.has(key):
			_exits_by_tile[key] = []
		(_exits_by_tile[key] as Array).append(exit)

	node_pos = roads.call(&"points", "node_pos")
	node_info = roads.call(&"bytes", "node_info")
	edge_ab = roads.call(&"ints", "edge_ab")
	edge_info = roads.call(&"ints", "edge_info")
	edge_width = roads.call(&"floats", "edge_width")
	edge_len = roads.call(&"floats", "edge_len")
	edge_pt = roads.call(&"ints", "edge_pt")
	pts = roads.call(&"points", "pts")
	link_at = roads.call(&"ints", "link_at")
	link_edge = roads.call(&"ints", "link_edge")
	names = PackedStringArray(roads.call(&"json", "names"))
	classes = PackedStringArray(roads.call(&"json", "classes"))
	_seg_pt = roads.call(&"ints", "seg_pt")
	_seg_edge = roads.call(&"ints", "seg_edge")
	_grid_at = roads.call(&"ints", "grid_at")
	_grid_seg = roads.call(&"ints", "grid_seg")
	_tile_at = roads.call(&"ints", "tile_at")
	_tile_edge = roads.call(&"ints", "tile_edge")
	var about: Dictionary = roads.get(&"about")
	_grid_cell = float(about.get("cell", 24.0))
	_grid_origin = Vector2(float(about.get("gx0", 0.0)), float(about.get("gz0", 0.0)))
	_grid_size = Vector2i(int(about.get("nx", 0)), int(about.get("nz", 0)))
	_tile_first = Vector2i(int(about.get("ti0", 0)), int(about.get("tj0", 0)))
	_tile_count = Vector2i(int(about.get("tnx", 0)), int(about.get("tnz", 0)))
	available = true
	return true


# --- Tiles ---------------------------------------------------------------------------------

## The tile a spot is in, whether or not there is one there.
func tile_of(x: float, z: float) -> Vector2i:
	return Vector2i(floori((x + origin.x) / TILE), floori((-z + origin.y) / TILE))


## The square of ground a tile covers, in x and z.
func tile_rect(key: Vector2i) -> Rect2:
	return Rect2(float(key.x) * TILE - origin.x, origin.y - float(key.y + 1) * TILE, TILE, TILE)


static func tile_path(key: Vector2i) -> String:
	return "%s%d_%d.tile" % [TILE_DIR, key.x, key.y]


## What a tile's file says is in it besides its shape: "parking" slots, "exits" and the
## "labels" of its streets. Read from the file there and then, so not for every frame.
func tile_facts(key: Vector2i) -> Dictionary:
	if not tiles.has(key):
		return {}
	var file: RefCounted = TileFile.open(tile_path(key))
	if file == null:
		return {}
	var data: Variant = file.call(&"json", "data")
	return data if data is Dictionary else {}


## The roads out that lie in one tile.
func exits_in(key: Vector2i) -> Array:
	return _exits_by_tile.get(key, [])


## From where to where a closure's tape runs, in metres from the middle of its road, to the
## right for someone looking out of the map (x: from, y: to). Its street's width from wall
## to wall and a little more, unless the map build cut it short at a street that is still
## open or made it meet the next tape.
static func closure_span(exit: Dictionary) -> Vector2:
	var said: Variant = exit.get("tape")
	if said is Array and (said as Array).size() == 2:
		return Vector2(float(said[0]), float(said[1]))
	var half: float = maxf(float(exit.get("street_width", exit.get("width", 6.0))), 3.0) * 0.5 + TAPE_PAST_STREET
	return Vector2(-half, half)


## The edges of the network that cross a tile.
func edges_in(key: Vector2i) -> PackedInt32Array:
	var at: Vector2i = key - _tile_first
	if at.x < 0 or at.y < 0 or at.x >= _tile_count.x or at.y >= _tile_count.y:
		return PackedInt32Array()
	var number: int = at.y * _tile_count.x + at.x
	return _tile_edge.slice(_tile_at[number], _tile_at[number + 1])


# --- Places --------------------------------------------------------------------------------

## Where to put a vehicle so that it stands at a named place facing along the street.
func place_transform(place_name: String) -> Transform3D:
	var place: Dictionary = places.get(place_name, {})
	if place.is_empty():
		return Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0))
	return spot_transform(place)


## A transform from any record with x, y, z and heading_deg (clockwise from north).
static func spot_transform(spot: Dictionary) -> Transform3D:
	var heading: float = deg_to_rad(float(spot.get("heading_deg", 0.0)))
	return Transform3D(Basis(Vector3.UP, -heading), Vector3(float(spot["x"]), float(spot.get("y", 0.0)), float(spot["z"])))


## How far the build moved the streets at a spot to make them sit on the height survey.
## A spot picked by eye on the map as first drawn has to move with them.
func shift_at(at: Vector3) -> Vector3:
	var cols: int = int(_shift.get("cols", 0))
	var rows: int = int(_shift.get("rows", 0))
	if cols < 1 or rows < 1:
		return Vector3.ZERO
	var step: float = float(_shift["step"])
	# The field is given at the middle of each square, row by row from the south.
	var fx: float = clampf((at.x - float(_shift["x0"])) / step - 0.5, 0.0, float(cols - 1))
	var fn: float = clampf((-at.z - float(_shift["n0"])) / step - 0.5, 0.0, float(rows - 1))
	var i: int = mini(floori(fx), maxi(cols - 2, 0))
	var j: int = mini(floori(fn), maxi(rows - 2, 0))
	var i1: int = mini(i + 1, cols - 1)
	var j1: int = mini(j + 1, rows - 1)
	var tx: float = fx - float(i)
	var tn: float = fn - float(j)
	var east: Array = _shift["east"]
	var north: Array = _shift["north"]
	var dx: float = lerpf(lerpf(float(east[j * cols + i]), float(east[j * cols + i1]), tx), lerpf(float(east[j1 * cols + i]), float(east[j1 * cols + i1]), tx), tn)
	var dn: float = lerpf(lerpf(float(north[j * cols + i]), float(north[j * cols + i1]), tx), lerpf(float(north[j1 * cols + i]), float(north[j1 * cols + i1]), tx), tn)
	# East is +x; north is -z.
	return Vector3(dx, 0.0, -dn)


# --- The ground ----------------------------------------------------------------------------

## How high the ground is under a spot: the road, the pavement or the grass, whatever
## roof, awning or bridge hangs over it. NAN where there is no ground. Ask in a physics
## frame, once that part of the map has been in the world for a frame or two.
static func ground_under(space: PhysicsDirectSpaceState3D, at: Vector3) -> float:
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
	ray.collision_mask = 1
	ray.from = Vector3(at.x, 400.0, at.z)
	ray.to = Vector3(at.x, -100.0, at.z)
	var not_ground: Array[RID] = []
	for attempt: int in 12:
		ray.exclude = not_ground
		var hit: Dictionary = space.intersect_ray(ray)
		if hit.is_empty():
			return NAN
		# Buildings, and the solid things stood about the map, all say "building".
		if str((hit["collider"] as Object).get_meta(&"surface", "")) != "building":
			return (hit["position"] as Vector3).y
		not_ground.append(hit["rid"])
	return NAN


## The ground nearest to a height: what something at `at` stands on when a bridge may be
## over it or under it. NAN where there is none within `reach` below or `above` over it.
static func ground_near(space: PhysicsDirectSpaceState3D, at: Vector3, above: float = 1.5, reach: float = 6.0) -> float:
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
	ray.collision_mask = 1
	ray.from = Vector3(at.x, at.y + above, at.z)
	ray.to = Vector3(at.x, at.y - reach, at.z)
	var not_ground: Array[RID] = []
	for attempt: int in 6:
		ray.exclude = not_ground
		var hit: Dictionary = space.intersect_ray(ray)
		if hit.is_empty():
			return NAN
		if str((hit["collider"] as Object).get_meta(&"surface", "")) != "building":
			return (hit["position"] as Vector3).y
		not_ground.append(hit["rid"])
	return NAN


## Where something on four wheels has to be to stand on the ground under them: the same
## spot, turned the same way, leaning as the ground leans. `wheels` are its own points
## front left, front right, rear left, rear right; only where they are across and along
## counts. The ground is looked for near the height it is at now, so that on a bridge it
## stands on the bridge. Comes back unchanged where there is no ground under one of them.
static func stand_on_ground(space: PhysicsDirectSpaceState3D, xform: Transform3D, wheels: Array[Vector3]) -> Transform3D:
	var feet: Array[Vector3] = []
	for wheel: Vector3 in wheels:
		var at: Vector3 = xform * Vector3(wheel.x, 0.0, wheel.z)
		var y: float = ground_near(space, at, 2.0, 8.0)
		if is_nan(y):
			return xform
		feet.append(Vector3(at.x, y, at.z))
	var centre: Vector3 = (feet[0] + feet[1] + feet[2] + feet[3]) * 0.25
	var back: Vector3 = ((feet[2] + feet[3]) - (feet[0] + feet[1])).normalized()
	var right: Vector3 = ((feet[1] + feet[3]) - (feet[0] + feet[2])).normalized()
	var up: Vector3 = back.cross(right).normalized()
	if up.y < 0.95:
		# Steeper than any street: something is wrong under it, so it stays level.
		return Transform3D(xform.basis, Vector3(xform.origin.x, centre.y, xform.origin.z))
	right = up.cross(back).normalized()
	return Transform3D(Basis(right, up, back), Vector3(xform.origin.x, centre.y, xform.origin.z))


# --- Streets -------------------------------------------------------------------------------

func edge_count() -> int:
	return edge_len.size()


func edge_kind(edge: int) -> int:
	return edge_info[edge * 4]


func edge_one_way(edge: int) -> bool:
	return edge_info[edge * 4 + 1] == 1


func edge_class(edge: int) -> String:
	return classes[edge_info[edge * 4 + 2]]


func edge_name(edge: int) -> String:
	var number: int = edge_info[edge * 4 + 3]
	return names[number] if number >= 0 else ""


## The points of an edge, from its first end to its second.
func edge_points(edge: int) -> PackedVector3Array:
	return pts.slice(edge_pt[edge], edge_pt[edge + 1])


## The named street `at` is on, or the nearest one within reach, or {} when there is none.
## Roads win over footways when both are close, because that is where a vehicle is more
## likely to be, and a street at the height asked about wins over one on a bridge above it
## or in the street below. Where two streets meet, a spot is on the carriageway of both:
## it is said to be on the one whose middle is nearer. `staying` is the street the asker
## was last told: for as long as the spot is still on that street's carriageway it stays
## the answer, so that a car passing the mouth of a side street is not said to be in it.
func street_at(at: Vector3, reach: float = 14.0, staying: String = "") -> Dictionary:
	if _grid_size.x <= 0:
		return {}
	var staying_number: int = names.find(staying) if not staying.is_empty() else -1
	var p: Vector2 = Vector2(at.x, at.z)
	var cx: int = floori((p.x - _grid_origin.x) / _grid_cell)
	var cz: int = floori((p.y - _grid_origin.y) / _grid_cell)
	var best: int = -1
	var best_score: float = INF
	var best_distance: float = INF
	for row: int in range(maxi(cz - 1, 0), mini(cz + 2, _grid_size.y)):
		for col: int in range(maxi(cx - 1, 0), mini(cx + 2, _grid_size.x)):
			var cell: int = row * _grid_size.x + col
			for k: int in range(_grid_at[cell], _grid_at[cell + 1]):
				var seg: int = _grid_seg[k]
				var a: Vector3 = pts[_seg_pt[seg]]
				var b: Vector3 = pts[_seg_pt[seg] + 1]
				var ab: Vector2 = Vector2(b.x - a.x, b.z - a.z)
				var span: float = ab.length_squared()
				var t: float = clampf((p - Vector2(a.x, a.z)).dot(ab) / span, 0.0, 1.0) if span > 1.0e-9 else 0.0
				var d: float = p.distance_to(Vector2(a.x, a.z) + ab * t)
				var edge: int = _seg_edge[seg]
				var outside: float = maxf(d - edge_width[edge] * 0.5, 0.0)
				if outside > reach:
					continue
				var score: float = outside + (0.0 if edge_info[edge * 4] == KIND_ROAD else 3.0) + d * 0.02
				if staying_number >= 0 and outside <= 0.0 and edge_info[edge * 4 + 3] == staying_number:
					score -= 1.0
				# Another level: on the bridge when asked about the street under it.
				score += maxf(absf(lerpf(a.y, b.y, t) - at.y) - 2.5, 0.0) * 4.0
				if score < best_score:
					best_score = score
					best_distance = d
					best = edge
	if best < 0:
		return {}
	return {"name": edge_name(best), "edge": best, "distance": best_distance, "kind": KIND_NAMES[edge_info[best * 4]]}


static func _rect_of(r: Dictionary) -> Rect2:
	if r.is_empty():
		return Rect2()
	return Rect2(float(r["xmin"]), float(r["zmin"]), float(r["xmax"]) - float(r["xmin"]), float(r["zmax"]) - float(r["zmin"]))


static func _colours(rows: Array) -> PackedColorArray:
	var out: PackedColorArray = PackedColorArray()
	for row: Array in rows:
		out.append(Color(float(row[0]), float(row[1]), float(row[2])))
	return out
