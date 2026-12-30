extends Camera3D
## The low chase camera.
##
## It sits behind and just above the vehicle, swings round to follow where the vehicle is
## actually going (so a slide shows as the car turning in the frame), pulls in rather than
## clipping through buildings, and lets the player look around with the right stick or the
## mouse. It moves every drawn frame from the vehicle's smoothed position, so it stays
## steady whatever the frame rate.

## How the camera sits for each kind of vehicle.
const PROFILES: Dictionary = {
	&"car": {
		"distance": 6.0, "height": 1.85, "focus_height": 0.95, "aim_height": 1.30, "look_ahead": 3.0,
		"fov": 58.0, "fov_fast": 74.0, "fast_speed": 60.0,
		"swing": 4.5, "swing_fast": 8.0, "velocity_share": 0.5,
	},
}

const MIN_DISTANCE := 1.3
const CLEARANCE := 0.28
const LAYER_WORLD := 1

var target: RigidBody3D = null
var profile: Dictionary = PROFILES[&"car"]
## Mouse look speed, radians per pixel.
var mouse_sensitivity: float = 0.0032
var invert_look_y: bool = false
## Set false while a menu or panel owns the mouse.
var mouse_look_enabled: bool = true

var _yaw: float = 0.0
var _stick_yaw: float = 0.0
var _stick_pitch: float = 0.0
var _mouse_yaw: float = 0.0
var _mouse_pitch: float = 0.0
var _mouse_idle: float = 0.0
var _distance: float = 6.0
var _shake: float = 0.0
var _shake_time: float = 0.0
var _ray: PhysicsRayQueryParameters3D = null
var _blend: float = 1.0
var _blend_time: float = 0.45
var _blend_from: Transform3D = Transform3D.IDENTITY
var _blend_fov: float = 58.0


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	process_priority = 100
	near = 0.12
	far = 6000.0
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = LAYER_WORLD
	_ray.hit_back_faces = false


## Starts following `body`, snapping straight behind it.
func follow(body: RigidBody3D, kind: StringName = &"car") -> void:
	target = body
	profile = PROFILES.get(kind, PROFILES[&"car"])
	snap()


## Jumps to the resting position behind the vehicle, with no easing. Call after a teleport.
func snap() -> void:
	if target == null:
		return
	var fwd: Vector3 = -target.global_transform.basis.z
	_yaw = atan2(fwd.x, -fwd.z)
	_stick_yaw = 0.0
	_stick_pitch = 0.0
	_mouse_yaw = 0.0
	_mouse_pitch = 0.0
	_distance = float(profile["distance"])
	_place(target.global_transform, 0.0, 1.0)


## A knock to the vehicle shakes the picture; `strength` is 0 to 1.
func jolt(strength: float) -> void:
	_shake = maxf(_shake, clampf(strength, 0.0, 1.0))


## Takes over from another camera: the picture eases from where that one was.
func take_over_from(other: Camera3D, seconds: float = 0.45) -> void:
	_blend_from = other.global_transform
	_blend_fov = other.fov
	_blend_time = maxf(seconds, 0.01)
	_blend = 0.0


func _process(delta: float) -> void:
	if target == null or not is_instance_valid(target) or not current:
		return
	var xf: Transform3D = target.get_global_transform_interpolated()
	var velocity: Vector3 = target.linear_velocity
	var flat_speed: float = Vector2(velocity.x, velocity.z).length()

	# Follow a blend of where the nose points and where the vehicle is really travelling.
	var fwd: Vector3 = -xf.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 1.0e-4:
		fwd = Vector3(sin(_yaw), 0.0, -cos(_yaw))
	fwd = fwd.normalized()
	var want: Vector3 = fwd
	if flat_speed > 4.0:
		var travel: Vector3 = Vector3(velocity.x, 0.0, velocity.z) / flat_speed
		if travel.dot(fwd) > 0.2:
			var share: float = float(profile["velocity_share"]) * smoothstep(4.0, 14.0, flat_speed)
			want = fwd.slerp(travel, share).normalized()
	var want_yaw: float = atan2(want.x, -want.z)
	var swing: float = lerpf(float(profile["swing"]), float(profile["swing_fast"]), clampf(flat_speed / 30.0, 0.0, 1.0))
	_yaw = lerp_angle(_yaw, want_yaw, 1.0 - exp(-swing * delta))

	# Looking around: the stick springs back, the mouse holds for a moment and then drifts home.
	var stick: Vector2 = Inputs.look_stick()
	var flip: float = -1.0 if invert_look_y else 1.0
	_stick_yaw = lerpf(_stick_yaw, stick.x * 2.5, 1.0 - exp(-9.0 * delta))
	_stick_pitch = lerpf(_stick_pitch, stick.y * flip * 0.45, 1.0 - exp(-9.0 * delta))
	var mouse: Vector2 = Inputs.take_mouse_look()
	if mouse_look_enabled and mouse.length_squared() > 0.0:
		_mouse_yaw = wrapf(_mouse_yaw + mouse.x * mouse_sensitivity, -PI, PI)
		_mouse_pitch = clampf(_mouse_pitch + mouse.y * flip * mouse_sensitivity, -0.25, 0.9)
		_mouse_idle = 0.0
	else:
		_mouse_idle += delta
		if _mouse_idle > 1.6 and flat_speed > 2.0:
			var home: float = 1.0 - exp(-2.5 * delta)
			_mouse_yaw = lerp_angle(_mouse_yaw, 0.0, home)
			_mouse_pitch = lerpf(_mouse_pitch, 0.0, home)

	var look_yaw: float = _stick_yaw + _mouse_yaw
	if Input.is_action_pressed(&"look_behind"):
		look_yaw += PI
	var speed_share: float = clampf(flat_speed / float(profile["fast_speed"]), 0.0, 1.0)
	var wanted_fov: float = lerpf(float(profile["fov"]), float(profile["fov_fast"]), speed_share)
	if _blend < 1.0:
		_blend = minf(_blend + delta / _blend_time, 1.0)
		fov = lerpf(_blend_fov, wanted_fov, smoothstep(0.0, 1.0, _blend))
	else:
		fov = lerpf(fov, wanted_fov, 1.0 - exp(-4.0 * delta))
	_place(xf, look_yaw, delta)


