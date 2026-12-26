extends RefCounted
## Measured handling tests for the car.
##
## Nobody here can feel the car, so the feel is pinned down as numbers: how fast it
## pulls away, how far it takes to stop in the dry and the wet, how hard it corners, and
## whether it behaves the way the brief says when it is provoked. Each test drives the
## car through the same controls a player uses.

const Car := preload("res://src/vehicles/car.gd")
const Schema := preload("res://src/vehicles/car_schema.gd")

const MPH := 2.23694
const SIXTY := 26.8224
const G := 9.8

var host: Node
var car: RigidBody3D
var results: Dictionary = {}


func name() -> String:
	return "car"


func run(test_host: Node) -> Dictionary:
	host = test_host
	car = Car.new()
	host.add_child(car)
	await _rest()
	await _acceleration()
	results["stop_dry_m"] = await _stopping(0.0)
	results["stop_wet_m"] = await _stopping(1.0)
	results["corner_dry_g"] = await _cornering(0.0)
	results["corner_wet_g"] = await _cornering(1.0)
	await _step_steer()
	await _provoke()
	await _drive_layouts()
	await _airborne()
	await _bent_wheel()
	await _kerb()
	await _hill()
	car.queue_free()
	return results


# --- Helpers -----------------------------------------------------------------------------

func _tick() -> void:
	await host.get_tree().physics_frame


func _wait(seconds: float) -> void:
	for i: int in int(seconds * 120.0):
		await _tick()


func _reset(at: Vector3 = Vector3.ZERO, heading_deg: float = 0.0, wet: float = 0.0, layout: int = -1) -> void:
	Game.wetness = wet
	car.controls.clear()
	car.repair()
	car.reload_params()
	if layout >= 0:
		car.params["drive_layout"] = float(layout)
		car.apply_params()
	# Heading in degrees clockwise from north; north is -Z.
	var basis: Basis = Basis(Vector3.UP, -deg_to_rad(heading_deg))
	car.place(Transform3D(basis, at + Vector3(0.0, 0.02, 0.0)))
	await _wait(0.6)


## Holds a compass heading with gentle steering while the test works the pedals.
func _hold_heading(heading_deg: float, line_x: float = NAN) -> void:
	var fwd: Vector3 = -car.global_transform.basis.z
	var heading: float = atan2(fwd.x, -fwd.z)
	var error: float = wrapf(deg_to_rad(heading_deg) - heading, -PI, PI)
	var steer: float = error * 3.0
	if not is_nan(line_x):
		steer += (line_x - car.global_position.x) * 0.08
	car.controls.steer = clampf(steer, -0.5, 0.5)


## Brings the car up to a speed in a straight line heading north.
func _get_up_to(speed: float) -> void:
	var guard: int = 0
	while car.forward_speed < speed and guard < 120 * 40:
		car.controls.throttle = 1.0 if car.forward_speed < speed - 1.5 else 0.5
		car.controls.brake = 0.0
		_hold_heading(0.0, 0.0)
		await _tick()
		guard += 1
	car.controls.throttle = 0.0


# --- Tests -------------------------------------------------------------------------------

## Standing on flat ground the car must be dead still: no creep, no shiver.
func _rest() -> void:
	await _reset()
	await _wait(2.0)
	var start: Vector3 = car.global_position
	var worst_speed: float = 0.0
	for i: int in 120 * 4:
		await _tick()
		worst_speed = maxf(worst_speed, car.linear_velocity.length())
	results["rest_creep_mm"] = (car.global_position - start).length() * 1000.0
	results["rest_shiver_mm_s"] = worst_speed * 1000.0
	results["rest_ride_height_mm"] = car.global_position.y * 1000.0


func _acceleration() -> void:
	await _reset()
	var t: float = 0.0
	var t30: float = -1.0
	var t60: float = -1.0
	var t100: float = -1.0
	var wander: float = 0.0
	var squat: float = 0.0
	var shifts: int = 0
	var last_gear: int = car.gear
	var down_shifts: int = 0
	while t < 30.0 and (t60 < 0.0 or t100 < 0.0 or t < 12.0):
		car.controls.throttle = 1.0
		_hold_heading(0.0, 0.0)
		await _tick()
		t += 1.0 / 120.0
		var v: float = car.forward_speed
		if t30 < 0.0 and v >= 30.0 / MPH:
			t30 = t
		if t60 < 0.0 and v >= SIXTY:
			t60 = t
		if t100 < 0.0 and v >= 100.0 / 3.6:
			t100 = t
		if car.gear != last_gear:
			shifts += 1
			if car.gear < last_gear:
				down_shifts += 1
			last_gear = car.gear
		wander = maxf(wander, absf(car.global_position.x))
		if t < 2.0:
			squat = maxf(squat, _nose_up_deg())
	results["launch_squat_deg"] = squat
	results["zero_to_thirty_s"] = t30
	results["zero_to_sixty_s"] = t60
	results["zero_to_100kmh_s"] = t100
	results["launch_wander_m"] = wander
	results["launch_down_shifts"] = float(down_shifts)
	results["speed_at_12s_mph"] = car.forward_speed * MPH


