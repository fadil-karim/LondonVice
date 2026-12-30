extends RigidBody3D
## A four-wheeled car with its own physics on a rigid body.
##
## Each wheel finds the road with a short fan of rays, pushes the body up through a
## spring, damper and anti-roll bar, and makes grip from a tyre model in which force
## builds with slip up to a peak and then fades gently. Wheel spin is integrated in small
## steps inside each physics tick so wheelspin, lock-ups and standing still are all
## stable. Every number that shapes the feel comes from res://handling/car.json.
##
## Axes: forward is -Z, right is +X, up is +Y. The body origin sits on the ground at the
## middle of the wheelbase when the car is standing level.

const Handling := preload("res://src/vehicles/handling.gd")
const Schema := preload("res://src/vehicles/car_schema.gd")
const Wheel := preload("res://src/vehicles/wheel.gd")
const Tyre := preload("res://src/vehicles/tyre.gd")
const Controls := preload("res://src/vehicles/vehicle_controls.gd")

## Wheel-spin steps inside one physics tick.
const SUBSTEPS := 6
const AIR_DENSITY := 1.2
const RAD_S_TO_RPM := 9.549297
## Fore and aft positions, as a share of the wheel radius, where each wheel feels for the
## road. Several samples let a wheel roll up a kerb instead of hitting it as a step.
const FAN: Array[float] = [-0.82, -0.5, 0.0, 0.5, 0.82]
const FAN_CENTRE := 2
## Rays start this far above the highest point the hub can reach.
const RAY_HEADROOM := 0.15
## Suspension speed beyond which the dampers stop adding force, m/s. Stands in for the
## give in the tyre, so a kerb unsettles the car instead of launching it.
const DAMPER_SPEED_CAP := 2.2
## Damper speed where the damping rate drops, m/s, and by how much.
const DAMPER_KNEE := 0.35
const DAMPER_FAST_SHARE := 0.4
## The bump stop starts this far before the end of upward travel.
const BUMP_STOP_LENGTH := 0.03
## Below this rolling speed (m/s) the tyres hold the car like a parked car, not a rolling one.
const HOLD_SPEED := 1.5
const HOLD_DAMPING := 0.75
## Seconds the brake must be held at rest before reverse engages.
const REVERSE_DELAY := 0.22
const MIN_SHIFT_GAP := 0.38
const SHIFT_UP_GENTLE := 2300.0
const SHIFT_DOWN_GENTLE := 1250.0
const SHIFT_DOWN_HARD := 4200.0

const LAYER_WORLD := 1
const LAYER_PROPS := 2
const LAYER_VEHICLES := 4

signal impact(strength: float, at_local: Vector3)
signal gear_changed(gear: int, direction: int)
signal params_applied

## What the driver is asking for. The player, tests and traffic all write to this.
var controls: Controls = Controls.new()
## Handling values, keyed as in the schema.
var params: Dictionary = {}
var wheels: Array = []

# --- Readouts (written every tick, read by the screen, camera, sound and tests) --------
## Speed along the car's nose in m/s; negative when rolling backwards.
var forward_speed: float = 0.0
## Speed over the ground in m/s.
var ground_speed: float = 0.0
var engine_rpm: float = 800.0
## Current forward gear, 1-based. See `gear_direction` for reverse.
var gear: int = 1
## +1 driving forwards, -1 reversing.
var gear_direction: int = 1
## Acceleration in g: x to the right, y up, z towards the rear.
var accel_g: Vector3 = Vector3.ZERO
## How far the rear axle is travelling sideways, radians; positive when the tail is out to the right.
var rear_slide_angle: float = 0.0
## Mean steering angle of the front wheels, radians; positive is right.
var steer_angle: float = 0.0
var throttle_applied: float = 0.0
var brake_applied: float = 0.0
## 0..1 while the engine is being reined in by traction or stability control.
var power_cut: float = 0.0
var wheels_on_ground: int = 0
## True while any anti-lock, traction or stability system is stepping in.
var aids_active: bool = false

# --- Wear (builds up over a run; `repair` clears it) -----------------------------------
var brake_heat: float = 0.0
var engine_health: float = 1.0
var knocks: int = 0

## True while nobody is in it: the handbrake is on, the engine is off and it ignores its controls.
var parked: bool = false

# --- Lights -----------------------------------------------------------------------------
var headlights_on: bool = false
## -1 left, 0 off, +1 right.
var indicator: int = 0

# --- Cached handling values ------------------------------------------------------------
var _gravity: float = 9.8
var _wheelbase: float = 2.9
var _track: float = 1.58
var _radius: float = 0.34
var _spring: Array[float] = [30000.0, 31000.0]
var _damp_bump: Array[float] = [2500.0, 2400.0]
var _damp_rebound: Array[float] = [5400.0, 5200.0]
var _arb: Array[float] = [17000.0, 9000.0]
var _bump_travel: float = 0.085
var _droop_travel: float = 0.105
var _grip: float = 1.06
var _grip_axle: Array[float] = [1.0, 1.0]
var _grip_long: float = 1.0
var _grip_side: float = 0.95
var _wet_grip: float = 0.72
var _slide_grip: float = 0.86
var _slide_onset: float = 2.2
var _peak_tan: float = 0.14
var _peak_ratio: float = 0.11
var _curve_shape: float = 2.3
var _load_sensitivity: float = 0.1
var _relax_side: float = 0.45
var _relax_long: float = 0.22
var _rolling: float = 0.013
var _drive_layout: int = 0
var _peak_torque: float = 400.0
var _redline: float = 6500.0
var _idle_rpm: float = 800.0
var _stall_rpm: float = 2300.0
var _launch_boost: float = 0.6
var _engine_inertia: float = 0.22
var _engine_braking: float = 60.0
var _gear_ratios: Array[float] = [4.71, 3.14, 2.11, 1.67, 1.29, 1.0, 0.84, 0.67]
var _reverse_ratio: float = 3.3
var _final_drive: float = 3.15
var _shift_time: float = 0.2
var _efficiency: float = 0.9
var _diff_lock: float = 0.3
var _top_speed: float = 69.4
var _torque_curve: Array = []
var _brake_torque: float = 7200.0
var _brake_bias: float = 0.64
var _handbrake_torque: float = 3600.0
var _abs: bool = true
var _brake_fade: float = 0.35
var _steer_lock: float = 0.61
var _steer_speed: float = 2.8
var _steer_speed_keys: float = 1.7
var _steer_return_keys: float = 2.6
var _steer_limit_g: float = 1.25
var _steer_slip_allowance: float = 0.105
var _steer_curve: float = 1.5
var _ackermann: float = 0.6
var _countersteer: float = 0.5
var _traction_control: float = 0.35
var _stability_control: float = 0.3
var _drag_area: float = 0.69
var _side_drag_area: float = 2.4
var _wear_rate: float = 1.0
var _wear_pull: float = 0.028

