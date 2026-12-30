extends CharacterBody3D
## Someone on foot, with their own ground-following and momentum.
##
## The body is a capsule that floats a step's height above the ground, so a kerb never
## touches it. A fan of rays under the feet finds the ground, and the body rises onto a
## step or settles off one at a set rate instead of jumping there. Walls and vehicles stop
## the capsule and it slides along them. Speed builds and fades at rates from
## res://handling/foot.json, so there is weight in a change of direction without the
## controls feeling slow.
##
## Axes: forward is -Z, right is +X, up is +Y. The origin is on the ground between the
## feet. Headings are in radians clockwise from north, as everywhere else.

const Handling := preload("res://src/vehicles/handling.gd")
const Schema := preload("res://src/foot/foot_schema.gd")
const Controls := preload("res://src/foot/foot_controls.gd")

const LAYER_WORLD := 1
const LAYER_PROPS := 2
const LAYER_VEHICLES := 4
const LAYER_PEOPLE := 16

const RADIUS := 0.27
const HEIGHT := 1.80
## Where the rays that feel for the ground start and how far below the feet they reach.
const FEEL_FROM := 0.95
const FEEL_BELOW := 0.45
## Feelers round the feet: the middle, then a ring the capsule keeps clear of walls.
const FEELERS: Array[Vector2] = [Vector2.ZERO, Vector2(0.15, 0.0), Vector2(-0.15, 0.0), Vector2(0.0, 0.15), Vector2(0.0, -0.15)]
## Below this speed they are standing still.
const STILL := 0.12
## Where in the stride a first step begins: the left foot down, the right one just leaving.
const SETTING_OFF := 0.12
## How many more steps a minute it takes to go sideways or backwards at the same speed.
const OFF_THE_NOSE := 1.22

## A foot coming down: 0 left, 1 right. `strength` is 0 to 1.
signal stepped(foot: int, ground: StringName, strength: float)
signal jumped
signal landed(drop_speed: float)
signal params_applied

## What the person is asking for. The player and the tests both write to this.
var controls: Controls = Controls.new()
## Handling values, keyed as in the schema.
var params: Dictionary = {}

# --- Readouts ------------------------------------------------------------------------------
## Speed over the ground, m/s.
var speed: float = 0.0
## Velocity relative to the way the body faces: x to the right, y forwards.
var move_local: Vector2 = Vector2.ZERO
var grounded: bool = true
## What is underfoot.
var ground: StringName = &"road"
## Where they are looking: heading in radians, and pitch (positive looks up).
var look_yaw: float = 0.0
var look_pitch: float = 0.0
## Which way the body faces.
var facing: float = 0.0
## One full stride (two steps) runs from 0 to 1. The left foot lands at 0, the right at 0.5.
var gait_phase: float = 0.0
## Steps a minute right now.
var cadence: float = 0.0
## True while the weapon is up and they move without turning the body away from the view.
var squared_up: bool = false
## True while the over-the-shoulder view is wanted.
var aiming: bool = false
## Set while they are inside a vehicle: no body, no movement.
var seated: bool = false
## Highest speed since `reset_readouts`.
var top_speed: float = 0.0

var _gravity: float = 9.8
var _vertical: float = 0.0
var _shape: CollisionShape3D = null
var _ray: PhysicsRayQueryParameters3D = null
var _ground_y: float = 0.0
var _ground_found: bool = false
var _jump_held: bool = false
var _surface_cache: Dictionary = {}

var _walk: float = 1.55
var _jog: float = 3.6
var _sprint: float = 6.5
var _aim_speed: float = 1.9
var _backward: float = 0.72
var _accel: float = 10.5
var _sprint_accel: float = 5.5
var _braking: float = 14.0
var _turn: float = 22.0
var _facing_rate: float = 10.8
var _air_control: float = 0.15
var _step_height: float = 0.32
var _step_rate: float = 2.6
var _slope_cos: float = 0.74
var _jump_height: float = 0.48
var _fall_gravity: float = 1.35
var _steps: Array[float] = [118.0, 168.0, 232.0]


func _ready() -> void:
	_gravity = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	collision_layer = LAYER_PEOPLE
	collision_mask = LAYER_WORLD | LAYER_PROPS | LAYER_VEHICLES
	# The body finds the ground itself and does its own sliding along walls.
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	_shape = CollisionShape3D.new()
	_shape.shape = CapsuleShape3D.new()
	add_child(_shape)
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = LAYER_WORLD | LAYER_PROPS | LAYER_VEHICLES
	_ray.exclude = [get_rid()]
	_ray.hit_back_faces = false
	if params.is_empty():
		params = Handling.load_values(Schema.VEHICLE, Schema.entries())
	apply_params()


