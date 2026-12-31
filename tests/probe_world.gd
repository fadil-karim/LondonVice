extends Node
## Builds the Soho world without a player and measures what stands in it: parked vehicles
## and patrol cars on the ground under their wheels and at rest, no two patrol cars in
## one place, every road out taped off with its posts on the ground, the targets of the
## Soho range standing in their street, and the start on the road it is meant to be on.
##
## Everything is judged against the ground found under it, never against a height, so the
## same check holds on a flat map and on one with real ground.
##
##   godot --headless --path . --fixed-fps 120 res://tests/probe_world.tscn

const World := preload("res://src/world/world.gd")
const MapData := preload("res://src/world/map_data.gd")
const BodyKit := preload("res://src/vehicles/body_kit.gd")
const FiringRange := preload("res://src/world/firing_range.gd")

## How far a wheel may be from the ground: clear of it, and sunk into it.
const PARKED_CLEAR := 0.03
const PARKED_SUNK := 0.03
## A patrol car is one rigid shape across a road that may fall two ways at once, with a
## kerb under one end as often as not, so its wheels cannot all touch.
const PATROL_CLEAR := 0.06
const PATROL_SUNK := 0.06
const POST_CLEAR := 0.02
## Wheels of any parked shape: inside the narrowest and the shortest of them.
const PARKED_CORNERS: Array[Vector3] = [Vector3(-0.7, 0.0, -1.25), Vector3(0.7, 0.0, -1.25), Vector3(-0.7, 0.0, 1.25), Vector3(0.7, 0.0, 1.25)]

var _space: PhysicsDirectSpaceState3D = null
var _wrong: PackedStringArray = PackedStringArray()