# --- Working state ---------------------------------------------------------------------
var _ray: PhysicsRayQueryParameters3D
var _surface_cache: Dictionary = {}
var _driven: Array = []
var _throttle_cmd: float = 0.0
var _brake_cmd: float = 0.0
var _reverse_wait: float = 0.0
var _shift_timer: float = 0.0
var _since_shift: float = 10.0
var _coupling: float = 0.0
var _tc_cut: float = 0.0
var _esp_cut: float = 0.0
var _slide_growth: float = 0.0
var _esp_torque: Array[float] = [0.0, 0.0, 0.0, 0.0]
var _prev_velocity: Vector3 = Vector3.ZERO
var _safe_transform: Transform3D = Transform3D.IDENTITY
var _has_safe: bool = false
var _safe_timer: float = 0.0
var _upside_down_time: float = 0.0
var _indicator_turn: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _visual: Node3D = null
var _shapes: Array[CollisionShape3D] = []


func _ready() -> void:
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	_rng.seed = 20260317
	collision_layer = LAYER_VEHICLES
	collision_mask = LAYER_WORLD | LAYER_PROPS | LAYER_VEHICLES
	can_sleep = false
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 8
	# The project applies a default drag to every body; the car models its own.
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	var material: PhysicsMaterial = PhysicsMaterial.new()
	material.friction = 0.35
	material.bounce = 0.02
	physics_material_override = material
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = LAYER_WORLD
	_ray.exclude = [get_rid()]
	_ray.hit_back_faces = false
	if params.is_empty():
		params = Handling.load_values(Schema.VEHICLE, Schema.entries())
	_build_wheels()
	_build_collision()
	apply_params()
	_safe_transform = global_transform


## Re-reads `params` into the running car. Call after changing any value.
func apply_params() -> void:
	var p: Dictionary = params
	mass = float(p["mass"])
	_wheelbase = float(p["wheelbase"])
	_track = float(p["track"])
	_radius = float(p["wheel_radius"])
	var weight_front: float = float(p["weight_front"])
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0.0, float(p["com_height"]), -(weight_front - 0.5) * _wheelbase)
	inertia = Vector3(float(p["inertia_pitch"]), float(p["inertia_yaw"]), float(p["inertia_roll"]))

	_spring = [float(p["spring_front"]) * 1000.0, float(p["spring_rear"]) * 1000.0]
	_damp_bump = [float(p["damper_bump_front"]), float(p["damper_bump_rear"])]
	_damp_rebound = [float(p["damper_rebound_front"]), float(p["damper_rebound_rear"])]
	_arb = [float(p["arb_front"]) * 1000.0, float(p["arb_rear"]) * 1000.0]
	_bump_travel = float(p["bump_travel"])
	_droop_travel = float(p["droop_travel"])

	_grip = float(p["grip"])
	_grip_axle = [float(p["grip_front"]), float(p["grip_rear"])]
	_grip_long = float(p["grip_braking"])
	_grip_side = float(p["grip_cornering"])
	_wet_grip = float(p["wet_grip"])
	_slide_grip = float(p["slide_grip"])
	_slide_onset = float(p["slide_onset"])
	_peak_tan = tan(deg_to_rad(float(p["peak_slip_angle"])))
	_peak_ratio = float(p["peak_slip_ratio"])
	_curve_shape = float(p["curve_shape"])
	_load_sensitivity = float(p["load_sensitivity"])
	_relax_side = float(p["relax_side"])
	_relax_long = float(p["relax_long"])
	_rolling = float(p["rolling_resistance"])

	_drive_layout = int(p["drive_layout"])
	_peak_torque = float(p["peak_torque"])
	_redline = float(p["redline"])
	_idle_rpm = float(p["idle_rpm"])
	_stall_rpm = float(p["stall_rpm"])
	_launch_boost = float(p["launch_boost"])
	_engine_inertia = float(p["engine_inertia"])
	_engine_braking = float(p["engine_braking"])
	_gear_ratios.clear()
	for ratio: Variant in p["gear_ratios"]:
		_gear_ratios.append(float(ratio))
	if _gear_ratios.is_empty():
		_gear_ratios.append(3.0)
	gear = clampi(gear, 1, _gear_ratios.size())
	_reverse_ratio = float(p["reverse_ratio"])
	_final_drive = float(p["final_drive"])
	_shift_time = float(p["shift_time"])
	_efficiency = float(p["drivetrain_efficiency"])
	_diff_lock = float(p["diff_lock"])
	_top_speed = float(p["top_speed"]) / 3.6
	_torque_curve = p["torque_curve"]

	_brake_torque = float(p["brake_torque"])
	_brake_bias = float(p["brake_bias"])
	_handbrake_torque = float(p["handbrake_torque"])
	_abs = float(p["abs"]) > 0.5
	_brake_fade = float(p["brake_fade"])

	_steer_lock = deg_to_rad(float(p["steer_lock"]))
	_steer_speed = float(p["steer_speed"])
	_steer_speed_keys = float(p["steer_speed_keys"])
	_steer_return_keys = float(p["steer_return_keys"])
	_steer_limit_g = float(p["steer_limit_g"])
	_steer_slip_allowance = deg_to_rad(float(p["steer_slip_allowance"]))
	_steer_curve = float(p["steer_curve"])
	_ackermann = float(p["ackermann"])
	_countersteer = float(p["countersteer_assist"])
	_traction_control = float(p["traction_control"])
	_stability_control = float(p["stability_control"])
	_drag_area = float(p["drag_area"])
	_side_drag_area = float(p["side_drag_area"])
	_wear_rate = float(p["wear_rate"])
	_wear_pull = deg_to_rad(float(p["wear_pull"]))

	_layout_wheels(weight_front)
	_layout_collision()
	params_applied.emit()


