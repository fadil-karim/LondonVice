extends RefCounted
## Measured tests for moving on foot.
##
## The same idea as the car's: nobody here can feel it, so the feel is pinned down as
## numbers. How fast a walk, a jog and a sprint are, how long it takes to get going and to
## stop, how wide a sharp turn runs, and whether kerbs, steps, walls and a hill do what
## they should. Each test works the body through the same controls a player uses.

const Walker := preload("res://src/foot/walker.gd")

var host: Node
var _ticks: int = 0
var walker: CharacterBody3D
var results: Dictionary = {}
var _lowest: float = 0.0
var _made: Array[Node] = []


func name() -> String:
	return "foot"


func run(test_host: Node) -> Dictionary:
	host = test_host
	walker = Walker.new()
	host.add_child(walker)
	await _rest()
	await _paces()
	await _getting_going()
	await _stopping()
	await _turning_back()
	await _sharp_turn()
	await _weapon_up()
	await _kerb()
	await _wall()
	await _steps()
	await _hill()
	await _jump()
	results["lowest_point_mm"] = _lowest * 1000.0
	for node: Node in _made:
		node.queue_free()
	walker.queue_free()
	return results


# --- Helpers -----------------------------------------------------------------------------

func _tick() -> void:
	await host.get_tree().physics_frame
	# With no vehicle in it the test world steps faster than the physics engine's worker
	# threads hand their jobs back, and the engine warns that it has run out of them.
	# Queueing a job of our own behind theirs and waiting for it lets them catch up.
	_ticks += 1
	if _ticks % 8 == 0:
		WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(_nothing, true))
	_lowest = minf(_lowest, walker.global_position.y - _floor_under())


func _wait(seconds: float) -> void:
	for i: int in int(seconds * 120.0):
		await _tick()


## How far the feet are above the flat ground of the proving ground, allowing for the hill.
func _floor_under() -> float:
	return 0.0 if walker.global_position.x > -500.0 else walker.global_position.y


func _reset(at: Vector3 = Vector3.ZERO, heading_deg: float = 0.0) -> void:
	walker.controls.clear()
	walker.reload_params()
	walker.place(Transform3D(Basis(Vector3.UP, -deg_to_rad(heading_deg)), at))
	walker.reset_readouts()
	await _wait(0.4)


func _go(forward: float, right: float = 0.0, sprint: bool = false, walk: bool = false) -> void:
	walker.controls.move = Vector2(right, forward)
	walker.controls.sprint = sprint
	walker.controls.walk = walk


func _box(at: Vector3, size: Vector3, basis: Basis = Basis.IDENTITY) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta("surface", "building")
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.transform = Transform3D(basis, at)
	host.add_child(body)
	_made.append(body)


# --- Tests -------------------------------------------------------------------------------

## Standing on flat ground they must be dead still.
func _rest() -> void:
	await _reset()
	await _wait(1.0)
	var start: Vector3 = walker.global_position
	var worst: float = 0.0
	for i: int in 120 * 3:
		await _tick()
		worst = maxf(worst, walker.velocity.length())
	results["rest_drift_mm"] = (walker.global_position - start).length() * 1000.0
	results["rest_shiver_mm_s"] = worst * 1000.0
	results["rest_height_mm"] = walker.global_position.y * 1000.0


func _paces() -> void:
	await _reset()
	_go(1.0, 0.0, false, true)
	await _wait(3.0)
	results["walk_m_s"] = walker.speed
	results["walk_steps_min"] = walker.cadence
	await _reset()
	# A light push on a stick is a walk too.
	_go(0.4)
	await _wait(3.0)
	results["light_push_m_s"] = walker.speed
	await _reset()
	_go(1.0)
	await _wait(3.0)
	results["jog_m_s"] = walker.speed
	results["jog_steps_min"] = walker.cadence
	var drift: float = absf(walker.global_position.x)
	await _reset()
	_go(1.0, 0.0, true)
	await _wait(4.0)
	results["sprint_m_s"] = walker.speed
	results["sprint_steps_min"] = walker.cadence
	results["straight_line_drift_mm"] = maxf(drift, absf(walker.global_position.x)) * 1000.0


