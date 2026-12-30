extends RefCounted
## Measured tests for the three weapons.
##
## Each is fired by a figure on the proving ground at walls set up at known distances, and
## what comes out is measured: how fast it fires, how many rounds it holds, how long a
## reload takes, how fast the shot leaves and how far it has dropped at 100 m, how tight
## the shots group when aimed and how loose when not, and what the kick does to the aim.

const Walker := preload("res://src/foot/walker.gd")
const Arsenal := preload("res://src/weapons/arsenal.gd")
const Ballistics := preload("res://src/weapons/ballistics.gd")
const Target := preload("res://src/weapons/target.gd")

const TICK := 1.0 / 120.0
## Where the shooter stands, well away from the car's and the walker's tests.
const STAND := Vector3(-200.0, 0.0, 300.0)

var host: Node
var _ticks: int = 0
var walker: CharacterBody3D
var arsenal: Node
var ballistics: Node3D
var results: Dictionary = {}
var hits: Array[Dictionary] = []
var _shots: int = 0
var _dry: int = 0
var _wall: StaticBody3D = null
var _clock: float = 0.0
var _shot_times: Array[float] = []


func name() -> String:
	return "weapons"


func run(test_host: Node) -> Dictionary:
	host = test_host
	ballistics = Ballistics.new()
	host.add_child(ballistics)
	walker = Walker.new()
	host.add_child(walker)
	arsenal = Arsenal.new()
	walker.add_child(arsenal)
	arsenal.stock(walker, ballistics)
	ballistics.struck.connect(func(hit: Dictionary) -> void: hits.append(hit))
	arsenal.shot.connect(func(_weapon: RefCounted, _muzzle: Vector3, _direction: Vector3) -> void:
		_shots += 1
		_shot_times.append(_clock))
	arsenal.dry_fired.connect(func(_weapon: RefCounted) -> void: _dry += 1)
	for key: String in ["pistol", "rifle", "shotgun"]:
		await _magazine_and_rate(key)
		await _reload(key)
		await _speed_and_drop(key)
		await _groups(key)
		await _first_shot(key)
	await _burst()
	await _pattern()
	await _blocked_barrel()
	await _plates()
	_clear_wall()
	walker.queue_free()
	ballistics.queue_free()
	return results


# --- Helpers -----------------------------------------------------------------------------

func _tick() -> void:
	await host.get_tree().physics_frame
	_clock += TICK
	# With no vehicle in it the test world steps faster than the physics engine's worker
	# threads hand their jobs back, and the engine warns that it has run out of them.
	# Queueing a job of our own behind theirs and waiting for it lets them catch up.
	_ticks += 1
	if _ticks % 8 == 0:
		WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(_nothing, true))


func _wait(seconds: float) -> void:
	for i: int in int(seconds * 120.0):
		await _tick()


## Stands the shooter at the firing point facing north with `key` in hand and loaded.
func _ready_with(key: String, aim: bool) -> RefCounted:
	walker.controls.clear()
	walker.place(Transform3D(Basis.IDENTITY, STAND))
	var weapon: RefCounted = arsenal.weapon_by_key(key)
	weapon.reload_params()
	weapon.fill()
	arsenal.take(weapon, true)
	arsenal.rng.seed = 20261230
	walker.controls.aim = aim
	hits.clear()
	_shots = 0
	_dry = 0
	_shot_times.clear()
	await _wait(0.6)
	return weapon


## A wall across the line of fire, its face `distance` metres north of the firing point.
func _wall_at(distance: float) -> void:
	_clear_wall()
	_wall = StaticBody3D.new()
	_wall.collision_layer = 1
	_wall.collision_mask = 0
	_wall.set_meta("surface", "building")
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(40.0, 30.0, 1.0)
	shape.shape = box
	_wall.add_child(shape)
	_wall.position = STAND + Vector3(0.0, 10.0, -distance - 0.5)
	host.add_child(_wall)


func _clear_wall() -> void:
	if _wall != null:
		_wall.queue_free()
		_wall = null


## One pull of the trigger, then a wait for everything to settle.
func _one_shot(settle: float) -> void:
	walker.controls.fire = true
	await _wait(0.05)
	walker.controls.fire = false
	await _wait(settle)


func _widest(points: Array[Vector3]) -> float:
	var widest: float = 0.0
	for a: Vector3 in points:
		for b: Vector3 in points:
			widest = maxf(widest, a.distance_to(b))
	return widest


func _positions() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for hit: Dictionary in hits:
		out.append(hit["position"])
	return out


# --- Tests -------------------------------------------------------------------------------

## Empties it as fast as it will go: how many rounds, and how many a minute.
func _magazine_and_rate(key: String) -> void:
	var weapon: RefCounted = await _ready_with(key, true)
	_wall_at(25.0)
	var guard: int = 0
	while _dry == 0 and guard < 120 * 30:
		# Held for an automatic; worked as fast as a finger can for the others.
		walker.controls.fire = true if weapon.is_automatic() else (guard % 4) < 2
		await _tick()
		guard += 1
	walker.controls.fire = false
	results["%s_rounds" % key] = float(_shots)
	if _shot_times.size() >= 2:
		results["%s_rounds_per_min" % key] = 60.0 * float(_shot_times.size() - 1) / (_shot_times[_shot_times.size() - 1] - _shot_times[0])
	await _wait(0.2)