func _ready() -> void:
	var world: Node3D = World.new()
	add_child(world)
	world.call(&"build", false)
	var map: RefCounted = world.get(&"map")
	var range_node: Node3D = FiringRange.new()
	add_child(range_node)
	range_node.call(&"build_in_soho", map)
	for i: int in 240:
		await get_tree().physics_frame
	_space = world.get_world_3d().direct_space_state

	# Parked vehicles: asleep, still, and on their wheels.
	var parked: Node3D = world.get(&"parked")
	var awake: int = 0
	var lowest: float = INF
	var highest: float = -INF
	var fastest: float = 0.0
	var parked_gaps: Vector2 = Vector2.ZERO
	for body: Node in parked.get_children():
		var rigid: RigidBody3D = body
		if not rigid.sleeping:
			awake += 1
		lowest = minf(lowest, rigid.global_position.y)
		highest = maxf(highest, rigid.global_position.y)
		fastest = maxf(fastest, rigid.linear_velocity.length())
		var gaps: Vector2 = _gaps(rigid.global_transform, PARKED_CORNERS)
		if is_nan(gaps.x):
			_fail("a parked vehicle at %s has no ground under it" % _where(rigid.global_position, map))
			continue
		if gaps.x < -PARKED_SUNK or gaps.y > PARKED_CLEAR:
			_fail("a parked vehicle at %s has a wheel %s" % [_where(rigid.global_position, map), _gap_words(gaps)])
		parked_gaps = Vector2(minf(parked_gaps.x, gaps.x), maxf(parked_gaps.y, gaps.y))
	if parked.get_child_count() < 150:
		_fail("only %d parked vehicles" % parked.get_child_count())
	if awake > 0:
		_fail("%d parked vehicles still awake after 2 s" % awake)
	if fastest > 0.01:
		_fail("a parked vehicle is moving at %.3f m/s" % fastest)
	print("parked: ", parked.get_child_count(), " awake after 2 s: ", awake, " fastest: ", snappedf(fastest, 0.001), " m/s, heights ", snappedf(lowest, 0.01), " to ", snappedf(highest, 0.01), " m, wheels from ", _cm(parked_gaps.x), " to ", _cm(parked_gaps.y), " cm off the ground")

	# The cordon: every exit closed, patrol cars on the ground and apart.
	var cordon: Node3D = world.get(&"cordon")
	var exits: Array = cordon.get(&"exits")
	var lines: Array = cordon.get(&"_lines")
	var cars: Array = cordon.get(&"_cars")
	if lines.size() != exits.size() or exits.is_empty():
		_fail("%d exits but %d of them taped off" % [exits.size(), lines.size()])
	var wheels: Array[Vector3] = BodyKit.wheel_positions("estate")
	var patrol_gaps: Vector2 = Vector2.ZERO
	var steepest: float = 1.0
	var nearest: float = INF
	for i: int in cars.size():
		var car: StaticBody3D = cars[i]
		var gaps: Vector2 = _gaps(car.global_transform, wheels)
		if is_nan(gaps.x):
			_fail("a patrol car at %s has no ground under it" % _where(car.global_position, map))
			continue
		if gaps.x < -PATROL_SUNK or gaps.y > PATROL_CLEAR:
			_fail("a patrol car at %s has a wheel %s" % [_where(car.global_position, map), _gap_words(gaps)])
		patrol_gaps = Vector2(minf(patrol_gaps.x, gaps.x), maxf(patrol_gaps.y, gaps.y))
		steepest = minf(steepest, car.global_transform.basis.y.y)
		for j: int in range(i + 1, cars.size()):
			var apart: float = car.global_position.distance_to((cars[j] as Node3D).global_position)
			nearest = minf(nearest, apart)
			if apart < 5.0:
				_fail("two patrol cars %.1f m apart at %s" % [apart, _where(car.global_position, map)])
	if cars.size() < 20:
		_fail("only %d patrol cars" % cars.size())
	var post_count: int = 0
	var post_gaps: Vector2 = Vector2.ZERO
	var tape_heights: Vector2 = Vector2(INF, -INF)
	for line: Dictionary in lines:
		for post: MeshInstance3D in line["posts"]:
			post_count += 1
			var foot: Vector3 = post.global_position - Vector3(0.0, (post.mesh as CylinderMesh).height * 0.5, 0.0)
			var floor_y: float = MapData.ground_under(_space, foot)
			if is_nan(floor_y):
				continue
			post_gaps = Vector2(minf(post_gaps.x, foot.y - floor_y), maxf(post_gaps.y, foot.y - floor_y))
			if foot.y - floor_y > POST_CLEAR:
				_fail("a tape post at %s stands %.0f cm clear of the ground" % [_where(foot, map), (foot.y - floor_y) * 100.0])
		var tape: MeshInstance3D = line["tape"]
		var under: float = MapData.ground_under(_space, tape.global_position)
		if not is_nan(under):
			var height: float = tape.global_position.y - under
			tape_heights = Vector2(minf(tape_heights.x, height), maxf(tape_heights.y, height))
			if height < 0.75 or height > 1.25:
				_fail("the tape at %s is %.2f m above the road" % [_where(tape.global_position, map), height])
	print("cordon: ", exits.size(), " exits, ", lines.size(), " taped off, ", post_count, " posts from ", _cm(post_gaps.x), " to ", _cm(post_gaps.y), " cm off the ground, tape ", snappedf(tape_heights.x, 0.01), " to ", snappedf(tape_heights.y, 0.01), " m above the road")
	print("patrol cars: ", cars.size(), ", wheels from ", _cm(patrol_gaps.x), " to ", _cm(patrol_gaps.y), " cm off the ground, steepest lean ", snappedf(rad_to_deg(acos(clampf(steepest, -1.0, 1.0))), 0.1), " deg, nearest two ", snappedf(nearest, 0.1), " m apart")

	# The Soho range: its targets in the street it was laid out in, on the ground.
	var targets: Array = range_node.get(&"targets")
	var point: Transform3D = range_node.get(&"firing_point")
	var range_street: String = str((map.call(&"street_at", point.origin) as Dictionary).get("name", ""))
	var target_gaps: Vector2 = Vector2.ZERO
	var astray: int = 0
	for target: Node3D in targets:
		var floor_y: float = MapData.ground_under(_space, target.global_position)
		if is_nan(floor_y):
			_fail("a target at %s has no ground under it" % _where(target.global_position, map))
			continue
		var gap: float = target.global_position.y - floor_y
		target_gaps = Vector2(minf(target_gaps.x, gap), maxf(target_gaps.y, gap))
		if absf(gap) > 0.02:
			_fail("a target at %s is %.0f cm off the ground" % [_where(target.global_position, map), gap * 100.0])
		if str((map.call(&"street_at", target.global_position) as Dictionary).get("name", "")) != "Argyll Street":
			astray += 1
	if targets.size() != 8:
		_fail("the Soho range has %d targets, not 8" % targets.size())
	if range_street != "Argyll Street" or astray > 0:
		_fail("the Soho range is not in Argyll Street: firing point in '%s', %d targets elsewhere" % [range_street, astray])
	print("range: ", targets.size(), " targets, firing point in ", range_street, " at ", point.origin.snappedf(0.01), ", targets from ", _cm(target_gaps.x), " to ", _cm(target_gaps.y), " cm off the ground")

	# The start.
	var spawn: Vector3 = (world.call(&"spawn_transform") as Transform3D).origin
	var street: Dictionary = map.call(&"street_at", spawn)
	var spawn_floor: float = MapData.ground_under(_space, spawn)
	if str(street.get("name", "")) != "Oxford Street":
		_fail("the start is in '%s', not Oxford Street" % str(street.get("name", "")))
	if is_nan(spawn_floor) or spawn.y - spawn_floor < 0.05 or spawn.y - spawn_floor > 0.6:
		_fail("the start is %s m above the ground" % ("nowhere" if is_nan(spawn_floor) else str(snappedf(spawn.y - spawn_floor, 0.01))))
	print("start: ", street.get("name", "?"), ", ", snappedf(spawn.y - spawn_floor, 0.01), " m above the road; streets moved by ", (map.get(&"shift") as Vector3).snappedf(0.01))

	if _wrong.is_empty():
		print("WORLD OK")
	else:
		for i: int in mini(_wrong.size(), 25):
			print("  wrong: ", _wrong[i])
		if _wrong.size() > 25:
			print("  ... and ", _wrong.size() - 25, " more")
		print("WORLD FAILED: ", _wrong.size(), " thing(s) wrong")
	get_tree().quit(0 if _wrong.is_empty() else 1)


## How far the lowest and the highest of something's corners are from the ground under
## them: below zero is sunk in, above is clear of it. NAN where there is no ground.
func _gaps(xform: Transform3D, corners: Array[Vector3]) -> Vector2:
	var low: float = INF
	var high: float = -INF
	for corner: Vector3 in corners:
		var at: Vector3 = xform * Vector3(corner.x, 0.0, corner.z)
		var floor_y: float = MapData.ground_under(_space, at)
		if is_nan(floor_y):
			return Vector2(NAN, NAN)
		low = minf(low, at.y - floor_y)
		high = maxf(high, at.y - floor_y)
	return Vector2(low, high)


func _gap_words(gaps: Vector2) -> String:
	return "%.1f cm into the ground and another %.1f cm clear of it" % [maxf(-gaps.x, 0.0) * 100.0, maxf(gaps.y, 0.0) * 100.0]


func _where(at: Vector3, map: RefCounted) -> String:
	return "%s (%s)" % [str(at.snappedf(0.1)), str((map.call(&"street_at", at) as Dictionary).get("name", "no street"))]


func _cm(metres: float) -> float:
	return snappedf(metres * 100.0, 0.1)


func _fail(what: String) -> void:
	_wrong.append(what)
