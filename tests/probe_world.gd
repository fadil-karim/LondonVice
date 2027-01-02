extends Node
## Builds the world without a player and measures what stands in it: parked vehicles on the
## ground under their wheels and at rest with no two in one place, every road out taped
## off with its posts on the ground and its patrol car on its wheels, the targets of the
## Soho range standing in their street, the start on the road it is meant to be on, and
## every named place on a road.
##
## The map is far bigger than what is in the world at one time, so the probe goes round it:
## the start first, then every tile along the edge, then each named place. Everything is
## judged against the ground found under it, never against a height, so the same check
## holds on flat ground, on a hill and on a bridge.
##
##   godot --headless --path . --fixed-fps 120 res://tests/probe_world.tscn

const World := preload("res://src/world/world.gd")
const MapData := preload("res://src/world/map_data.gd")
const BodyKit := preload("res://src/vehicles/body_kit.gd")
const FiringRange := preload("res://src/world/firing_range.gd")
const Cordon := preload("res://src/world/cordon.gd")

## How far a wheel may be from the ground: clear of it, and sunk into it.
const PARKED_CLEAR := 0.03
const PARKED_SUNK := 0.03
## A patrol car is one rigid shape across a road that may fall two ways at once, with a
## kerb under one end as often as not, so its wheels cannot all touch.
const PATROL_CLEAR := 0.06
const PATROL_SUNK := 0.06
const POST_CLEAR := 0.02
## Two parked vehicles with their middles nearer than this are in one another.
const PARKED_APART := 1.6
## A named place may be this far above or below the road found at it.
const PLACE_OFF := 0.25

var _world: Node3D = null
var _map: RefCounted = null
var _space: PhysicsDirectSpaceState3D = null
var _wrong: PackedStringArray = PackedStringArray()

# What has been measured so far, over every visit. Each thing is counted once however
# many visits it is in the world for.
var _parked_seen: Dictionary = {}
var _parked_awake: int = 0
var _parked_fastest: float = 0.0
var _parked_gaps: Vector2 = Vector2.ZERO
var _parked_steepest: float = 1.0
var _lines_seen: Dictionary = {}
var _exits_done: Dictionary = {}
var _car_spots: Array[Vector3] = []
var _cars_seen: Dictionary = {}
var _patrol_gaps: Vector2 = Vector2.ZERO
var _patrol_steepest: float = 1.0
var _patrol_nearest: float = INF
var _post_count: int = 0
var _post_gaps: Vector2 = Vector2.ZERO
var _tape_heights: Vector2 = Vector2(INF, -INF)