## Loads the handling file again, discarding unsaved changes.
func reload_params() -> void:
	params = Handling.load_values(Schema.VEHICLE, Schema.entries())
	apply_params()


## Puts the car down at `where`, standing still.
func place(where: Transform3D) -> void:
	global_transform = where
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_prev_velocity = Vector3.ZERO
	for w: Wheel in wheels:
		w.reset_motion()
	gear = 1
	gear_direction = 1
	_shift_timer = 0.0
	_tc_cut = 0.0
	_esp_cut = 0.0
	steer_angle = 0.0
	_safe_transform = where
	_has_safe = false
	_upside_down_time = 0.0
	reset_physics_interpolation()


## Returns the car to the last place it was driving normally, back on its wheels.
func recover() -> void:
	var target: Transform3D = _safe_transform
	target.origin += Vector3.UP * 0.3
	place(target)


## Clears all wear: alignment, brakes and engine.
func repair() -> void:
	for w: Wheel in wheels:
		w.toe_offset = 0.0
	brake_heat = 0.0
	engine_health = 1.0
	knocks = 0


func toggle_headlights() -> void:
	headlights_on = not headlights_on


## Switches an indicator: -1 left, +1 right. Asking for the one already on cancels it.
func set_indicator(direction: int) -> void:
	indicator = 0 if indicator == direction else direction
	_indicator_turn = 0.0


## The node that draws the body and wheels, so the scene can swap the model.
func set_visual(visual: Node3D) -> void:
	_visual = visual


func _physics_process(dt: float) -> void:
	if freeze:
		return
	_read_intent(dt)
	_update_steering(dt)
	_probe_wheels()
	_suspension(dt)
	_drivetrain(dt)
	_brakes(dt)
	_tyres(dt)
	_apply_forces()
	_after_tick(dt)


# =========================================================================================
# Driver intent
# =========================================================================================

func _read_intent(dt: float) -> void:
	if parked:
		controls.clear()
		controls.handbrake = 1.0
	var t: float = clampf(controls.throttle, 0.0, 1.0)
	var b: float = clampf(controls.brake, 0.0, 1.0)
	if gear_direction > 0:
		_throttle_cmd = t
		_brake_cmd = b
		if forward_speed < 0.6 and b > 0.15 and t < 0.1:
			_reverse_wait += dt
			if _reverse_wait >= REVERSE_DELAY:
				_set_direction(-1)
		else:
			_reverse_wait = 0.0
	else:
		_throttle_cmd = b
		_brake_cmd = t
		if forward_speed > -0.6 and t > 0.15 and b < 0.1:
			_reverse_wait += dt
			if _reverse_wait >= REVERSE_DELAY:
				_set_direction(1)
		else:
			_reverse_wait = 0.0
	# Hold the car on a hill when nobody is asking it to move.
	if _throttle_cmd < 0.02 and absf(forward_speed) < 0.4 and wheels_on_ground > 0:
		_brake_cmd = maxf(_brake_cmd, 0.4)
	throttle_applied = _throttle_cmd
	brake_applied = _brake_cmd


func _set_direction(direction: int) -> void:
	gear_direction = direction
	gear = 1
	_reverse_wait = 0.0
	_since_shift = 0.0
	gear_changed.emit(gear, gear_direction)


func _update_steering(dt: float) -> void:
	var speed: float = absf(forward_speed)
	var grip_now: float = _mean_surface_grip()
	# At speed, full stick asks only for as much turn as the tyres could just about hold.
	var reach: float = atan(_wheelbase * _steer_limit_g * _gravity * grip_now / maxf(speed * speed, 1.0))
	var limit: float = minf(_steer_lock, reach + _steer_slip_allowance)
	# When the tail is out the driver gets the lock back to steer into it.
	var slide: float = rear_slide_angle if speed > 3.0 else 0.0
	limit = minf(_steer_lock, limit + absf(slide))

	var stick: float = clampf(controls.steer, -1.0, 1.0)
	var shaped: float = signf(stick) * pow(absf(stick), _steer_curve) if not controls.steer_is_digital else stick
	var target: float = shaped * limit
	# Slide catching: let the front wheels run towards the way the car is actually going.
	var dead: float = atan(_peak_tan) * 0.6
	var excess: float = signf(slide) * maxf(absf(slide) - dead, 0.0)
	target = clampf(target + _countersteer * excess, -_steer_lock, _steer_lock)

	var rate: float
	if controls.steer_is_digital:
		var returning: bool = absf(target) < absf(steer_angle) or signf(target) != signf(steer_angle)
		rate = (_steer_return_keys if returning else _steer_speed_keys) * _steer_lock
	else:
		rate = _steer_speed * _steer_lock
	rate /= 1.0 + speed / 45.0
	# A slide needs quick hands whatever the device.
	rate += absf(excess) * 6.0
	steer_angle = move_toward(steer_angle, target, rate * dt)

	# Inside wheel turns tighter than the outside one.
	var tan_mean: float = tan(steer_angle)
	for w: Wheel in wheels:
		if not w.steered:
			w.steer_angle = 0.0
			continue
		if absf(tan_mean) < 1.0e-4:
			w.steer_angle = steer_angle
			continue
		var turn_radius: float = _wheelbase / tan_mean
		var exact: float = atan(_wheelbase / (turn_radius - w.side * _track * 0.5))
		w.steer_angle = lerpf(steer_angle, exact, _ackermann)


# =========================================================================================
# Road contact and suspension
# =========================================================================================