func _getting_going() -> void:
	await _reset()
	var jog: float = float(walker.params["jog_speed"])
	var sprint: float = float(walker.params["sprint_speed"])
	var t: float = 0.0
	var t_jog: float = -1.0
	var t_sprint: float = -1.0
	while t < 6.0 and t_sprint < 0.0:
		_go(1.0, 0.0, true)
		await _tick()
		t += 1.0 / 120.0
		if t_jog < 0.0 and walker.speed >= jog * 0.9:
			t_jog = t
		if walker.speed >= sprint * 0.9:
			t_sprint = t
	results["to_a_jog_s"] = t_jog
	results["to_a_sprint_s"] = t_sprint


func _stopping() -> void:
	for pace: Array in [["jog", false], ["sprint", true]]:
		await _reset()
		_go(1.0, 0.0, bool(pace[1]))
		await _wait(3.5)
		var start: Vector3 = walker.global_position
		_go(0.0)
		var guard: int = 0
		while walker.speed > 0.05 and guard < 120 * 5:
			await _tick()
			guard += 1
		results["%s_stop_m" % pace[0]] = (walker.global_position - start).length()
		results["%s_stop_s" % pace[0]] = float(guard) / 120.0


## Jogging north, then asked to go south: how long until they are, and how far they overran.
func _turning_back() -> void:
	await _reset()
	_go(1.0)
	await _wait(3.0)
	var jog: float = walker.speed
	var turn_at: float = walker.global_position.z
	var furthest: float = turn_at
	var t: float = 0.0
	_go(-1.0)
	while t < 4.0 and walker.velocity.z < jog * 0.9:
		await _tick()
		t += 1.0 / 120.0
		furthest = minf(furthest, walker.global_position.z)
	results["turn_back_s"] = t
	results["turn_back_overrun_m"] = turn_at - furthest
	# The body should have come round to face the way it is going.
	await _wait(0.6)
	results["turn_back_facing_error_deg"] = absf(rad_to_deg(wrapf(walker.facing - PI, -PI, PI)))


## Sprinting north, then asked to go east: how far north they carry on before they have turned.
func _sharp_turn() -> void:
	await _reset()
	_go(1.0, 0.0, true)
	await _wait(4.0)
	var turn_at: float = walker.global_position.z
	var slowest: float = walker.speed
	_go(0.0, 1.0, true)
	var t: float = 0.0
	while t < 3.0:
		await _tick()
		t += 1.0 / 120.0
		slowest = minf(slowest, walker.speed)
	results["sprint_turn_wide_m"] = turn_at - walker.global_position.z
	results["sprint_turn_slowest_m_s"] = slowest


## With the weapon up they face where they look and step in any direction.
func _weapon_up() -> void:
	await _reset()
	walker.controls.aim = true
	_go(1.0, 0.0, true)
	await _wait(2.5)
	results["aim_forward_m_s"] = walker.speed
	_go(0.0, 1.0)
	await _wait(2.5)
	results["aim_sideways_m_s"] = walker.speed
	results["aim_facing_error_deg"] = absf(rad_to_deg(wrapf(walker.facing - walker.look_yaw, -PI, PI)))
	_go(-1.0)
	await _wait(2.5)
	results["aim_backward_m_s"] = walker.speed
	# Turning the view turns the body with it.
	walker.turn_view(deg_to_rad(120.0), 0.0)
	_go(0.0)
	var t: float = 0.0
	while t < 2.0 and absf(wrapf(walker.facing - walker.look_yaw, -PI, PI)) > deg_to_rad(3.0):
		await _tick()
		t += 1.0 / 120.0
	results["aim_turn_120_s"] = t
	walker.controls.aim = false


## The proving ground has a kerb like the map's: 125 mm, chamfered, running north-south at x = 400.
func _kerb() -> void:
	for pace: Array in [["jog", false], ["sprint", true]]:
		await _reset(Vector3(388.0, 0.0, 20.0), 90.0)
		_go(1.0, 0.0, bool(pace[1]))
		var before: float = 0.0
		var slowest: float = INF
		var snag: float = 0.0
		while walker.global_position.x < 404.0 and snag < 6.0:
			await _tick()
			snag += 1.0 / 120.0
			if walker.global_position.x < 399.0:
				before = walker.speed
			elif walker.global_position.x < 401.5:
				slowest = minf(slowest, walker.speed)
		await _wait(0.3)
		results["kerb_%s_speed_kept_pct" % pace[0]] = 100.0 * slowest / maxf(before, 0.01) if slowest < INF else 0.0
		results["kerb_%s_rise_mm" % pace[0]] = walker.global_position.y * 1000.0
	# And back down again, at an angle.
	walker.turn_view(deg_to_rad(160.0), 0.0)
	_go(1.0)
	var time: float = 0.0
	while walker.global_position.x > 397.0 and time < 6.0:
		await _tick()
		time += 1.0 / 120.0
	await _wait(0.3)
	results["kerb_down_height_mm"] = walker.global_position.y * 1000.0
	# Walking along the edge with one foot each side must not trip.
	await _reset(Vector3(399.98, 0.0, 40.0), 0.0)
	_go(1.0)
	await _wait(3.0)
	results["kerb_edge_speed_m_s"] = walker.speed