## How far the nose points above level, in degrees. Negative is nose down.
func _nose_up_deg() -> float:
	var fwd: Vector3 = -car.global_transform.basis.z
	return rad_to_deg(asin(clampf(fwd.y, -1.0, 1.0)))


## Distance to stop from 60 mph with the pedal flat.
func _stopping(wet: float) -> float:
	await _reset(Vector3.ZERO, 0.0, wet)
	await _get_up_to(SIXTY + 1.2)
	while car.forward_speed > SIXTY:
		_hold_heading(0.0, 0.0)
		await _tick()
	var start: Vector3 = car.global_position
	var level: float = _nose_up_deg()
	var worst_yaw: float = 0.0
	var worst_dive: float = 0.0
	var guard: int = 0
	while car.forward_speed > 0.15 and guard < 120 * 20:
		car.controls.brake = 1.0
		car.controls.throttle = 0.0
		_hold_heading(0.0, 0.0)
		await _tick()
		guard += 1
		var fwd: Vector3 = -car.global_transform.basis.z
		worst_yaw = maxf(worst_yaw, absf(rad_to_deg(atan2(fwd.x, -fwd.z))))
		# Only while it is still braking hard: the rock back as it stops is not dive.
		if car.forward_speed > 3.0:
			worst_dive = maxf(worst_dive, level - _nose_up_deg())
	var distance: float = (car.global_position - start).length()
	var key: String = "stop_wet" if wet > 0.5 else "stop_dry"
	results[key + "_yaw_deg"] = worst_yaw
	results[key + "_dive_deg"] = worst_dive
	car.controls.brake = 0.0
	return distance


## Hardest cornering the car can hold on a 40 m circle, driven through the player's steering.
func _cornering(wet: float) -> float:
	var radius: float = 40.0
	await _reset(Vector3.ZERO, 0.0, wet)
	var centre: Vector3 = car.global_position + Vector3(radius, 0.0, 0.0)
	var target_speed: float = 8.0
	var integral: float = 0.0
	var throttle_i: float = 0.0
	var best: float = 0.0
	var window: Array[float] = []
	var worst_roll: float = 0.0
	var t: float = 0.0
	var off_line_time: float = 0.0
	while t < 90.0:
		var to_car: Vector3 = car.global_position - centre
		to_car.y = 0.0
		var rho: float = to_car.length()
		var error: float = rho - radius
		# Tangent for a clockwise circle seen from above (turning right).
		var radial: Vector3 = to_car / maxf(rho, 0.01)
		var tangent: Vector3 = Vector3(-radial.z, 0.0, radial.x)
		var fwd: Vector3 = -car.global_transform.basis.z
		var heading_error: float = atan2(fwd.cross(tangent).y, fwd.dot(tangent))
		integral = clampf(integral + error * (1.0 / 120.0) * 0.25, -1.0, 1.0)
		car.controls.steer = clampf(0.3 + error * 0.22 - heading_error * 1.6 + integral, -1.0, 1.0)
		var v: float = car.forward_speed
		target_speed += 0.3 / 120.0
		throttle_i = clampf(throttle_i + (target_speed - v) * 0.4 / 120.0, 0.0, 0.8)
		car.controls.throttle = clampf((target_speed - v) * 0.5 + throttle_i, 0.0, 1.0)
		await _tick()
		t += 1.0 / 120.0
		var lateral: float = car.ground_speed * car.ground_speed / maxf(rho, 1.0) / G
		window.append(lateral)
		if window.size() > 120:
			window.pop_front()
		if absf(error) < 1.5 and window.size() == 120 and t > 6.0:
			var mean: float = 0.0
			for value: float in window:
				mean += value
			mean /= 120.0
			if mean > best:
				best = mean
				worst_roll = absf(rad_to_deg(car.global_transform.basis.get_euler().z))
		off_line_time = off_line_time + 1.0 / 120.0 if absf(error) > 3.0 else 0.0
		if off_line_time > 1.5 and t > 8.0:
			break
	var key: String = "corner_wet" if wet > 0.5 else "corner_dry"
	results[key + "_roll_deg"] = worst_roll
	return best