## Re-reads `params` into the running body. Call after changing any value.
func apply_params() -> void:
	_walk = float(params["walk_speed"])
	_jog = maxf(float(params["jog_speed"]), _walk + 0.1)
	_sprint = maxf(float(params["sprint_speed"]), _jog + 0.1)
	_aim_speed = float(params["aim_speed"])
	_backward = float(params["backward_share"])
	_accel = float(params["acceleration"])
	_sprint_accel = float(params["sprint_acceleration"])
	_braking = float(params["braking"])
	_turn = float(params["turn_rate"])
	_facing_rate = deg_to_rad(float(params["facing_rate"]))
	_air_control = float(params["air_control"])
	_step_height = float(params["step_height"])
	_step_rate = float(params["step_rate"])
	_slope_cos = cos(deg_to_rad(float(params["slope_limit"])))
	_jump_height = float(params["jump_height"])
	_fall_gravity = float(params["fall_gravity"])
	_steps = [float(params["stride_walk"]), float(params["stride_jog"]), float(params["stride_sprint"])]
	# The capsule hangs from head height down to one step above the ground.
	var capsule: CapsuleShape3D = _shape.shape
	capsule.radius = RADIUS
	capsule.height = maxf(HEIGHT - _step_height, RADIUS * 2.0 + 0.05)
	_shape.position = Vector3(0.0, _step_height + capsule.height * 0.5, 0.0)
	params_applied.emit()


## Loads the handling file again, discarding unsaved changes.
func reload_params() -> void:
	params = Handling.load_values(Schema.VEHICLE, Schema.entries())
	apply_params()


## Stands them at `where`, still, facing the way it faces.
func place(where: Transform3D) -> void:
	var forward: Vector3 = -where.basis.z
	facing = atan2(forward.x, -forward.z)
	look_yaw = facing
	look_pitch = 0.0
	global_transform = Transform3D(Basis(Vector3.UP, -facing), where.origin)
	velocity = Vector3.ZERO
	_vertical = 0.0
	speed = 0.0
	move_local = Vector2.ZERO
	gait_phase = 0.0
	grounded = true
	reset_physics_interpolation()


## Takes the body out of the world (inside a vehicle) or puts it back.
func set_seated(on: bool) -> void:
	seated = on
	visible = not on
	_shape.disabled = on
	if on:
		velocity = Vector3.ZERO
		_vertical = 0.0
		speed = 0.0
		move_local = Vector2.ZERO
		controls.clear()


## Turns the view: `right` and `up` in radians.
func turn_view(right: float, up: float) -> void:
	look_yaw = wrapf(look_yaw + right, -PI, PI)
	look_pitch = clampf(look_pitch + up, -1.25, 1.25)


## The way they are looking, as a direction.
func look_direction() -> Vector3:
	return Vector3(sin(look_yaw) * cos(look_pitch), sin(look_pitch), -cos(look_yaw) * cos(look_pitch))


## True if a body of this size fits at `at` (feet position) without touching anything.
func fits_at(at: Vector3) -> bool:
	var query: PhysicsShapeQueryParameters3D = PhysicsShapeQueryParameters3D.new()
	query.shape = _shape.shape
	query.transform = Transform3D(Basis.IDENTITY, at + _shape.position)
	query.collision_mask = collision_mask
	query.exclude = [get_rid()]
	query.margin = 0.02
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


## The height of the ground under `at`, or NAN if there is nothing to stand on within reach.
func ground_under(at: Vector3, reach: float = 1.2) -> float:
	_ray.from = at + Vector3.UP * reach
	_ray.to = at - Vector3.UP * reach
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(_ray)
	if hit.is_empty() or (hit["normal"] as Vector3).y < _slope_cos:
		return NAN
	return (hit["position"] as Vector3).y


func reset_readouts() -> void:
	top_speed = 0.0


## What the handling panel shows beside the sliders.
func readouts() -> Array:
	return [
		["Speed now", "%.2f m/s (%.1f mph)" % [speed, speed * 2.23694]],
		["Fastest", "%.2f m/s (%.1f mph)" % [top_speed, top_speed * 2.23694]],
		["Steps a minute", "%d" % roundi(cadence)],
		["Underfoot", String(ground) if grounded else "in the air"],
	]


func _physics_process(dt: float) -> void:
	if seated:
		return
	_feel_for_ground()
	_move(dt)
	_settle(dt)
	_turn_body(dt)
	_stride(dt)


# --- Ground --------------------------------------------------------------------------------

