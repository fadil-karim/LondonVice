extends RefCounted
## The facts about the map that the game needs at run time: named places, exits, parking
## slots, the road network and the flat drawing used for the corner map.
##
## All of it is read from the JSON files the map build writes next to the baked scene in
## res://map_data/built/. Positions are in world metres: x east, y up, z south.

const DIR := "res://map_data/built/"
const SCENE := DIR + "soho.scn"
const CELL := 24.0

var available: bool = false
var places: Dictionary = {}
var exits: Array = []
var parking: Array = []
var helipads: Array = []
var edges: Array = []
var nodes: Array = []
var atlas: Dictionary = {}
## The rectangle the map covers, in x and z.
var rect: Rect2 = Rect2(-530.0, -500.0, 1060.0, 1000.0)
## Corners of the playable area, as [x, z] pairs.
var boundary: Array = []
## How far the build moved the streets to make them sit on the height survey: nothing
## without one. A spot picked by eye on the map as first drawn has to move with them.
var shift: Vector3 = Vector3.ZERO

var _seg_a: PackedVector2Array = PackedVector2Array()
var _seg_b: PackedVector2Array = PackedVector2Array()
var _seg_edge: PackedInt32Array = PackedInt32Array()
var _grid: Dictionary = {}


static func has_soho() -> bool:
	return ResourceLoader.exists(SCENE) and FileAccess.file_exists(DIR + "places.json")


func load_soho() -> bool:
	var places_doc: Dictionary = _read("places.json")
	var roads_doc: Dictionary = _read("roads.json")
	atlas = _read("atlas.json")
	if places_doc.is_empty() or roads_doc.is_empty():
		return false
	places = places_doc.get("places", {})
	exits = places_doc.get("exits", [])
	parking = places_doc.get("parking", [])
	helipads = places_doc.get("helipads", [])
	boundary = places_doc.get("boundary", [])
	var r: Dictionary = places_doc.get("map_rect", {})
	if not r.is_empty():
		rect = Rect2(float(r["xmin"]), float(r["zmin"]), float(r["xmax"]) - float(r["xmin"]), float(r["zmax"]) - float(r["zmin"]))
	edges = roads_doc.get("edges", [])
	nodes = roads_doc.get("nodes", [])
	var alignment: Dictionary = _read("report.json").get("alignment", {})
	if bool(alignment.get("applied", false)):
		# East is +x; north is -z.
		shift = Vector3(float(alignment.get("dx_east_m", 0.0)), 0.0, -float(alignment.get("dn_north_m", 0.0)))
	_index_streets()
	available = true
	return true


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


## How high the ground is under a spot: the road, the pavement or the grass, whatever
## roof or awning hangs over it. NAN where there is no ground. Ask in a physics frame,
## once the map has been in the world for a frame or two.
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


## Where something on four wheels has to be to stand on the ground under them: the same
## spot, turned the same way, leaning as the ground leans. `wheels` are its own points
## front left, front right, rear left, rear right; only where they are across and along
## counts. Comes back unchanged where there is no ground under one of them.
static func stand_on_ground(space: PhysicsDirectSpaceState3D, xform: Transform3D, wheels: Array[Vector3]) -> Transform3D:
	var feet: Array[Vector3] = []
	for wheel: Vector3 in wheels:
		var at: Vector3 = xform * Vector3(wheel.x, 0.0, wheel.z)
		var y: float = ground_under(space, at)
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


## The named street nearest to `at`, or {} when none is within reach. Roads win over
## footways when both are close, because that is where a vehicle is more likely to be.
func street_at(at: Vector3, reach: float = 14.0) -> Dictionary:
	var p: Vector2 = Vector2(at.x, at.z)
	var cell: Vector2i = Vector2i(floori(p.x / CELL), floori(p.y / CELL))
	var best: int = -1
	var best_score: float = INF
	var best_distance: float = INF
	for dx: int in range(-1, 2):
		for dz: int in range(-1, 2):
			var bucket: Array = _grid.get(cell + Vector2i(dx, dz), [])
			for index: int in bucket:
				var d: float = _distance_to_segment(p, _seg_a[index], _seg_b[index])
				var edge: Dictionary = edges[_seg_edge[index]]
				var half_width: float = float(edge.get("width", 6.0)) * 0.5
				var outside: float = maxf(d - half_width, 0.0)
				if outside > reach:
					continue
				var score: float = outside + (0.0 if str(edge.get("kind", "road")) == "road" else 3.0)
				if score < best_score:
					best_score = score
					best_distance = d
					best = _seg_edge[index]
	if best < 0:
		return {}
	var found: Dictionary = edges[best]
	return {"name": str(found.get("name", "")), "edge": best, "distance": best_distance, "kind": str(found.get("kind", "road"))}


func _index_streets() -> void:
	_seg_a.clear()
	_seg_b.clear()
	_seg_edge.clear()
	_grid.clear()
	for e: int in edges.size():
		var edge: Dictionary = edges[e]
		if str(edge.get("name", "")).is_empty():
			continue
		var pts: Array = edge.get("pts", [])
		for i: int in pts.size() - 1:
			var a: Vector2 = Vector2(float(pts[i][0]), float(pts[i][2]))
			var b: Vector2 = Vector2(float(pts[i + 1][0]), float(pts[i + 1][2]))
			var index: int = _seg_a.size()
			_seg_a.append(a)
			_seg_b.append(b)
			_seg_edge.append(e)
			var lo: Vector2i = Vector2i(floori(minf(a.x, b.x) / CELL), floori(minf(a.y, b.y) / CELL))
			var hi: Vector2i = Vector2i(floori(maxf(a.x, b.x) / CELL), floori(maxf(a.y, b.y) / CELL))
			for cx: int in range(lo.x, hi.x + 1):
				for cz: int in range(lo.y, hi.y + 1):
					var key: Vector2i = Vector2i(cx, cz)
					if not _grid.has(key):
						_grid[key] = []
					(_grid[key] as Array).append(index)


static func _distance_to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab: Vector2 = b - a
	var length_squared: float = ab.length_squared()
	if length_squared < 1.0e-9:
		return p.distance_to(a)
	var t: float = clampf((p - a).dot(ab) / length_squared, 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _read(file_name: String) -> Dictionary:
	var path: String = DIR + file_name
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