## Flick the stick at 45 mph: how quickly the car answers, and whether it overshoots.
func _step_steer() -> void:
	await _reset()
	await _get_up_to(20.0)
	var t: float = 0.0
	var peak: float = 0.0
	var settled: float = 0.0
	var t90: float = -1.0
	var samples: Array[float] = []
	while t < 3.0:
		car.controls.steer = 0.35
		car.controls.throttle = 0.25
		await _tick()
		t += 1.0 / 120.0
		var yaw: float = -car.angular_velocity.dot(car.global_transform.basis.y)
		samples.append(yaw)
		peak = maxf(peak, yaw)
	for i: int in range(samples.size() - 60, samples.size()):
		settled += samples[i] / 60.0
	for i: int in samples.size():
		if samples[i] >= settled * 0.9:
			t90 = float(i + 1) / 120.0
			break
	results["steer_response_s"] = t90
	results["steer_overshoot_pct"] = (peak / maxf(settled, 0.001) - 1.0) * 100.0


## Mid-corner provocations: lift off, brake, and floor it. The car should move around
## without snapping, and the slide should come back when the driver backs off.
func _provoke() -> void:
	results["lift_slide_deg"] = await _mid_corner(&"lift")
	results["brake_slide_deg"] = await _mid_corner(&"brake")


func _mid_corner(what: StringName, layout: int = -1, power_key: String = "") -> float:
	var radius: float = 40.0
	await _reset(Vector3.ZERO, 0.0, 0.0, layout)
	var centre: Vector3 = car.global_position + Vector3(radius, 0.0, 0.0)
	var speed: float = sqrt(0.62 * G * radius)
	var integral: float = 0.0
	var throttle_i: float = 0.0
	var t: float = 0.0
	var steer_held: float = 0.0
	var worst_slide: float = 0.0
	var widest: float = 0.0
	var end_slide: float = 0.0
	var snap_back: float = 0.0
	var phase_start: float = 24.0
	while t < phase_start + 5.0:
		var to_car: Vector3 = car.global_position - centre
		to_car.y = 0.0
		var rho: float = to_car.length()
		var error: float = rho - radius
		var radial: Vector3 = to_car / maxf(rho, 0.01)
		var tangent: Vector3 = Vector3(-radial.z, 0.0, radial.x)
		var fwd: Vector3 = -car.global_transform.basis.z
		var heading_error: float = atan2(fwd.cross(tangent).y, fwd.dot(tangent))
		if t < phase_start:
			integral = clampf(integral + error * (1.0 / 120.0) * 0.25, -1.0, 1.0)
			steer_held = clampf(0.3 + error * 0.22 - heading_error * 1.6 + integral, -1.0, 1.0)
			# Build up gently so the car is settled on the circle before it is provoked.
			var v: float = car.forward_speed
			var target: float = minf(6.0 + t * 0.6, speed)
			throttle_i = clampf(throttle_i + (target - v) * 0.3 / 120.0, 0.0, 0.5)
			car.controls.throttle = clampf((target - v) * 0.3 + throttle_i, 0.0, 0.6)
			car.controls.brake = 0.0
			car.controls.steer = steer_held

		elif t < phase_start + 2.0:
			# The driver keeps the stick where it was and changes only the pedals.
			car.controls.steer = steer_held
			match what:
				&"lift":
					car.controls.throttle = 0.0
				&"brake":
					car.controls.throttle = 0.0
					car.controls.brake = 0.55
				&"power":
					car.controls.throttle = 1.0
			worst_slide = maxf(worst_slide, absf(rad_to_deg(car.rear_slide_angle)))
			widest = maxf(widest, error)
		else:
			# Back off and see whether it comes back by itself.
			car.controls.steer = steer_held * 0.6
			car.controls.throttle = 0.15
			car.controls.brake = 0.0
			end_slide = absf(rad_to_deg(car.rear_slide_angle))
			# In this right-hand corner the tail goes left (negative); swinging back past
			# straight to the right is the snap that catches drivers out.
			snap_back = maxf(snap_back, rad_to_deg(car.rear_slide_angle))
		await _tick()
		t += 1.0 / 120.0
	if what == &"power":
		results[power_key + "_runs_wide_m"] = widest
		results[power_key + "_recovers_to_deg"] = end_slide
		results[power_key + "_snap_back_deg"] = snap_back
	else:
		results[String(what) + "_recovers_to_deg"] = end_slide
		results[String(what) + "_snap_back_deg"] = snap_back
	return worst_slide