func _feel_for_ground() -> void:
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var feet: Vector3 = global_position
	var best: float = -INF
	var best_collider: Object = null
	# Falling fast, look further down so the ground is not missed between two ticks.
	var below: float = FEEL_BELOW + maxf(-_vertical, 0.0) / 60.0
	for offset: Vector2 in FEELERS:
		_ray.from = feet + Vector3(offset.x, FEEL_FROM, offset.y)
		_ray.to = feet + Vector3(offset.x, -below, offset.y)
		var hit: Dictionary = space.intersect_ray(_ray)
		if hit.is_empty():
			continue
		if (hit["normal"] as Vector3).y < _slope_cos:
			continue
		var y: float = (hit["position"] as Vector3).y
		# Higher than a step: that is something in the way, not somewhere to stand.
		if y > feet.y + _step_height + 0.01:
			continue
		if y > best:
			best = y
			best_collider = hit["collider"]
	_ground_found = best > -INF
	if _ground_found:
		_ground_y = best
		ground = _surface_of(best_collider)


func _surface_of(collider: Object) -> StringName:
	if collider == null:
		return &"road"
	var id: int = collider.get_instance_id()
	if _surface_cache.has(id):
		return _surface_cache[id]
	var surface: StringName = StringName(str(collider.get_meta(&"surface", "road")))
	_surface_cache[id] = surface
	return surface


func _settle(dt: float) -> void:
	var y: float = global_position.y
	if grounded:
		if _ground_found and y - _ground_y < _step_height * 0.85:
			# Rise onto a step, or settle off one, quicker when they are moving quickly.
			var rate: float = maxf(_step_rate, speed * 0.9)
			y = move_toward(y, _ground_y, rate * dt)
		else:
			# Walked off an edge.
			grounded = false
			_vertical = 0.0
	elif _ground_found and _vertical <= 0.0 and y <= _ground_y:
		y = _ground_y
		grounded = true
		landed.emit(-_vertical)
		_vertical = 0.0
	if not is_equal_approx(y, global_position.y):
		global_position.y = y


# --- Moving --------------------------------------------------------------------------------

func _move(dt: float) -> void:
	var wish: Vector2 = controls.move.limit_length(1.0)
	var amount: float = wish.length()
	aiming = controls.aim
	var want_speed: float = 0.0
	var want_dir: Vector2 = Vector2.ZERO
	if amount > 0.01:
		var look: Vector2 = Vector2(sin(look_yaw), -cos(look_yaw))
		var right: Vector2 = Vector2(-look.y, look.x)
		want_dir = (right * wish.x + look * wish.y).normalized()
		if squared_up or aiming:
			# Weapon up: they keep facing the view and step in any direction, slower off the nose.
			var forwardness: float = maxf(wish.y / amount, 0.0)
			want_speed = _aim_speed * lerpf(_backward, 1.0, forwardness) * minf(amount / 0.6, 1.0)
		elif controls.sprint and amount > 0.6:
			want_speed = _sprint
		elif controls.walk:
			want_speed = _walk * minf(amount / 0.45, 1.0)
		elif amount < 0.45:
			want_speed = _walk * amount / 0.45
		else:
			want_speed = lerpf(_walk, _jog, clampf((amount - 0.45) / 0.5, 0.0, 1.0))
		# Pushing against a wall, only the part of the push that runs along it counts.
		var along_wall: Vector2 = _along_walls(want_dir)
		want_speed *= along_wall.length()
		want_dir = along_wall.normalized() if want_speed > 0.01 else Vector2.ZERO

	var flat: Vector2 = Vector2(velocity.x, velocity.z)
	var share: float = 1.0 if grounded else _air_control
	if want_speed <= 0.0:
		flat = flat.move_toward(Vector2.ZERO, _braking * share * dt)
	else:
		# Speed along the way they want to go builds or fades; speed across it is scrubbed
		# off. That is what makes a sharp turn at a sprint run wide.
		var along: float = flat.dot(want_dir)
		var across: Vector2 = flat - want_dir * along
		across = across.move_toward(Vector2.ZERO, _turn * share * dt)
		if along < 0.0:
			along = move_toward(along, 0.0, maxf(_braking, _accel) * share * dt)
		elif along < want_speed:
			var rate: float = _accel if along < _jog else _sprint_accel
			along = minf(along + rate * share * dt, want_speed)
		else:
			along = maxf(along - _braking * share * dt, want_speed)
		flat = want_dir * along + across

	# Jump on the press, not the hold.
	var wants_jump: bool = controls.jump and not _jump_held
	_jump_held = controls.jump
	if wants_jump and grounded and _jump_height > 0.0 and not aiming:
		_vertical = sqrt(2.0 * _gravity * _fall_gravity * _jump_height)
		grounded = false
		jumped.emit()
	if not grounded:
		_vertical -= _gravity * _fall_gravity * dt

	velocity = Vector3(flat.x, 0.0 if grounded else _vertical, flat.y)
	_slide(velocity * dt)
	if not grounded:
		_vertical = velocity.y
	speed = Vector2(velocity.x, velocity.z).length()
	top_speed = maxf(top_speed, speed)