## From empty: how long until it can fire again, and until it is full.
func _reload(key: String) -> void:
	var weapon: RefCounted = await _ready_with(key, false)
	weapon.rounds = 0
	weapon.chambered = false
	walker.controls.fire = true
	await _tick()
	walker.controls.fire = false
	var t: float = 0.0
	var ready_at: float = -1.0
	while t < 12.0 and weapon.reloading:
		await _tick()
		t += TICK
		if ready_at < 0.0 and weapon.chambered:
			ready_at = t
	results["%s_reload_ready_s" % key] = ready_at if ready_at >= 0.0 else t
	results["%s_reload_full_s" % key] = t
	results["%s_holds" % key] = float(weapon.ready_rounds())
	# Topping up before it runs dry keeps the round in the chamber.
	weapon.fill()
	await _one_shot(0.4)
	await _one_shot(0.4)
	arsenal.reload()
	t = 0.0
	await _tick()
	while t < 12.0 and weapon.reloading:
		await _tick()
		t += TICK
	results["%s_top_up_s" % key] = t
	results["%s_holds_topped_up" % key] = float(weapon.ready_rounds())


## How fast the shot leaves, how long it takes to 100 m and where it lands there.
func _speed_and_drop(key: String) -> void:
	var weapon: RefCounted = await _ready_with(key, true)
	weapon.params["spread_aimed"] = 0.0
	weapon.params["pellet_spread"] = 0.0
	weapon.params["kick_up"] = 0.0
	weapon.params["kick_side"] = 0.0
	weapon.apply_params()
	var zero: float = float(weapon.params["zero_range"])
	# At the range it is sighted in for, at 100 m, and for the rifle at 300 m as well.
	var distances: Array[float] = [zero, 100.0]
	if key == "rifle":
		distances.append(300.0)
	for i: int in distances.size():
		var distance: float = distances[i]
		_wall_at(distance)
		await _wait(0.3)
		hits.clear()
		_shots = 0
		var mark: Vector3 = arsenal.aim_point
		walker.controls.fire = true
		while _shots == 0:
			await _tick()
		walker.controls.fire = false
		if i == 0 and not ballistics.flying.is_empty():
			var fastest: float = 0.0
			for shot: Dictionary in ballistics.flying:
				fastest += (shot["velocity"] as Vector3).length()
			results["%s_muzzle_m_s" % key] = fastest / float(ballistics.flying.size())
			results["%s_muzzle_energy_j" % key] = 0.5 * float(weapon.params["bullet_mass"]) / 1000.0 * pow(float(weapon.params["muzzle_velocity"]), 2.0) * float(weapon.params["pellets"])
		await _wait(1.5)
		weapon.fill()
		if hits.is_empty():
			continue
		var landed: float = 0.0
		for hit: Dictionary in hits:
			landed += (hit["position"] as Vector3).y
		landed /= float(hits.size())
		if i == 0:
			results["%s_zero_error_cm" % key] = (landed - mark.y) * 100.0
		if is_equal_approx(distance, 100.0):
			results["%s_drop_at_100m_cm" % key] = (mark.y - landed) * 100.0
			results["%s_flight_100m_s" % key] = float(hits[0]["flight"])
			results["%s_speed_at_100m_m_s" % key] = float(hits[0]["speed"])
			results["%s_energy_at_100m_j" % key] = float(hits[0]["energy"]) * float(hits.size())
		if is_equal_approx(distance, 300.0):
			results["%s_drop_at_300m_cm" % key] = (mark.y - landed) * 100.0
			results["%s_flight_300m_s" % key] = float(hits[0]["flight"])
	weapon.reload_params()


## Twelve unhurried shots at 25 m: aimed and standing, not aimed, and aimed on the move.
func _groups(key: String) -> void:
	_wall_at(25.0)
	for style: Array in [["aimed", true, false], ["hip", false, false], ["moving", true, true]]:
		var weapon: RefCounted = await _ready_with(key, bool(style[1]))
		weapon.params["pellets"] = 1.0
		weapon.params["kick_up"] = 0.0
		weapon.params["kick_side"] = 0.0
		weapon.apply_params()
		for i: int in 12:
			if bool(style[2]):
				# Side to side across the firing point.
				walker.controls.move = Vector2(1.0 if (i / 2) % 2 == 0 else -1.0, 0.0)
				await _wait(0.5)
			await _one_shot(0.7)
			if weapon.ready_rounds() == 0:
				weapon.fill()
		walker.controls.move = Vector2.ZERO
		await _wait(0.4)
		var points: Array[Vector3] = _positions()
		if bool(style[2]):
			# The shooter is moving, so measure each shot from where it was aimed: up and down only.
			var low: float = INF
			var high: float = -INF
			for point: Vector3 in points:
				low = minf(low, point.y)
				high = maxf(high, point.y)
			results["%s_group_%s_25m_cm" % [key, style[0]]] = (high - low) * 100.0
		else:
			results["%s_group_%s_25m_cm" % [key, style[0]]] = _widest(points) * 100.0
		weapon.reload_params()