func _place(xf: Transform3D, look_yaw: float, delta: float) -> void:
	var yaw: float = _yaw + look_yaw
	var dir: Vector3 = Vector3(sin(yaw), 0.0, -cos(yaw))
	var pitch: float = clampf(_stick_pitch + _mouse_pitch, -0.08, 1.05)
	var reach: float = float(profile["distance"])
	# The camera swings round `focus` and looks at `aim`, which is higher: that puts the
	# vehicle low in the picture and the road ahead above it.
	var focus: Vector3 = xf.origin + Vector3.UP * float(profile["focus_height"])
	var aim: Vector3 = xf.origin + Vector3.UP * float(profile["aim_height"])
	var lift: float = float(profile["height"]) - float(profile["focus_height"])
	# Raising the view swings the camera up and over the vehicle on an arc.
	var offset: Vector3 = (-dir * cos(pitch) + Vector3.UP * sin(pitch)) * reach + Vector3.UP * lift
	var wanted_distance: float = offset.length()
	var offset_dir: Vector3 = offset / wanted_distance

	# Pull in quickly when something is in the way, ease back out when it clears.
	var free: float = wanted_distance
	if is_inside_tree():
		var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
		if space != null:
			_ray.from = focus
			_ray.to = focus + offset_dir * (wanted_distance + CLEARANCE)
			var hit: Dictionary = space.intersect_ray(_ray)
			if not hit.is_empty():
				free = maxf(focus.distance_to(hit["position"]) - CLEARANCE, MIN_DISTANCE)
			if free < _distance:
				_distance = lerpf(_distance, free, 1.0 - exp(-30.0 * delta)) if delta > 0.0 else free
			else:
				_distance = lerpf(_distance, free, 1.0 - exp(-3.5 * delta)) if delta > 0.0 else free
			_distance = minf(_distance, wanted_distance)
			var eye: Vector3 = focus + offset_dir * _distance
			# Never sink into the road.
			_ray.from = eye + Vector3.UP * 1.5
			_ray.to = eye - Vector3.UP * 0.4
			var ground: Dictionary = space.intersect_ray(_ray)
			if not ground.is_empty():
				eye.y = maxf(eye.y, (ground["position"] as Vector3).y + 0.32)
			_aim(eye, aim + dir * float(profile["look_ahead"]) * cos(pitch), delta)
			return
	_distance = free
	_aim(focus + offset_dir * _distance, aim + dir * float(profile["look_ahead"]), delta)


func _aim(eye: Vector3, at: Vector3, delta: float) -> void:
	if eye.distance_squared_to(at) < 1.0e-4:
		return
	var xf: Transform3D = Transform3D(Basis.IDENTITY, eye).looking_at(at, Vector3.UP)
	if _shake > 0.001:
		_shake_time += delta
		var t: float = _shake_time * 38.0
		var wobble: Vector3 = Vector3(sin(t * 1.3) + sin(t * 2.9) * 0.5, sin(t * 1.7 + 1.0) + sin(t * 3.3) * 0.5, sin(t * 2.3)) * 0.012 * _shake
		xf.basis = xf.basis * Basis.from_euler(wobble)
		_shake = maxf(_shake - delta * 2.8, 0.0)
	global_transform = _blend_from.interpolate_with(xf, smoothstep(0.0, 1.0, _blend)) if _blend < 1.0 else xf