## The same corner, floored, with the rear wheels driven and then the front.
func _drive_layouts() -> void:
	results["power_rwd_slide_deg"] = await _mid_corner(&"power", Schema.DRIVE_REAR, "power_rwd")
	results["power_fwd_slide_deg"] = await _mid_corner(&"power", Schema.DRIVE_FRONT, "power_fwd")


## In the air the steering should do next to nothing.
func _airborne() -> void:
	await _reset()
	car.place(Transform3D(Basis.IDENTITY, Vector3(0.0, 3.0, 0.0)))
	car.linear_velocity = Vector3(0.0, 0.0, -20.0)
	var fwd0: Vector3 = car.linear_velocity.normalized()
	var turned: float = 0.0
	for i: int in 80:
		car.controls.steer = 1.0
		await _tick()
		if car.wheels_on_ground == 0:
			var v: Vector3 = car.linear_velocity
			v.y = 0.0
			turned = absf(rad_to_deg(fwd0.signed_angle_to(v.normalized(), Vector3.UP)))
	results["air_steer_deg"] = turned


## A wheel knocked out of line should pull the car to one side, but not out of control.
func _bent_wheel() -> void:
	await _reset()
	await _get_up_to(20.0)
	var worst: float = deg_to_rad(float(car.params["wear_pull"]))
	car.wheels[0].toe_offset = worst
	var x0: float = car.global_position.x
	var z0: float = car.global_position.z
	for i: int in 120 * 4:
		car.controls.steer = 0.0
		car.controls.throttle = 0.2
		await _tick()
	results["bent_wheel_pull_m"] = absf(car.global_position.x - x0)
	results["bent_wheel_over_m"] = absf(car.global_position.z - z0)
	car.repair()


## Mount a kerb at an angle at 18 mph, and hit one square at 45 mph.
func _kerb() -> void:
	await _reset(Vector3(380.0, 0.0, 60.0), 35.0)
	var worst_roll: float = 0.0
	var top_height: float = 0.0
	var v_in: float = 0.0
	for i: int in 120 * 7:
		car.controls.throttle = 0.6 if car.forward_speed < 8.0 else 0.1
		_hold_heading(35.0)
		await _tick()
		if car.global_position.x < 399.0:
			v_in = car.ground_speed
		worst_roll = maxf(worst_roll, absf(rad_to_deg(car.global_transform.basis.get_euler().z)))
		top_height = maxf(top_height, car.global_position.y)
	results["kerb_mounted"] = 1.0 if car.global_position.x > 402.0 and car.global_position.y > 0.09 else 0.0
	results["kerb_roll_deg"] = worst_roll
	results["kerb_hop_mm"] = (top_height - 0.125) * 1000.0
	results["kerb_speed_kept_pct"] = car.ground_speed / maxf(v_in, 0.1) * 100.0

	await _reset(Vector3(330.0, 0.0, -60.0), 90.0)
	var upright: float = 1.0
	top_height = 0.0
	for i: int in 120 * 6:
		car.controls.throttle = 1.0 if car.forward_speed < 20.0 else 0.2
		_hold_heading(90.0)
		await _tick()
		upright = minf(upright, car.global_transform.basis.y.y)
		top_height = maxf(top_height, car.global_position.y)
	results["kerb_fast_upright"] = 1.0 if upright > 0.9 else 0.0
	results["kerb_fast_hop_mm"] = (top_height - 0.125) * 1000.0


## Parked on an eight-degree hill, nose up and then across it, the car must not move.
func _hill() -> void:
	var slope: Basis = Basis(Vector3.RIGHT, deg_to_rad(8.0))
	var on_hill: Vector3 = Vector3(-600.0, 0.0, 0.0) + slope * Vector3(0.0, 0.03, -100.0)
	await _reset()
	car.place(Transform3D(slope, on_hill))
	await _wait(1.5)
	var start: Vector3 = car.global_position
	await _wait(4.0)
	results["hill_creep_mm"] = (car.global_position - start).length() * 1000.0
	car.place(Transform3D(slope * Basis(Vector3.UP, PI * 0.5), on_hill))
	await _wait(1.5)
	start = car.global_position
	await _wait(4.0)
	results["hill_across_creep_mm"] = (car.global_position - start).length() * 1000.0