func _probe_wheels() -> void:
	var xf: Transform3D = global_transform
	var up: Vector3 = xf.basis.y
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	wheels_on_ground = 0
	for w: Wheel in wheels:
		var r: float = w.radius
		var top: float = r + _bump_travel + RAY_HEADROOM
		var rest_drop: float = top - r
		var reach: float = rest_drop + _droop_travel
		var heading: float = w.steer_angle + w.toe_offset
		var fwd_local: Vector3 = Vector3(sin(heading), 0.0, -cos(heading))
		var best: float = INF
		var best_normal: Vector3 = up
		var best_collider: Object = null
		for k: int in FAN.size():
			var offset: float = FAN[k] * r
			var start: Vector3 = xf * (Vector3(w.rest_local.x, top, w.rest_local.z) + fwd_local * offset)
			_ray.from = start
			_ray.to = start - up * (reach + r + 0.05)
			var hit: Dictionary = space.intersect_ray(_ray)
			if hit.is_empty():
				continue
			var n: Vector3 = hit["normal"]
			if k != FAN_CENTRE and n.dot(up) < 0.35:
				continue
			var hub_drop: float = (start - (hit["position"] as Vector3)).dot(up) - sqrt(r * r - offset * offset)
			if hub_drop < best:
				best = hub_drop
				best_normal = n
				best_collider = hit["collider"]
		w.compression_prev = w.compression
		if best <= reach:
			var was_airborne: bool = not w.in_contact
			w.in_contact = true
			w.compression = rest_drop - best
			if was_airborne:
				# Landing: do not read the fall as suspension speed in one tick.
				w.compression_prev = w.compression
				w.normal = best_normal
			else:
				w.normal = w.normal.lerp(best_normal, 0.5).normalized()
			w.surface = _surface_of(best_collider)
			w.surface_grip = Game.surface_grip(w.surface, _wet_grip)
			wheels_on_ground += 1
		else:
			w.in_contact = false
			w.compression = -_droop_travel
			w.normal = up
		w.contact_point = xf * Vector3(w.rest_local.x, w.compression, w.rest_local.z)


func _surface_of(collider: Object) -> StringName:
	if collider == null:
		return &"road"
	var id: int = collider.get_instance_id()
	if _surface_cache.has(id):
		return _surface_cache[id]
	var surface: StringName = StringName(str(collider.get_meta("surface", "road")))
	_surface_cache[id] = surface
	return surface


func _suspension(dt: float) -> void:
	var up: Vector3 = global_transform.basis.y
	for w: Wheel in wheels:
		if not w.in_contact:
			w.load = 0.0
			w.air_time += dt
			continue
		w.air_time = 0.0
		var a: int = w.axle
		var force: float = w.static_load + _spring[a] * w.compression
		# Bump stop: a much stiffer spring over the last few centimetres of travel.
		var into_stop: float = w.compression - (_bump_travel - BUMP_STOP_LENGTH)
		if into_stop > 0.0:
			force += _spring[a] * 8.0 * into_stop + _spring[a] * 120.0 * into_stop * into_stop
			if into_stop > BUMP_STOP_LENGTH + 0.02:
				_hard_landing(w, into_stop)
		# Damper, softer at high shaft speeds like a real one.
		var speed: float = clampf((w.compression - w.compression_prev) / dt, -DAMPER_SPEED_CAP, DAMPER_SPEED_CAP)
		var rate: float = _damp_bump[a] if speed > 0.0 else _damp_rebound[a]
		var slow: float = clampf(speed, -DAMPER_KNEE, DAMPER_KNEE)
		force += rate * (slow + (speed - slow) * DAMPER_FAST_SHARE)
		# Anti-roll bar: resists the two wheels of an axle moving apart.
		var other: Wheel = _axle_partner(w)
		if other != null:
			force += _arb[a] * (w.compression - other.compression)
		force = maxf(force, 0.0)
		# The road pushes along its own normal; the strut carries the share along its axis.
		w.load = force / maxf(w.normal.dot(up), 0.6)


func _axle_partner(w: Wheel) -> Wheel:
	for other: Wheel in wheels:
		if other != w and other.axle == w.axle:
			return other
	return null


# =========================================================================================
# Engine, gearbox and brakes
# =========================================================================================

func _drivetrain(dt: float) -> void:
	_since_shift += dt
	var count: int = _driven.size()
	var mean_spin: float = 0.0
	for w: Wheel in _driven:
		mean_spin += w.spin
	mean_spin /= maxf(float(count), 1.0)
	var ratio: float = (_gear_ratios[gear - 1] if gear_direction > 0 else _reverse_ratio) * _final_drive
	var coupled_rpm: float = absf(mean_spin) * ratio * RAD_S_TO_RPM

	if gear_direction > 0:
		if _shift_timer > 0.0:
			_shift_timer -= dt
		elif _since_shift > MIN_SHIFT_GAP:
			# Gears follow road speed, so a burst of wheelspin does not send the box hunting.
			var road_rpm: float = absf(forward_speed) / _radius * ratio * RAD_S_TO_RPM
			_choose_gear(road_rpm)
			ratio = _gear_ratios[gear - 1] * _final_drive
			coupled_rpm = absf(mean_spin) * ratio * RAD_S_TO_RPM

	# Pulling away, the gearbox lets the engine run faster than the wheels and multiplies
	# its torque, the way a torque converter does.
	var pull_away_rpm: float = lerpf(_idle_rpm, _stall_rpm, _throttle_cmd)
	var rpm: float = maxf(coupled_rpm, pull_away_rpm)
	var slip: float = clampf(1.0 - coupled_rpm / maxf(pull_away_rpm, 1.0), 0.0, 1.0)
	_coupling = 1.0 - slip

	var pedal: float = pow(_throttle_cmd, 1.15)
	var torque: float = _peak_torque * _torque_at(rpm) * pedal * engine_health
	# Soft rev limiter and speed limiter: the push fades out rather than snapping off.
	torque *= clampf((_redline + 100.0 - coupled_rpm) / 300.0, 0.0, 1.0)
	torque *= clampf((_top_speed + 1.0 - absf(forward_speed)) / 2.0, 0.0, 1.0)
	torque *= 1.0 + _launch_boost * slip
	var shifting: bool = _shift_timer > 0.0
	if shifting:
		torque *= 0.15
	power_cut = maxf(_tc_cut, _esp_cut)
	torque *= 1.0 - power_cut

	var wheel_torque: float = torque * ratio * _efficiency * float(gear_direction) / maxf(float(count), 1.0)
	var drag: float = 0.0
	if not shifting:
		drag = _engine_braking * (rpm / _redline) * (1.0 - _throttle_cmd) * _coupling * ratio / maxf(float(count), 1.0)
	var reflected: float = _engine_inertia * ratio * ratio * _coupling * _coupling / maxf(float(count), 1.0)
	for w: Wheel in wheels:
		if w.driven:
			w.drive_torque = wheel_torque
			w.engine_drag = drag
			w.spin_inertia = w.inertia + reflected
		else:
			w.drive_torque = 0.0
			w.engine_drag = 0.0
			w.spin_inertia = w.inertia

	var shown: float = rpm
	if shifting:
		shown = lerpf(engine_rpm, rpm, 0.5)
	engine_rpm = lerpf(engine_rpm, minf(shown, _redline + 150.0), clampf(dt * 14.0, 0.0, 1.0))