func _ready() -> void:
	_world = World.new()
	add_child(_world)
	_world.call(&"build", false)
	_map = _world.get(&"map")
	if not bool(_map.get(&"available")):
		print("WORLD FAILED: the map is not built")
		get_tree().quit(1)
		return
	var range_node: Node3D = FiringRange.new()
	add_child(range_node)
	range_node.call(&"build_in_soho", _map)
	for i: int in 240:
		await get_tree().physics_frame
	_space = _world.get_world_3d().direct_space_state

	# The start: the streets round it full, the range, and the start itself.
	var before: int = _parked_seen.size()
	_measure_parked()
	var at_start: int = _parked_seen.size() - before
	if at_start < 150:
		_fail("only %d parked vehicles round the start" % at_start)
	if _parked_awake > 0:
		_fail("%d parked vehicles round the start still awake after 2 s" % _parked_awake)

	var targets: Array = range_node.get(&"targets")
	var point: Transform3D = range_node.get(&"firing_point")
	var range_street: String = str((_map.call(&"street_at", point.origin) as Dictionary).get("name", ""))
	var target_gaps: Vector2 = Vector2.ZERO
	var astray: int = 0
	for target: Node3D in targets:
		var floor_y: float = MapData.ground_near(_space, target.global_position)
		if is_nan(floor_y):
			_fail("a target at %s has no ground under it" % _where(target.global_position))
			continue
		var gap: float = target.global_position.y - floor_y
		target_gaps = Vector2(minf(target_gaps.x, gap), maxf(target_gaps.y, gap))
		if absf(gap) > 0.02:
			_fail("a target at %s is %.0f cm off the ground" % [_where(target.global_position), gap * 100.0])
		if str((_map.call(&"street_at", target.global_position) as Dictionary).get("name", "")) != "Argyll Street":
			astray += 1
	if targets.size() != 8:
		_fail("the Soho range has %d targets, not 8" % targets.size())
	if range_street != "Argyll Street" or astray > 0:
		_fail("the Soho range is not in Argyll Street: firing point in '%s', %d targets elsewhere" % [range_street, astray])
	print("range: ", targets.size(), " targets, firing point in ", range_street, " at ", point.origin.snappedf(0.01), ", targets from ", _cm(target_gaps.x), " to ", _cm(target_gaps.y), " cm off the ground")

	var spawn: Vector3 = (_world.call(&"spawn_transform") as Transform3D).origin
	var street: Dictionary = _map.call(&"street_at", spawn)
	var spawn_floor: float = MapData.ground_near(_space, spawn)
	if str(street.get("name", "")) != "Oxford Street":
		_fail("the start is in '%s', not Oxford Street" % str(street.get("name", "")))
	if is_nan(spawn_floor) or spawn.y - spawn_floor < 0.05 or spawn.y - spawn_floor > 0.6:
		_fail("the start is %s m above the ground" % ("nowhere" if is_nan(spawn_floor) else str(snappedf(spawn.y - spawn_floor, 0.01))))
	print("start: ", street.get("name", "?"), ", ", snappedf(spawn.y - spawn_floor, 0.01), " m above the road; streets moved there by ", (_map.call(&"shift_at", spawn) as Vector3).snappedf(0.01))

	# Round the edge: every tile a road leaves the map in. A visit has the tiles next to
	# it in the world too, so every third one along the edge is enough.
	var exits: Array = _map.get(&"exits")
	var to_visit: Dictionary = {}
	for exit: Dictionary in exits:
		to_visit[_map.call(&"tile_of", float(exit["x"]), float(exit["z"]))] = true
	var edge_tiles: Array = to_visit.keys()
	edge_tiles.sort()
	var visits: int = 0
	for key: Vector2i in edge_tiles:
		if not to_visit.has(key):
			continue
		var rect: Rect2 = _map.call(&"tile_rect", key)
		await _visit(Vector3(rect.get_center().x, 0.0, rect.get_center().y))
		visits += 1
		for dx: int in range(-1, 2):
			for dz: int in range(-1, 2):
				to_visit.erase(key + Vector2i(dx, dz))
		_measure_parked()
		_measure_cordon()
	# A closure can reach over the edge of its tile, and a visit only has the tiles next
	# to its own in full. What was left unmeasured for that gets a visit of its own tile.
	var with_car: int = 0
	var own_visits: int = 0
	for exit: Dictionary in exits:
		if int(exit.get("car", 0)) == 1:
			with_car += 1
	for exit: Dictionary in exits:
		if _lines_seen.size() == exits.size() and _cars_seen.size() == with_car:
			break
		var middle: Vector3 = Vector3(float(exit["x"]), float(exit["y"]), float(exit["z"]))
		var car_done: bool = int(exit.get("car", 0)) != 1
		var car_spot: Vector3 = middle - Vector3(float(exit["dir_x"]), 0.0, float(exit["dir_z"])) * Cordon.CAR_SETBACK
		for spot: Vector3 in _car_spots:
			if Vector2(spot.x - car_spot.x, spot.z - car_spot.z).length() < 1.5:
				car_done = true
		if _exits_done.has(_key(middle)) and car_done:
			continue
		var rect: Rect2 = _map.call(&"tile_rect", _map.call(&"tile_of", middle.x, middle.z))
		await _visit(Vector3(rect.get_center().x, 0.0, rect.get_center().y))
		own_visits += 1
		_measure_parked()
		_measure_cordon()
	if exits.is_empty() or _lines_seen.size() != exits.size():
		_fail("%d roads out but %d of them taped off" % [exits.size(), _lines_seen.size()])
	if _cars_seen.size() != with_car:
		_fail("%d patrol cars stand at the edge, and the map has %d" % [_cars_seen.size(), with_car])
	if _cars_seen.size() < 20:
		_fail("only %d patrol cars" % _cars_seen.size())
	print("cordon: ", exits.size(), " roads out, ", _lines_seen.size(), " taped off in ", visits, " visits to the edge and ", own_visits, " more for closures that reach over two tiles, ", _post_count, " posts from ", _cm(_post_gaps.x), " to ", _cm(_post_gaps.y), " cm off the ground, tape ", snappedf(_tape_heights.x, 0.01), " to ", snappedf(_tape_heights.y, 0.01), " m above the road")
	print("patrol cars: ", _cars_seen.size(), ", wheels from ", _cm(_patrol_gaps.x), " to ", _cm(_patrol_gaps.y), " cm off the ground, steepest lean ", snappedf(rad_to_deg(acos(clampf(_patrol_steepest, -1.0, 1.0))), 0.1), " deg, nearest two ", snappedf(_patrol_nearest, 0.1), " m apart")

	# Each named place: on a road, at the height the map gives it. On a bridge that is the
	# bridge, not the river under it.
	var places: Dictionary = _map.get(&"places")
	var names: Array = places.keys()
	names.sort()
	var place_gaps: Vector2 = Vector2.ZERO
	var called_otherwise: PackedStringArray = PackedStringArray()
	for place_name: String in names:
		var spot: Vector3 = (_map.call(&"place_transform", place_name) as Transform3D).origin
		await _visit(spot)
		_measure_parked()
		var floor_y: float = MapData.ground_near(_space, spot)
		if is_nan(floor_y):
			_fail("the place %s at %s has no ground under it" % [place_name, _where(spot)])
			continue
		place_gaps = Vector2(minf(place_gaps.x, spot.y - floor_y), maxf(place_gaps.y, spot.y - floor_y))
		if absf(spot.y - floor_y) > PLACE_OFF:
			_fail("the place %s at %s is %.2f m off the road under it" % [place_name, _where(spot), spot.y - floor_y])
		# On the carriageway of the street it names. Where two streets meet it is on both,
		# and which of them it is called at first sight is only said, not judged.
		var wanted: String = str((places[place_name] as Dictionary).get("street", ""))
		var found: String = str((_map.call(&"street_at", spot, 14.0, wanted) as Dictionary).get("name", ""))
		if wanted != "" and found != wanted:
			_fail("the place %s is in '%s', not %s" % [place_name, found, wanted])
		var at_first: String = str((_map.call(&"street_at", spot) as Dictionary).get("name", ""))
		if wanted != "" and at_first != wanted:
			called_otherwise.append("%s (%s)" % [place_name, at_first])
	print("places: ", names.size(), ", from ", _cm(place_gaps.x), " to ", _cm(place_gaps.y), " cm off the road under them; called by the other street's name where two meet: ", "none" if called_otherwise.is_empty() else ", ".join(called_otherwise))
	if _parked_fastest > 0.01:
		_fail("a parked vehicle is moving at %.3f m/s" % _parked_fastest)
	print("parked: ", _parked_seen.size(), " measured (", at_start, " round the start), awake: ", _parked_awake, ", fastest: ", snappedf(_parked_fastest, 0.001), " m/s, wheels from ", _cm(_parked_gaps.x), " to ", _cm(_parked_gaps.y), " cm off the ground, steepest lean ", snappedf(rad_to_deg(acos(clampf(_parked_steepest, -1.0, 1.0))), 0.1), " deg")
	var tiles: Node3D = _world.get(&"ground")
	print("map: ", int(tiles.get(&"tiles_read")), " tiles read in all, ", (_map.get(&"tiles") as Dictionary).size(), " in the map")

	if _wrong.is_empty():
		print("WORLD OK")
	else:
		for i: int in mini(_wrong.size(), 25):
			print("  wrong: ", _wrong[i])
		if _wrong.size() > 25:
			print("  ... and ", _wrong.size() - 25, " more")
		print("WORLD FAILED: ", _wrong.size(), " thing(s) wrong")
	get_tree().quit(0 if _wrong.is_empty() else 1)