func _wall() -> void:
	# A wall across the path 6 m north of the start, facing south.
	var face_z: float = 300.0 - 6.0
	_box(Vector3(0.0, 1.5, face_z - 0.25), Vector3(12.0, 3.0, 0.5))
	await _reset(Vector3(0.0, 0.0, 300.0), 0.0)
	_go(1.0, 0.0, true)
	var highest: float = 0.0
	for i: int in 120 * 3:
		await _tick()
		highest = maxf(highest, walker.global_position.y)
	results["wall_climb_mm"] = highest * 1000.0
	# Positive means some of the body went into the wall.
	results["wall_sink_mm"] = (face_z + Walker.RADIUS - walker.global_position.z) * 1000.0
	results["wall_speed_m_s"] = walker.speed
	# Running at it at an angle they slide along it instead of sticking.
	await _reset(Vector3(-3.0, 0.0, 297.0), 40.0)
	_go(1.0)
	await _wait(2.0)
	results["wall_slide_m_s"] = walker.speed


func _steps() -> void:
	# A step they can take in their stride, and a ledge they cannot.
	_box(Vector3(30.0, 0.14, 290.0), Vector3(6.0, 0.28, 8.0))
	_box(Vector3(60.0, 0.225, 290.0), Vector3(6.0, 0.45, 8.0))
	await _reset(Vector3(30.0, 0.0, 300.0), 0.0)
	_go(1.0)
	await _wait(3.0)
	results["step_28cm_climbed"] = 1.0 if absf(walker.global_position.y - 0.28) < 0.01 else 0.0
	await _wait(2.5)
	results["step_28cm_down_mm"] = walker.global_position.y * 1000.0
	await _reset(Vector3(60.0, 0.0, 300.0), 0.0)
	_go(1.0, 0.0, true)
	await _wait(3.0)
	results["ledge_45cm_blocked"] = 1.0 if walker.global_position.y < 0.01 and walker.global_position.z > 294.0 else 0.0


## The eight-degree hill at x = -600, climbing to the north.
func _hill() -> void:
	var slope: Basis = Basis(Vector3.RIGHT, deg_to_rad(8.0))
	var on_hill: Vector3 = Vector3(-600.0, -0.5, 0.0) + slope * Vector3(0.0, 0.5, -100.0)
	await _reset(on_hill + Vector3(0.0, 0.05, 0.0), 0.0)
	await _wait(1.0)
	var start: Vector3 = walker.global_position
	await _wait(3.0)
	results["hill_slip_mm"] = (walker.global_position - start).length() * 1000.0
	_go(1.0)
	await _wait(2.0)
	var from: Vector3 = walker.global_position
	await _wait(2.0)
	var climbed: Vector3 = walker.global_position - from
	results["hill_jog_m_s"] = Vector2(climbed.x, climbed.z).length() / 2.0
	results["hill_slope_deg"] = rad_to_deg(atan2(climbed.y, Vector2(climbed.x, climbed.z).length()))


func _jump() -> void:
	await _reset()
	_go(1.0)
	await _wait(2.0)
	walker.controls.jump = true
	var peak: float = 0.0
	var air: float = 0.0
	var landing_speed: Array[float] = [-1.0]
	var note: Callable = func(drop: float) -> void: landing_speed[0] = drop
	walker.landed.connect(note)
	var t: float = 0.0
	while t < 3.0 and landing_speed[0] < 0.0:
		await _tick()
		walker.controls.jump = false
		t += 1.0 / 120.0
		peak = maxf(peak, walker.global_position.y)
		if not walker.grounded:
			air += 1.0 / 120.0
	walker.landed.disconnect(note)
	results["jump_height_m"] = peak
	results["jump_air_s"] = air
	await _wait(0.5)
	results["jump_lands_at_mm"] = walker.global_position.y * 1000.0


static func _nothing() -> void:
	pass
