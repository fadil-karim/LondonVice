extends Node
## Drives the car from Oxford Circus to Cambridge Circus on autopilot and checks that it
## gets there: no falling through the road, no getting stuck on a kerb.
##
##   godot --headless --path . --fixed-fps 120 res://tests/drive_route.tscn [-- via=soho_square,old_compton_street]
##
## Writes res://out/route_report.json and exits 0 on success, 1 on failure.

const MAIN := preload("res://scenes/main.tscn")
const RouteFinder := preload("res://src/world/route_finder.gd")
const Autopilot := preload("res://src/dev/autopilot.gd")

const TIME_LIMIT := 420.0


func _ready() -> void:
	var via: PackedStringArray = PackedStringArray()
	var from_place: String = "oxford_circus"
	var to_place: String = "cambridge_circus"
	var label: String = "main"
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("via="):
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
		print("FAIL: the Soho map is not built")
		get_tree().quit(1)
		return

	var finder: RouteFinder = RouteFinder.new()
	finder.setup(map)
	var stops: Array[Vector3] = [(map.call(&"place_transform", from_place) as Transform3D).origin]
	for place_name: String in via:
		stops.append((map.call(&"place_transform", place_name) as Transform3D).origin)
	stops.append((map.call(&"place_transform", to_place) as Transform3D).origin)
	var line: PackedVector3Array = PackedVector3Array()
	for i: int in stops.size() - 1:
		var leg: PackedVector3Array = finder.find(stops[i], stops[i + 1])
		if leg.is_empty():
			print("FAIL: no way from stop ", i, " to stop ", i + 1)
			get_tree().quit(1)
			return
		line.append_array(leg)
	# Keep to the middle of what the parked vehicles leave free, as a driver would.
	var parked: Node3D = world.get(&"parked")
	var standing: Array[Vector3] = []
	for body: Node in parked.get_children():
		standing.append((body as Node3D).global_position)
	line = Autopilot.keep_clear(Autopilot.widen_corners(line), standing)
	# Start on the line, facing along it.
	var start: Transform3D = Transform3D(Basis.IDENTITY, line[0] + Vector3(0.0, 0.3, 0.0)).looking_at(line[2] + Vector3(0.0, 0.3, 0.0), Vector3.UP)
	car.call(&"place", start)
	for i: int in 60:
		await get_tree().physics_frame

	var pilot: Autopilot = Autopilot.new()
	add_child(pilot)
	pilot.drive(car, line)
	var clock: float = 0.0
	var lowest: float = INF
	var worst_roll: float = 0.0
	var worst_pitch: float = 0.0
	var top_speed: float = 0.0
	var stuck_at: Array = []
	pilot.stuck_changed.connect(func(_count: int) -> void: stuck_at.append([snappedf(car.global_position.x, 0.1), snappedf(car.global_position.z, 0.1), (map.call(&"street_at", car.global_position) as Dictionary).get("name", "")]))
	var knock_at: Array = []
	car.connect(&"impact", func(strength: float, where: Vector3) -> void: knock_at.append([snappedf(car.global_position.x, 0.1), snappedf(car.global_position.z, 0.1), snappedf(strength, 0.01), snappedf(where.x, 0.01), snappedf(where.y, 0.01), snappedf(where.z, 0.01)]))
	var trail: Array = []
	var trail_clock: float = 0.0
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	while not pilot.finished and clock < TIME_LIMIT:
		await get_tree().physics_frame
		clock += dt
		lowest = minf(lowest, car.global_position.y)
		var up: Vector3 = car.global_transform.basis.y
		worst_roll = maxf(worst_roll, rad_to_deg(absf(asin(clampf(car.global_transform.basis.x.y, -1.0, 1.0)))))
		worst_pitch = maxf(worst_pitch, rad_to_deg(absf(asin(clampf(car.global_transform.basis.z.y, -1.0, 1.0)))))
		top_speed = maxf(top_speed, absf(float(car.get(&"forward_speed"))))
		trail_clock += dt
		if trail_clock >= 0.25:
			trail_clock = 0.0
			trail.append([snappedf(car.global_position.x, 0.01), snappedf(car.global_position.z, 0.01), snappedf(float(car.get(&"forward_speed")), 0.1)])
		if up.y < 0.2 or car.global_position.y < -3.0:
			break

	var wear: Dictionary = car.call(&"wear_report")
	var report: Dictionary = {
		"route": label, "from": from_place, "via": Array(via), "to": to_place,
		"arrived": pilot.finished,
		"route_length_m": snappedf(pilot.length, 0.1),
		"driven_m": snappedf(pilot.progress, 0.1),
		"time_s": snappedf(clock, 0.1),
		"average_mph": snappedf(pilot.progress / maxf(clock, 0.1) * 2.23694, 0.1),
		"top_mph": snappedf(top_speed * 2.23694, 0.1),
		"lowest_y_m": snappedf(lowest, 0.001),
		"worst_roll_deg": snappedf(worst_roll, 0.1),
		"worst_pitch_deg": snappedf(worst_pitch, 0.1),
		"times_stuck": pilot.stuck_count,
		"stuck_at": stuck_at,
		"knocks": int(wear.get("knocks", 0)),
		"stopped_at": [snappedf(car.global_position.x, 0.1), snappedf(car.global_position.z, 0.1)],
		"stopped_on": (map.call(&"street_at", car.global_position) as Dictionary).get("name", ""),
	}
	report["knock_at"] = knock_at
	var passed: bool = pilot.finished and lowest > -0.5 and pilot.stuck_count == 0 and worst_roll < 20.0 and int(wear.get("knocks", 0)) == 0
	report["passed"] = passed
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://out"))
	var file: FileAccess = FileAccess.open("res://out/route_report_%s.json" % label, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t") + "\n")
	file.close()
	var detail: Dictionary = {"line": [], "trail": trail, "knocks": knock_at, "parked": []}
	for point: Vector3 in line:
		(detail["line"] as Array).append([snappedf(point.x, 0.01), snappedf(point.z, 0.01)])
	for body: Node in parked.get_children():
		var body_3d: Node3D = body
		(detail["parked"] as Array).append([snappedf(body_3d.global_position.x, 0.01), snappedf(body_3d.global_position.z, 0.01), snappedf(body_3d.global_rotation.y, 0.001)])
	var detail_file: FileAccess = FileAccess.open("res://out/route_detail_%s.json" % label, FileAccess.WRITE)
	detail_file.store_string(JSON.stringify(detail))
	detail_file.close()
	print(JSON.stringify(report, "  "))
	print("ROUTE PASSED" if passed else "ROUTE FAILED")
	get_tree().quit(0 if passed else 1)