## Has the map round a spot in the world with everything stood in it.
func _visit(at: Vector3) -> void:
	_world.call(&"settle_at", at)
	_world.call(&"tidy")
	(_world.get(&"parked") as Node).call(&"finish")
	for i: int in 8:
		await get_tree().physics_frame
	_space = _world.get_world_3d().direct_space_state


## Every parked vehicle in the world now that has not been measured yet: asleep, still, on
## its wheels, and not in another one.
func _measure_parked() -> void:
	var bodies: Array[RigidBody3D] = (_world.get(&"parked") as Node).call(&"standing")
	var tiles: Node3D = _world.get(&"ground")
	var cells: Dictionary = {}
	for rigid: RigidBody3D in bodies:
		var at: Vector3 = rigid.global_position
		var cell: Vector2i = Vector2i(floori(at.x / 2.0), floori(at.z / 2.0))
		for dx: int in range(-1, 2):
			for dz: int in range(-1, 2):
				for other: Vector3 in cells.get(cell + Vector2i(dx, dz), []):
					if other.distance_to(at) < PARKED_APART and not _parked_seen.has(_key(at)):
						_fail("two parked vehicles %.1f m apart at %s" % [other.distance_to(at), _where(at)])
		if not cells.has(cell):
			cells[cell] = []
		(cells[cell] as Array).append(at)
		if _parked_seen.has(_key(at)):
			continue
		# One at the edge of what is in the world, with a wheel over a part of the map
		# that is not: it is measured on the visit that has both parts.
		var wheels: Array[Vector3] = BodyKit.wheel_positions(str(rigid.get_meta(&"shape", "hatch")))
		var all_there: bool = true
		for wheel: Vector3 in wheels:
			if not bool(tiles.call(&"is_solid_at", rigid.global_transform * wheel)):
				all_there = false
		if not all_there:
			continue
		_parked_seen[_key(at)] = true
		if not rigid.sleeping:
			_parked_awake += 1
		_parked_fastest = maxf(_parked_fastest, rigid.linear_velocity.length())
		_parked_steepest = minf(_parked_steepest, rigid.global_transform.basis.y.y)
		var gaps: Vector2 = _gaps(rigid.global_transform, wheels)
		if is_nan(gaps.x):
			_fail("a parked vehicle at %s has no ground under it" % _where(at))
			continue
		if gaps.x < -PARKED_SUNK or gaps.y > PARKED_CLEAR:
			_fail("a parked vehicle at %s has a wheel %s" % [_where(at), _gap_words(gaps)])
		_parked_gaps = Vector2(minf(_parked_gaps.x, gaps.x), maxf(_parked_gaps.y, gaps.y))