func _choose_gear(coupled_rpm: float) -> void:
	var count: int = _gear_ratios.size()
	var up_at: float = lerpf(SHIFT_UP_GENTLE, _redline - 350.0, pow(_throttle_cmd, 1.3))
	var down_at: float = lerpf(SHIFT_DOWN_GENTLE, minf(SHIFT_DOWN_HARD, _redline * 0.65), pow(_throttle_cmd, 2.0))
	var driven_on_ground: bool = false
	for w: Wheel in _driven:
		driven_on_ground = driven_on_ground or w.in_contact
	if coupled_rpm > up_at and gear < count and driven_on_ground:
		_shift_to(gear + 1)
		return
	if gear > 1 and coupled_rpm < down_at:
		# Drop as many gears as the revs allow in one go, so kickdown is one clean change.
		var target: int = gear
		while target > 1:
			var rpm_lower: float = coupled_rpm * _gear_ratios[target - 2] / _gear_ratios[gear - 1]
			if rpm_lower > up_at - 450.0:
				break
			target -= 1
			if rpm_lower > down_at:
				break
		if target != gear:
			_shift_to(target)


func _shift_to(target: int) -> void:
	gear = target
	_shift_timer = _shift_time
	_since_shift = 0.0
	gear_changed.emit(gear, gear_direction)


func _torque_at(rpm: float) -> float:
	var curve: Array = _torque_curve
	var n: int = curve.size()
	if n == 0:
		return 1.0
	if rpm <= float(curve[0][0]):
		return float(curve[0][1])
	for i: int in range(1, n):
		var hi_rpm: float = float(curve[i][0])
		if rpm <= hi_rpm:
			var lo_rpm: float = float(curve[i - 1][0])
			var t: float = (rpm - lo_rpm) / maxf(hi_rpm - lo_rpm, 1.0)
			return lerpf(float(curve[i - 1][1]), float(curve[i][1]), t)
	return float(curve[n - 1][1])


func _brakes(dt: float) -> void:
	var fade: float = 1.0 - _brake_fade * smoothstep(0.6, 1.2, brake_heat)
	var total: float = _brake_torque * _brake_cmd * fade
	var front_each: float = total * _brake_bias * 0.5
	var rear_each: float = total * (1.0 - _brake_bias) * 0.5
	var handbrake_each: float = _handbrake_torque * clampf(controls.handbrake, 0.0, 1.0) * 0.5
	var moving: bool = ground_speed > 2.5
	var any_abs: bool = false
	for i: int in wheels.size():
		var w: Wheel = wheels[i]
		var foot: float = front_each if w.axle == 0 else rear_each
		if _abs and moving and _brake_cmd > 0.02 and w.in_contact:
			# Anti-lock: let the wheel go when it starts to drag, bring the brake back when it rolls.
			var dragging: float = -w.slip_ratio * signf(forward_speed)
			if dragging > _peak_ratio * 1.25:
				w.abs_release = maxf(w.abs_release - 16.0 * dt, 0.04)
				any_abs = true
			else:
				w.abs_release = minf(w.abs_release + 6.0 * dt, 1.0)
		else:
			w.abs_release = minf(w.abs_release + 6.0 * dt, 1.0)
		w.brake_torque = foot * w.abs_release + _esp_torque[i]
		if w.has_handbrake:
			w.brake_torque += handbrake_each
	_stability(dt)
	aids_active = any_abs or power_cut > 0.05 or _esp_torque.max() > 50.0

	# Heat builds with hard stops from speed and bleeds away in the airflow.
	if _brake_fade > 0.0 and _wear_rate > 0.0:
		brake_heat += _brake_cmd * (ground_speed / 40.0) * 0.11 * _wear_rate * dt
		brake_heat = maxf(brake_heat - 0.022 * (1.0 + ground_speed / 20.0) * dt, 0.0)
		brake_heat = minf(brake_heat, 1.6)


## Stability control: as the tail swings out past a set angle, ease the engine and brake
## the outside front wheel, as a real system does. Small slides are left alone, so the
## car can still be steered on the throttle.
func _stability(dt: float) -> void:
	for i: int in 4:
		_esp_torque[i] = 0.0
	var wanted: float = 0.0
	if _stability_control > 0.0 and ground_speed > 6.0 and wheels.size() >= 4 and controls.handbrake < 0.3:
		var start: float = deg_to_rad(lerpf(24.0, 5.0, _stability_control))
		var span: float = deg_to_rad(lerpf(24.0, 7.0, _stability_control))
		# Look a little ahead: a slide that is growing fast is caught sooner.
		var ahead: float = absf(rear_slide_angle) + maxf(_slide_growth, 0.0) * 0.3
		wanted = clampf((ahead - start) / span, 0.0, 1.0)
		# Tail out to the right needs a push to the right at the nose: brake the right front.
		var index: int = 1 if rear_slide_angle > 0.0 else 0
		_esp_torque[index] = wanted * _stability_control * 3600.0
	_esp_cut = move_toward(_esp_cut, wanted, (10.0 if wanted > _esp_cut else 2.5) * dt)


# =========================================================================================
# Tyres
# =========================================================================================

