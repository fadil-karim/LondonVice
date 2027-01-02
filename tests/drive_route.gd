extends Node
## Drives the car from one named place to another on autopilot and checks that it gets
## there: no falling through the road, no getting stuck on a kerb, nothing knocked, and
## the map always there ahead of it. With no arguments it is Oxford Circus to Cambridge
## Circus. The drives that are run after every change are named in `tests/routes.json`.
##
##   godot --headless --path . --fixed-fps 120 res://tests/drive_route.tscn [-- route=west]
##   godot --headless --path . --fixed-fps 120 res://tests/drive_route.tscn -- from=strand via=waterloo_bridge to=elephant_and_castle label=mine
##
## Writes res://out/route_report_<label>.json and exits 0 on success, 1 on failure.

const MAIN := preload("res://scenes/main.tscn")
const RouteFinder := preload("res://src/world/route_finder.gd")
const Autopilot := preload("res://src/dev/autopilot.gd")

## The least time a drive is given, and the slowest it may average over a long one, in
## metres a second.
const ROUTES := "res://tests/routes.json"
const TIME_LIMIT := 420.0
const SLOWEST := 3.0
## The car may be this far below the line it is following before it counts as having
## fallen through the road.
const FALLEN := 2.0


func _ready() -> void:
	var via: PackedStringArray = PackedStringArray()
	var from_place: String = "oxford_circus"
	var to_place: String = "cambridge_circus"
	var label: String = "main"
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("route="):
			# One of the named drives; anything given after it changes that one.
			label = arg.substr(6)
			var named: Variant = JSON.parse_string(FileAccess.get_file_as_string(ROUTES))
			if not (named is Dictionary and (named as Dictionary).has(label)):
				print("FAIL: no route called ", label, " in ", ROUTES)
				get_tree().quit(1)
				return
			var route: Dictionary = (named as Dictionary)[label]
			from_place = str(route["from"])
			to_place = str(route["to"])
			via = PackedStringArray(route.get("via", []) as Array)
		elif arg.begins_with("via="):
			via = arg.substr(4).split(",", false)
		elif arg.begins_with("from="):
			from_place = arg.substr(5)
		elif arg.begins_with("to="):
			to_place = arg.substr(3)
		elif arg.begins_with("label="):
			label = arg.substr(6)
	var main: Node = MAIN.instantiate()
	add_child(main)
	await get_tree().physics_frame
	var car: RigidBody3D = main.get(&"car")
	var world: Node3D = main.get(&"world")
	var map: RefCounted = world.get(&"map")
	var player: Node = main.get(&"player")
	player.set_physics_process(false)
	player.set_process_unhandled_input(false)
	if not bool(map.get(&"available")):
		print("FAIL: the map is not built")
		get_tree().quit(1)
		return
	for place_name: String in [from_place, to_place] + Array(via):
		if not (map.get(&"places") as Dictionary).has(place_name):
			print("FAIL: no place called ", place_name)
			get_tree().quit(1)
			return

	var finder: RouteFinder = RouteFinder.new()
	finder.setup(map)
	var stops: Array[Vector3] = [(map.call(&"place_transform", from_place) as Transform3D).origin]
	for place_name: String in via:
		stops.append((map.call(&"place_transform", place_name) as Transform3D).origin)
	stops.append((map.call(&"place_transform", to_place) as Transform3D).origin)
	var line: PackedVector3Array = finder.through(stops)
	if line.size() < 3:
		print("FAIL: no way through the stops")
		get_tree().quit(1)
		return
	# Keep to the middle of what the parked vehicles leave free, as a driver would. Most of
	# the way is through parts of the map that are not in the world yet, so where they
	# stand is read from the map.
	var standing: Array[Vector3] = world.call(&"standing_in", finder.tiles_along(line))
	line = Autopilot.keep_clear(Autopilot.widen_corners(line), standing)
	# Start on the line, facing along it.
	var start: Transform3D = Transform3D(Basis.IDENTITY, line[0] + Vector3(0.0, 0.3, 0.0)).looking_at(line[2] + Vector3(0.0, 0.3, 0.0), Vector3.UP)
	world.call(&"settle_at", start.origin)
	car.call(&"place", start)
	for i: int in 60:
		await get_tree().physics_frame

	var caught_up_before: int = int((world.get(&"ground") as Node3D).get(&"caught_up"))
	var pilot: Autopilot = Autopilot.new()
	add_child(pilot)
	pilot.drive(car, line)
	var clock: float = 0.0
	var time_limit: float = maxf(TIME_LIMIT, pilot.length / SLOWEST)
	var lowest: float = INF
	# How far under the line the car has been at its worst, and where that was.
	var deepest: float = 0.0
	var deepest_at: Vector3 = Vector3.ZERO
	var worst_roll: float = 0.0
	var worst_roll_at: Vector3 = Vector3.ZERO
	var worst_pitch: float = 0.0
	var top_speed: float = 0.0
	var stuck_at: Array = []
	pilot.stuck_changed.connect(func(_count: int) -> void: stuck_at.append([snappedf(car.global_position.x, 0.1), snappedf(car.global_position.z, 0.1), (map.call(&"street_at", car.global_position) as Dictionary).get("name", "")]))
	var knock_at: Array = []
	car.connect(&"impact", func(strength: float, where: Vector3) -> void: knock_at.append([snappedf(car.global_position.x, 0.1), snappedf(car.global_position.z, 0.1), snappedf(strength, 0.01), snappedf(where.x, 0.01), snappedf(where.y, 0.01), snappedf(where.z, 0.01)]))
	var trail: Array = []
	var trail_clock: float = 0.0
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	while not pilot.finished and clock < time_limit:
		await get_tree().physics_frame
		clock += dt
		lowest = minf(lowest, car.global_position.y)
		var here: Vector3 = car.global_position
		var road_y: float = pilot.nearest_point().y
		if road_y - here.y > deepest:
			deepest = road_y - here.y
			deepest_at = here
		var up: Vector3 = car.global_transform.basis.y
		var roll: float = rad_to_deg(absf(asin(clampf(car.global_transform.basis.x.y, -1.0, 1.0))))
		if roll > worst_roll:
			worst_roll = roll
			worst_roll_at = here
		worst_pitch = maxf(worst_pitch, rad_to_deg(absf(asin(clampf(car.global_transform.basis.z.y, -1.0, 1.0)))))
		top_speed = maxf(top_speed, absf(float(car.get(&"forward_speed"))))
		trail_clock += dt
		if trail_clock >= 0.25:
			trail_clock = 0.0
			trail.append([snappedf(car.global_position.x, 0.01), snappedf(car.global_position.z, 0.01), snappedf(float(car.get(&"forward_speed")), 0.1), snappedf(car.global_position.y, 0.01), snappedf(road_y, 0.01)])
		if up.y < 0.2 or deepest > 8.0:
			break

	var wear: Dictionary = car.call(&"wear_report")
	var tiles: Node3D = world.get(&"ground")
	var caught_up: int = int(tiles.get(&"caught_up")) - caught_up_before
	var report: Dictionary = {
		"route": label, "from": from_place, "via": Array(via), "to": to_place,
		"arrived": pilot.finished,
		"route_length_m": snappedf(pilot.length, 0.1),
		"driven_m": snappedf(pilot.progress, 0.1),
		"time_s": snappedf(clock, 0.1),
		"average_mph": snappedf(pilot.progress / maxf(clock, 0.1) * 2.23694, 0.1),
		"top_mph": snappedf(top_speed * 2.23694, 0.1),
		"lowest_y_m": snappedf(lowest, 0.001),
		"deepest_below_the_road_m": snappedf(deepest, 0.01),
		"deepest_at": [snappedf(deepest_at.x, 0.1), snappedf(deepest_at.z, 0.1), (map.call(&"street_at", deepest_at) as Dictionary).get("name", "")],
		"map_tiles_read": int(tiles.get(&"tiles_read")),
		"map_worst_hold_up_ms": snappedf(float(tiles.get(&"worst_ms")), 0.1),
		"map_had_to_catch_up": caught_up,
		"worst_roll_deg": snappedf(worst_roll, 0.1),
		"worst_roll_at": [snappedf(worst_roll_at.x, 0.1), snappedf(worst_roll_at.z, 0.1), (map.call(&"street_at", worst_roll_at) as Dictionary).get("name", "")],
		"worst_pitch_deg": snappedf(worst_pitch, 0.1),
		"times_stuck": pilot.stuck_count,
		"stuck_at": stuck_at,
		"knocks": int(wear.get("knocks", 0)),
		"stopped_at": [snappedf(car.global_position.x, 0.1), snappedf(car.global_position.z, 0.1)],
		"stopped_on": (map.call(&"street_at", car.global_position) as Dictionary).get("name", ""),
	}
	report["knock_at"] = knock_at
	var passed: bool = pilot.finished and deepest < FALLEN and pilot.stuck_count == 0 and worst_roll < 20.0 and int(wear.get("knocks", 0)) == 0 and caught_up == 0
	report["passed"] = passed
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://out"))
	var file: FileAccess = FileAccess.open("res://out/route_report_%s.json" % label, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	var detail: Dictionary = {"line": [], "trail": trail, "knocks": knock_at, "parked": []}
	for point: Vector3 in line:
		(detail["line"] as Array).append([snappedf(point.x, 0.01), snappedf(point.z, 0.01)])
	for at: Vector3 in standing:
		(detail["parked"] as Array).append([snappedf(at.x, 0.01), snappedf(at.z, 0.01)])
	var detail_file: FileAccess = FileAccess.open("res://out/route_detail_%s.json" % label, FileAccess.WRITE)
	detail_file.store_string(JSON.stringify(detail))
	detail_file.close()
	print(JSON.stringify(report, "  "))
	print("ROUTE PASSED" if passed else "ROUTE FAILED")
	get_tree().quit(0 if passed else 1)