## The part of a wanted direction that is not straight into a wall the body is up against.
## Its length is the share of the pace left: 1 in the open, 0 square on to a wall.
func _along_walls(direction: Vector2) -> Vector2:
	var heading: Vector3 = Vector3(direction.x, 0.0, direction.y)
	var hit: KinematicCollision3D = KinematicCollision3D.new()
	for attempt: int in 2:
		if not test_move(global_transform, heading.normalized() * 0.06, hit, 0.001, true):
			break
		var normal: Vector3 = hit.get_normal()
		normal.y = 0.0
		if normal.length_squared() < 0.01:
			break
		normal = normal.normalized()
		if heading.dot(normal) >= 0.0:
			break
		heading = heading.slide(normal)
		if heading.length() < 0.08:
			return Vector2.ZERO
	return Vector2(heading.x, heading.z)


## Moves by `motion`, sliding along whatever is in the way. What a wall takes away from
## the speed stays taken away, so running into one at an angle costs pace.
func _slide(motion: Vector3) -> void:
	var heading: Vector3 = motion
	for attempt: int in 4:
		if motion.length_squared() < 1.0e-12:
			return
		var hit: KinematicCollision3D = move_and_collide(motion)
		if hit == null:
			return
		var normal: Vector3 = hit.get_normal()
		if grounded:
			# On the ground every obstacle is a wall: nothing may lever the body upwards.
			if absf(normal.y) > 0.92:
				return
			normal = Vector3(normal.x, 0.0, normal.z).normalized()
		motion = hit.get_remainder().slide(normal)
		velocity = velocity.slide(normal)
		# In a corner the second wall would send it back the way it came: stop instead.
		if motion.dot(heading) <= 0.0:
			velocity = Vector3(0.0, velocity.y, 0.0) if not grounded else Vector3.ZERO
			return


func _turn_body(dt: float) -> void:
	var target: float = facing
	var rate: float = _facing_rate
	if squared_up or aiming:
		target = look_yaw
		rate = _facing_rate * 1.6
	elif speed > 0.35:
		target = atan2(velocity.x, -velocity.z)
	var step: float = clampf(wrapf(target - facing, -PI, PI), -rate * dt, rate * dt)
	facing = wrapf(facing + step, -PI, PI)
	# Only the yaw of the node follows; the visible figure does its own leaning.
	global_basis = Basis(Vector3.UP, -facing)
	var forward: Vector2 = Vector2(sin(facing), -cos(facing))
	var right: Vector2 = Vector2(-forward.y, forward.x)
	var flat: Vector2 = Vector2(velocity.x, velocity.z)
	move_local = Vector2(flat.dot(right), flat.dot(forward))


func _stride(dt: float) -> void:
	if speed < STILL or not grounded:
		cadence = 0.0
		return
	if cadence <= 0.0:
		# Setting off from a standstill, the stride starts as the right foot lifts.
		gait_phase = SETTING_OFF
	# Sideways and backwards the steps are shorter, so there are more of them.
	var ahead: float = clampf(move_local.y / maxf(speed, 0.01), 0.0, 1.0)
	cadence = _steps_a_minute(speed) * lerpf(OFF_THE_NOSE, 1.0, ahead)
	var before: float = gait_phase
	gait_phase = fposmod(gait_phase + cadence / 120.0 * dt, 1.0)
	var strength: float = clampf(speed / _sprint, 0.15, 1.0)
	if gait_phase < before:
		stepped.emit(0, ground, strength)
	elif before < 0.5 and gait_phase >= 0.5:
		stepped.emit(1, ground, strength)


## Steps a minute at a speed: slower than a walk shuffles, then walk, jog and sprint.
func _steps_a_minute(at_speed: float) -> float:
	if at_speed <= _walk:
		return _steps[0] * lerpf(0.55, 1.0, at_speed / _walk)
	if at_speed <= _jog:
		return lerpf(_steps[0], _steps[1], (at_speed - _walk) / (_jog - _walk))
	return lerpf(_steps[1], _steps[2], clampf((at_speed - _jog) / (_sprint - _jog), 0.0, 1.0))