func _tyres(dt: float) -> void:
	var h: float = dt / float(SUBSTEPS)
	var com: Vector3 = global_transform * center_of_mass
	var v_body: Vector3 = linear_velocity
	var w_body: Vector3 = angular_velocity
	var count: int = wheels.size()

	# Per-wheel values that hold for the whole tick.
	var fwd: Array[Vector3] = []
	var side: Array[Vector3] = []
	var v_long: Array[float] = []
	var v_side: Array[float] = []
	var grip_peak: Array[float] = []
	var acc_long: Array[float] = []
	var acc_side: Array[float] = []
	fwd.resize(count)
	side.resize(count)
	v_long.resize(count)
	v_side.resize(count)
	grip_peak.resize(count)
	acc_long.resize(count)
	acc_side.resize(count)
	var basis: Basis = global_transform.basis
	for i: int in count:
		var w: Wheel = wheels[i]
		var heading: float = w.steer_angle + w.toe_offset
		var wheel_fwd: Vector3 = basis * Vector3(sin(heading), 0.0, -cos(heading))
		var n: Vector3 = w.normal
		var f: Vector3 = wheel_fwd - n * wheel_fwd.dot(n)
		f = f.normalized() if f.length_squared() > 1.0e-6 else wheel_fwd
		fwd[i] = f
		side[i] = f.cross(n)
		var v: Vector3 = v_body + w_body.cross(w.contact_point - com)
		v_long[i] = v.dot(f)
		v_side[i] = v.dot(side[i])
		grip_peak[i] = _grip * _grip_axle[w.axle] * w.surface_grip * Tyre.load_factor(w.load, w.static_load, _load_sensitivity)
		acc_long[i] = 0.0
		acc_side[i] = 0.0

	for step: int in SUBSTEPS:
		# Limited-slip differential: resists the two driven wheels of an axle turning at different speeds.
		if _diff_lock > 0.0:
			_apply_diff_lock(h)
		for i: int in count:
			var w: Wheel = wheels[i]
			var spin_inertia: float = w.spin_inertia
			var force_long: float = 0.0
			var force_side: float = 0.0
			if w.in_contact and w.load > 0.0:
				var roll: float = w.spin * w.radius
				var slip_long: float = v_long[i] - roll
				var slip_side: float = v_side[i]
				var rolling: float = absf(roll)
				# The tread stretches against the slip and is renewed as the wheel rolls.
				var kx: float = rolling / _relax_long
				var ky: float = rolling / _relax_side
				var ex: float = exp(-kx * h)
				var ey: float = exp(-ky * h)
				w.stretch.x = w.stretch.x * ex - slip_long * ((1.0 - ex) / kx if kx > 1.0e-3 else h)
				w.stretch.y = w.stretch.y * ey - slip_side * ((1.0 - ey) / ky if ky > 1.0e-3 else h)
				var peak_x: float = _relax_long * _peak_ratio
				var peak_y: float = _relax_side * _peak_tan
				var sx: float = w.stretch.x / peak_x
				var sy: float = w.stretch.y / peak_y
				var s: float = sqrt(sx * sx + sy * sy)
				if s > 1.0:
					# The tread can only stretch so far; past that it slides.
					w.stretch /= s
					sx /= s
					sy /= s
					s = 1.0
				# How far past the peak the tyre is, from the speeds themselves.
				var ref: float = maxf(maxf(absf(v_long[i]), rolling), 2.0)
				var kin_x: float = slip_long / (ref * _peak_ratio)
				var kin_y: float = slip_side / (ref * _peak_tan)
				var past: float = sqrt(kin_x * kin_x + kin_y * kin_y)
				var limit: float = grip_peak[i] * w.load * Tyre.falloff(past, _slide_grip, _slide_onset)
				var pull: float = limit * Tyre.rise(s, _curve_shape)
				if s > 1.0e-6:
					force_long = pull * sx / s * _grip_long
					force_side = pull * sy / s * _grip_side
				# Nearly stopped, the tyre is a damped spring that holds the car still.
				var hold: float = 1.0 / (1.0 + (rolling / HOLD_SPEED) * (rolling / HOLD_SPEED))
				if hold > 0.02:
					var share: float = w.load / _gravity
					var stiff_x: float = grip_peak[i] * w.load * _curve_shape / peak_x
					var stiff_y: float = grip_peak[i] * w.load * _curve_shape / peak_y
					force_long -= 2.0 * HOLD_DAMPING * sqrt(stiff_x * share) * slip_long * hold
					force_side -= 2.0 * HOLD_DAMPING * sqrt(stiff_y * share) * slip_side * hold
				var total: float = sqrt(force_long * force_long + force_side * force_side)
				var cap: float = limit * maxf(_grip_long, _grip_side)
				if total > cap and total > 0.0:
					force_long *= cap / total
					force_side *= cap / total
			else:
				w.stretch *= 0.8
			# Spin: engine torque in, tyre reaction out, then brakes and drag as friction.
			w.spin += (w.drive_torque - force_long * w.radius) / spin_inertia * h
			var friction: float = w.brake_torque + w.engine_drag + _rolling * w.load * w.radius
			var slow: float = friction / spin_inertia * h
			if absf(w.spin) <= slow:
				w.spin = 0.0
			else:
				w.spin -= signf(w.spin) * slow
			acc_long[i] += force_long
			acc_side[i] += force_side

	for i: int in count:
		var w: Wheel = wheels[i]
		w.force_long = acc_long[i] / float(SUBSTEPS)
		w.force_side = acc_side[i] / float(SUBSTEPS)
		w.roll_dir = fwd[i]
		w.side_dir = side[i]
		w.spin_angle = wrapf(w.spin_angle + w.spin * dt, -PI, PI)
		if w.in_contact:
			var ref: float = maxf(absf(v_long[i]), 1.0)
			w.slip_ratio = (w.spin * w.radius - v_long[i]) / ref
			w.slip_angle = atan2(v_side[i], maxf(absf(v_long[i]), 0.5))
			var nx: float = w.slip_ratio / _peak_ratio
			var ny: float = tan(w.slip_angle) / _peak_tan
			w.slip_total = sqrt(nx * nx + ny * ny) if ground_speed > 1.0 else 0.0
		else:
			w.slip_ratio = 0.0
			w.slip_angle = 0.0
			w.slip_total = 0.0
	_traction_control_step(dt, v_long)