## Every closed road and patrol car in the world now that has not been measured yet.
func _measure_cordon() -> void:
	var cordon: Node3D = _world.get(&"cordon")
	var tiles: Node3D = _world.get(&"ground")
	var wheels: Array[Vector3] = BodyKit.wheel_positions("estate")
	var cars: Array = cordon.call(&"cars")
	for i: int in cars.size():
		var car: StaticBody3D = cars[i]
		for j: int in range(i + 1, cars.size()):
			var apart: float = car.global_position.distance_to((cars[j] as Node3D).global_position)
			_patrol_nearest = minf(_patrol_nearest, apart)
			if apart < 5.0 and not _cars_seen.has(_key(car.global_position)):
				_fail("two patrol cars %.1f m apart at %s" % [apart, _where(car.global_position)])
		if _cars_seen.has(_key(car.global_position)):
			continue
		# One with a wheel over a part of the map that is not in the world yet is measured
		# on the visit that has both parts: the game stands it when the second arrives.
		var all_there: bool = true
		for wheel: Vector3 in wheels:
			if not bool(tiles.call(&"is_solid_at", car.global_transform * wheel)):
				all_there = false
		if not all_there:
			continue
		_cars_seen[_key(car.global_position)] = true
		_car_spots.append(car.global_position)
		var gaps: Vector2 = _gaps(car.global_transform, wheels)
		if is_nan(gaps.x):
			_fail("a patrol car at %s has no ground under it" % _where(car.global_position))
			continue
		if gaps.x < -PATROL_SUNK or gaps.y > PATROL_CLEAR:
			_fail("a patrol car at %s has a wheel %s" % [_where(car.global_position), _gap_words(gaps)])
		_patrol_gaps = Vector2(minf(_patrol_gaps.x, gaps.x), maxf(_patrol_gaps.y, gaps.y))
		_patrol_steepest = minf(_patrol_steepest, car.global_transform.basis.y.y)
	for line: Dictionary in cordon.call(&"lines"):
		var middle: Vector3 = line["at"]
		if _lines_seen.has(_key(middle)):
			continue
		var ends_there: bool = true
		for post: MeshInstance3D in line["posts"]:
			if not bool(tiles.call(&"is_solid_at", post.global_position)):
				ends_there = false
		if not ends_there:
			continue
		_lines_seen[_key(middle)] = true
		_exits_done[_key(middle)] = true
		if not bool(line["stood"]):
			_fail("the tape at %s was never stood on the ground, though all of it is there" % _where(middle))
		for post: MeshInstance3D in line["posts"]:
			_post_count += 1
			var foot: Vector3 = post.global_position - Vector3(0.0, (post.mesh as CylinderMesh).height * 0.5, 0.0)
			var floor_y: float = MapData.ground_near(_space, foot, 2.0, 8.0)
			if is_nan(floor_y):
				continue
			_post_gaps = Vector2(minf(_post_gaps.x, foot.y - floor_y), maxf(_post_gaps.y, foot.y - floor_y))
			if foot.y - floor_y > POST_CLEAR:
				_fail("a tape post at %s stands %.0f cm clear of the ground" % [_where(foot), (foot.y - floor_y) * 100.0])
		# How high the tape is above its road: over the middle of the road, or as near that
		# as the tape comes where it has been cut short or run on to one side.
		var tape: MeshInstance3D = line["tape"]
		var from: float = line["from"]
		var to: float = line["to"]
		var over: Vector3 = tape.global_position + tape.global_basis.x * (clampf(0.0, from, to) - (from + to) * 0.5)
		var under: float = MapData.ground_near(_space, over, 0.5, 6.0)
		if not is_nan(under):
			var height: float = over.y - under
			_tape_heights = Vector2(minf(_tape_heights.x, height), maxf(_tape_heights.y, height))
			if height < 0.75 or height > 1.25:
				_fail("the tape at %s is %.2f m above the road" % [_where(over), height])