## Carried, not raised: a quick tap fires once, and how long from a pull to the shot.
func _first_shot(key: String) -> void:
	await _ready_with(key, false)
	await _wait(2.0)
	results["%s_carried_raised" % key] = float(arsenal.raised)
	walker.controls.fire = true
	await _wait(0.04)
	walker.controls.fire = false
	await _wait(1.0)
	results["%s_tap_shots" % key] = float(_shots)
	_shots = 0
	await _wait(2.2)
	var t: float = 0.0
	walker.controls.fire = true
	while _shots == 0 and t < 3.0:
		await _tick()
		t += TICK
	walker.controls.fire = false
	results["%s_first_shot_s" % key] = t
	await _wait(0.3)


## A ten-round burst from the rifle: how far the aim climbs and how much comes back.
func _burst() -> void:
	_wall_at(25.0)
	await _ready_with("rifle", true)
	var start: float = walker.look_pitch
	var start_yaw: float = walker.look_yaw
	walker.controls.fire = true
	while _shots < 10:
		await _tick()
	walker.controls.fire = false
	results["rifle_burst_climb_deg"] = rad_to_deg(walker.look_pitch - start)
	results["rifle_burst_wander_deg"] = absf(rad_to_deg(wrapf(walker.look_yaw - start_yaw, -PI, PI)))
	await _wait(2.5)
	results["rifle_burst_left_deg"] = rad_to_deg(walker.look_pitch - start)
	var low: float = INF
	var high: float = -INF
	for hit: Dictionary in hits:
		low = minf(low, (hit["position"] as Vector3).y)
		high = maxf(high, (hit["position"] as Vector3).y)
	results["rifle_burst_height_25m_cm"] = (high - low) * 100.0
	# The same for one shell from the shotgun, and one round from the pistol.
	for key: String in ["pistol", "shotgun"]:
		await _ready_with(key, true)
		start = walker.look_pitch
		walker.controls.fire = true
		await _tick()
		await _tick()
		walker.controls.fire = false
		await _wait(0.06)
		results["%s_kick_deg" % key] = rad_to_deg(walker.look_pitch - start)
		await _wait(2.0)
		results["%s_kick_left_deg" % key] = rad_to_deg(walker.look_pitch - start)


## One shell at 15 m: how many pellets arrive and how wide they have opened.
func _pattern() -> void:
	_wall_at(15.0)
	var widths: Array[float] = []
	var arrived: int = 0
	for i: int in 6:
		await _ready_with("shotgun", true)
		arsenal.rng.seed = 7001 + i
		await _one_shot(0.8)
		arrived += hits.size()
		widths.append(_widest(_positions()))
	widths.sort()
	results["shotgun_pellets"] = float(arrived) / 6.0
	results["shotgun_pattern_15m_cm"] = widths[widths.size() / 2] * 100.0
	results["shotgun_pattern_widest_15m_cm"] = widths[widths.size() - 1] * 100.0


## Standing against a wall with the muzzle poking through it must not let a shot through.
func _blocked_barrel() -> void:
	_wall_at(0.55)
	var through: int = 0
	for key: String in ["pistol", "rifle", "shotgun"]:
		await _ready_with(key, true)
		await _one_shot(0.6)
		for hit: Dictionary in hits:
			if (hit["position"] as Vector3).z < STAND.z - 0.60:
				through += 1
		if hits.is_empty():
			through += 1
	results["shots_through_a_wall"] = float(through)


## A steel plate at 15 m falls to each of them, and stands up again.
func _plates() -> void:
	_clear_wall()
	var plate: Node3D = Target.new()
	host.add_child(plate)
	plate.call(&"set_up", Transform3D(Basis(Vector3.UP, PI), STAND + Vector3(0.0, 0.0, -15.0)), Target.KIND_PLATE)
	ballistics.struck.connect(Callable(plate, &"on_struck"))
	var fell: int = 0
	for key: String in ["pistol", "rifle", "shotgun"]:
		await _ready_with(key, true)
		# Bring the view down onto the middle of the plate.
		var middle: Vector3 = plate.call(&"aim_at")
		var eye: Vector3 = walker.global_position + Vector3(0.0, 1.62, 0.0)
		walker.look_pitch = atan2(middle.y - eye.y, Vector2(middle.x - eye.x, middle.z - eye.z).length())
		await _wait(0.4)
		var before: int = int(plate.get(&"falls"))
		for attempt: int in 4:
			await _one_shot(0.7)
			if int(plate.get(&"falls")) > before:
				break
		if int(plate.get(&"falls")) > before:
			fell += 1
		# Wait for it to stand up again.
		var t: float = 0.0
		while t < 8.0 and not bool(plate.get(&"standing")):
			await _tick()
			t += TICK
		results["plate_back_up_s"] = t
	results["plates_felled_of_3"] = float(fell)
	plate.queue_free()


static func _nothing() -> void:
	pass