func _apply_diff_lock(h: float) -> void:
	for axle: int in 2:
		var left: Wheel = null
		var right: Wheel = null
		for w: Wheel in _driven:
			if w.axle == axle:
				if w.side < 0.0:
					left = w
				else:
					right = w
		if left == null or right == null:
			continue
		var gap: float = left.spin - right.spin
		if absf(gap) < 1.0e-4:
			continue
		var inv: float = 1.0 / left.spin_inertia + 1.0 / right.spin_inertia
		var limit: float = _diff_lock * (absf(left.drive_torque) + absf(right.drive_torque) + 300.0)
		# Never more than would bring the two wheels level within this step.
		var torque: float = clampf(_diff_lock * 1500.0 * gap, -limit, limit)
		torque = clampf(torque, -absf(gap) / (h * inv), absf(gap) / (h * inv))
		left.spin -= torque / left.spin_inertia * h
		right.spin += torque / right.spin_inertia * h


func _traction_control_step(dt: float, v_long: Array[float]) -> void:
	if _traction_control <= 0.0:
		_tc_cut = maxf(_tc_cut - 4.0 * dt, 0.0)
		return
	var worst: float = 0.0
	for i: int in wheels.size():
		var w: Wheel = wheels[i]
		if not w.driven or not w.in_contact:
			continue
		var roll: float = w.spin * w.radius * float(gear_direction)
		var road: float = v_long[i] * float(gear_direction)
		worst = maxf(worst, (roll - road) / maxf(absf(road), 2.0))
	var allowed: float = _peak_ratio * lerpf(9.0, 1.15, _traction_control)
	if worst > allowed and _throttle_cmd > 0.05:
		_tc_cut = minf(_tc_cut + (worst - allowed) / allowed * 5.0 * dt + 1.5 * dt, 0.92)
	else:
		_tc_cut = maxf(_tc_cut - 2.5 * dt, 0.0)


# =========================================================================================
# Forces on the body
# =========================================================================================

func _apply_forces() -> void:
	var origin: Vector3 = global_position
	for w: Wheel in wheels:
		if not w.in_contact:
			continue
		apply_force(w.normal * w.load + w.roll_dir * w.force_long + w.side_dir * w.force_side, w.contact_point - origin)
	# Air: far more drag sideways than head-on.
	var basis: Basis = global_transform.basis
	var v: Vector3 = linear_velocity
	var v_fwd: float = v.dot(-basis.z)
	var v_right: float = v.dot(basis.x)
	var v_up: float = v.dot(basis.y)
	var drag: Vector3 = Vector3.ZERO
	drag += -basis.z * (-0.5 * AIR_DENSITY * _drag_area * absf(v_fwd) * v_fwd)
	drag += basis.x * (-0.5 * AIR_DENSITY * _side_drag_area * absf(v_right) * v_right)
	drag += basis.y * (-0.5 * AIR_DENSITY * _side_drag_area * 1.5 * absf(v_up) * v_up)
	apply_central_force(drag)


func _after_tick(dt: float) -> void:
	var basis: Basis = global_transform.basis
	var v: Vector3 = linear_velocity
	forward_speed = v.dot(-basis.z)
	ground_speed = Vector2(v.dot(-basis.z), v.dot(basis.x)).length()
	var accel: Vector3 = (v - _prev_velocity) / dt
	_prev_velocity = v
	var local_accel: Vector3 = basis.inverse() * accel / _gravity
	accel_g = accel_g.lerp(local_accel, clampf(dt * 8.0, 0.0, 1.0))

	# How far sideways the rear axle is travelling.
	var com: Vector3 = global_transform * center_of_mass
	var rear: Vector3 = global_transform * Vector3(0.0, _radius, _wheelbase * 0.5)
	var v_rear: Vector3 = v + angular_velocity.cross(rear - com)
	var rear_long: float = v_rear.dot(-basis.z)
	var rear_side: float = v_rear.dot(basis.x)
	var slide_before: float = absf(rear_slide_angle)
	if absf(rear_long) > 2.0 and wheels_on_ground >= 2:
		rear_slide_angle = atan2(rear_side, absf(rear_long))
	else:
		rear_slide_angle = move_toward(rear_slide_angle, 0.0, dt * 2.0)
	_slide_growth = lerpf(_slide_growth, (absf(rear_slide_angle) - slide_before) / dt, clampf(dt * 12.0, 0.0, 1.0))

	# Indicators cancel themselves after a turn in their direction.
	if indicator != 0:
		var yaw_right: float = -angular_velocity.dot(basis.y)
		_indicator_turn += yaw_right * float(indicator) * dt
		if _indicator_turn > 0.9 and absf(steer_angle) < 0.05:
			indicator = 0

	# Remember where the car was last driving normally, for `recover`.
	var upright: bool = basis.y.dot(Vector3.UP) > 0.85
	_safe_timer += dt
	if upright and wheels_on_ground == wheels.size() and _safe_timer > 0.5 and ground_speed < 45.0 and absf(rear_slide_angle) < 0.2:
		var on_road: bool = true
		for w: Wheel in wheels:
			on_road = on_road and (w.surface == &"road" or w.surface == &"pavement")
		if on_road:
			_safe_timer = 0.0
			_has_safe = true
			var yaw: float = atan2(-basis.z.x, -basis.z.z)
			_safe_transform = Transform3D(Basis(Vector3.UP, yaw + PI), global_position)
			_safe_transform.basis = Basis.looking_at(Vector3(-basis.z.x, 0.0, -basis.z.z).normalized(), Vector3.UP)
	if basis.y.dot(Vector3.UP) < 0.2 and ground_speed < 2.0:
		_upside_down_time += dt
	else:
		_upside_down_time = 0.0
	# Out of the world: put it back.
	if _has_safe and global_position.y < _safe_transform.origin.y - 40.0:
		recover()

	if _visual != null and _visual.has_method(&"sync"):
		_visual.call(&"sync", self)