## How far the lowest and the highest of something's corners are from the ground under
## them: below zero is sunk in, above is clear of it. NAN where there is no ground. The
## ground is looked for near the thing's own height, so under a bridge it is the street
## and on one it is the bridge.
func _gaps(xform: Transform3D, corners: Array[Vector3]) -> Vector2:
	var low: float = INF
	var high: float = -INF
	for corner: Vector3 in corners:
		var at: Vector3 = xform * Vector3(corner.x, 0.0, corner.z)
		var floor_y: float = MapData.ground_near(_space, at)
		if is_nan(floor_y):
			return Vector2(NAN, NAN)
		low = minf(low, at.y - floor_y)
		high = maxf(high, at.y - floor_y)
	return Vector2(low, high)


static func _key(at: Vector3) -> Vector3i:
	return Vector3i(roundi(at.x * 10.0), roundi(at.y), roundi(at.z * 10.0))


func _gap_words(gaps: Vector2) -> String:
	return "%.1f cm into the ground and another %.1f cm clear of it" % [maxf(-gaps.x, 0.0) * 100.0, maxf(gaps.y, 0.0) * 100.0]


func _where(at: Vector3) -> String:
	return "%s (%s)" % [str(at.snappedf(0.1)), str((_map.call(&"street_at", at) as Dictionary).get("name", "no street"))]


func _cm(metres: float) -> float:
	return snappedf(metres * 100.0, 0.1)


func _fail(what: String) -> void:
	_wrong.append(what)