## True when the car has been on its roof or side, stopped, for a few seconds.
func is_stranded() -> bool:
	return _upside_down_time > 2.5


func _mean_surface_grip() -> float:
	var total: float = 0.0
	var n: int = 0
	for w: Wheel in wheels:
		if w.in_contact:
			total += w.surface_grip
			n += 1
	return total / float(n) if n > 0 else 1.0


# =========================================================================================
# Wear
# =========================================================================================

func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _wear_rate <= 0.0 and impact.get_connections().is_empty():
		return
	var worst: float = 0.0
	var where: Vector3 = Vector3.ZERO
	for i: int in state.get_contact_count():
		var jolt: float = state.get_contact_impulse(i).length() / mass
		if jolt > worst:
			worst = jolt
			where = to_local(state.get_contact_local_position(i))
	if worst < 1.2:
		return
	var strength: float = clampf((worst - 1.2) / 9.0, 0.0, 1.0)
	impact.emit(strength, where)
	if _wear_rate <= 0.0:
		return
	knocks += 1
	# The wheel nearest the hit is knocked out of line.
	var nearest: Wheel = null
	var nearest_d: float = INF
	for w: Wheel in wheels:
		var d: float = Vector2(w.rest_local.x - where.x, w.rest_local.z - where.z).length_squared()
		if d < nearest_d:
			nearest_d = d
			nearest = w
	if nearest != null:
		_knock_wheel(nearest, strength)
	if where.z < -_wheelbase * 0.3:
		engine_health = maxf(engine_health - strength * 0.08 * _wear_rate, 0.72)


func _hard_landing(w: Wheel, depth: float) -> void:
	if _wear_rate <= 0.0:
		return
	var speed: float = (w.compression - w.compression_prev) * float(Engine.physics_ticks_per_second)
	if speed > 1.6:
		_knock_wheel(w, clampf(depth * 4.0, 0.05, 0.5))


func _knock_wheel(w: Wheel, strength: float) -> void:
	var direction: float = 1.0 if _rng.randf() > 0.5 else -1.0
	if absf(w.toe_offset) > 1.0e-4:
		# A bent wheel mostly bends further the same way.
		direction = signf(w.toe_offset) if _rng.randf() > 0.25 else -signf(w.toe_offset)
	var step: float = strength * _wear_rate * _wear_pull * 0.7
	w.toe_offset = clampf(w.toe_offset + direction * step, -_wear_pull, _wear_pull)


## 0 (fresh) to 1 (as worn as it gets) for each thing that wears.
func wear_report() -> Dictionary:
	var worst_toe: float = 0.0
	for w: Wheel in wheels:
		worst_toe = maxf(worst_toe, absf(w.toe_offset))
	return {
		"alignment": worst_toe / maxf(_wear_pull, 1.0e-5),
		"brakes": smoothstep(0.6, 1.2, brake_heat),
		"engine": (1.0 - engine_health) / 0.28,
		"knocks": knocks,
	}


# =========================================================================================
# Construction
# =========================================================================================

func _build_wheels() -> void:
	wheels.clear()
	# Front left, front right, rear left, rear right.
	for i: int in 4:
		var w: Wheel = Wheel.new()
		w.axle = 0 if i < 2 else 1
		w.side = -1.0 if i % 2 == 0 else 1.0
		w.steered = w.axle == 0
		w.has_handbrake = w.axle == 1
		wheels.append(w)


func _layout_wheels(weight_front: float) -> void:
	_driven.clear()
	for w: Wheel in wheels:
		w.radius = _radius
		var z: float = -_wheelbase * 0.5 if w.axle == 0 else _wheelbase * 0.5
		w.rest_local = Vector3(w.side * _track * 0.5, 0.0, z)
		var share: float = weight_front if w.axle == 0 else 1.0 - weight_front
		w.static_load = mass * _gravity * share * 0.5
		w.driven = (_drive_layout == Schema.DRIVE_ALL
			or (_drive_layout == Schema.DRIVE_REAR and w.axle == 1)
			or (_drive_layout == Schema.DRIVE_FRONT and w.axle == 0))
		if w.driven:
			_driven.append(w)
		w.spin_inertia = maxf(w.spin_inertia, w.inertia)


func _build_collision() -> void:
	for i: int in 2:
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.shape = ConvexPolygonShape3D.new()
		add_child(shape)
		_shapes.append(shape)


## Two convex pieces: the lower body with its corners cut off so it glances along walls,
## and the cabin on top. The underside sits well clear of the road so kerbs never snag it.
func _layout_collision() -> void:
	if _shapes.size() < 2:
		return
	var half_w: float = _track * 0.5 + 0.13
	var front: float = -(_wheelbase * 0.5 + 0.88)
	var back: float = _wheelbase * 0.5 + 1.05
	var cut: float = 0.32
	var low: float = 0.23
	var high: float = 0.86
	var hull: PackedVector3Array = PackedVector3Array()
	for y: float in [low, high]:
		hull.append(Vector3(-half_w + cut, y, front))
		hull.append(Vector3(half_w - cut, y, front))
		hull.append(Vector3(half_w, y, front + cut))
		hull.append(Vector3(half_w, y, back - cut))
		hull.append(Vector3(half_w - cut, y, back))
		hull.append(Vector3(-half_w + cut, y, back))
		hull.append(Vector3(-half_w, y, back - cut))
		hull.append(Vector3(-half_w, y, front + cut))
	(_shapes[0].shape as ConvexPolygonShape3D).points = hull
	var cabin: PackedVector3Array = PackedVector3Array()
	var cab_w: float = half_w - 0.16
	var roof_w: float = half_w - 0.30
	var cab_front: float = front + 1.55
	var cab_back: float = back - 0.95
	for x: float in [-1.0, 1.0]:
		cabin.append(Vector3(x * cab_w, high, cab_front))
		cabin.append(Vector3(x * cab_w, high, cab_back))
		cabin.append(Vector3(x * roof_w, 1.40, cab_front + 0.75))
		cabin.append(Vector3(x * roof_w, 1.40, cab_back - 0.55))
	(_shapes[1].shape as ConvexPolygonShape3D).points = cabin
