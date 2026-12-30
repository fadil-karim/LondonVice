extends Camera3D
## The camera for going about on foot.
##
## It sits behind the right shoulder and turns with the mouse or the right stick. The
## view belongs to the person, not to the camera: this script turns `walker.look_yaw` and
## `look_pitch`, and the body, the weapon and the shots all follow those. Aiming pulls the
## camera in tight over the shoulder and narrows the view. It moves every drawn frame from
## the body's smoothed position, and pulls in rather than clipping through a wall.
##
## How far back, how high and how far to the side it sits are in res://handling/foot.json.

const LAYER_WORLD := 1
const LAYER_PROPS := 2
const LAYER_VEHICLES := 4
const CLEARANCE := 0.22
const MIN_DISTANCE := 0.45

var walker: CharacterBody3D = null
## Mouse look speed, radians per pixel.
var mouse_sensitivity: float = 0.0032
var invert_look_y: bool = false
## Set false while a menu or panel owns the mouse.
var mouse_look_enabled: bool = true
## 0 walking about, 1 right in over the shoulder.
var aim_share: float = 0.0

var _distance: float = 3.0
var _height: float = 1.58
var _shake: float = 0.0
var _shake_time: float = 0.0
var _ray: PhysicsRayQueryParameters3D = null
var _blend: float = 1.0
var _blend_time: float = 0.4
var _blend_from: Transform3D = Transform3D.IDENTITY
var _blend_fov: float = 62.0
var _wanted_fov: float = 62.0


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	process_priority = 100
	near = 0.06
	far = 6000.0
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = LAYER_WORLD | LAYER_PROPS | LAYER_VEHICLES
	_ray.hit_back_faces = false


func follow(body: CharacterBody3D) -> void:
	walker = body
	_ray.exclude = [body.get_rid()]
	snap()


## Jumps to where it belongs, with no easing. Call after a teleport.
func snap() -> void:
	if walker == null:
		return
	_height = walker.global_position.y
	_distance = float(walker.params["view_distance"])
	_blend = 1.0
	_place(0.0)


## Takes over from another camera: the picture eases from where that one was.
func take_over_from(other: Camera3D, seconds: float = 0.45) -> void:
	_blend_from = other.global_transform
	_blend_fov = other.fov
	_blend_time = maxf(seconds, 0.01)
	_blend = 0.0


## A knock to the picture; `strength` is 0 to 1.
func jolt(strength: float) -> void:
	_shake = maxf(_shake, clampf(strength, 0.0, 1.0))


## Where the view is from and which way it points, for whoever needs to know what is
## under the aiming mark.
func view() -> Array:
	return [global_position, -global_basis.z]


func _process(delta: float) -> void:
	if walker == null or not is_instance_valid(walker) or not current:
		return
	var p: Dictionary = walker.params
	# Turning the view. Aiming slows it, so the mark can be laid on something small.
	var slow: float = lerpf(1.0, float(p["aim_turn_share"]), aim_share)
	var flip: float = -1.0 if invert_look_y else 1.0
	var mouse: Vector2 = Inputs.take_mouse_look()
	if mouse_look_enabled and mouse.length_squared() > 0.0:
		walker.turn_view(mouse.x * mouse_sensitivity * slow, -mouse.y * flip * mouse_sensitivity * slow)
	var stick: Vector2 = Inputs.look_stick()
	if stick.length_squared() > 0.0:
		# A small push turns slowly and a full one quickly.
		var push: Vector2 = stick * stick.length()
		var rate: float = deg_to_rad(float(p["stick_turn"])) * slow
		walker.turn_view(push.x * rate * delta, -push.y * flip * rate * 0.62 * delta)
	aim_share = move_toward(aim_share, 1.0 if bool(walker.aiming) else 0.0, delta / 0.16)
	_place(delta)


func _place(delta: float) -> void:
	var p: Dictionary = walker.params
	var feet: Vector3 = walker.get_global_transform_interpolated().origin if delta > 0.0 else walker.global_position
	# A kerb or a doorstep is taken up over a moment instead of jerking the picture.
	_height = lerpf(_height, feet.y, 1.0 - exp(-14.0 * delta)) if delta > 0.0 and absf(feet.y - _height) < 1.0 else feet.y
	var aim: float = smoothstep(0.0, 1.0, aim_share)
	var yaw: float = walker.look_yaw
	var pitch: float = walker.look_pitch
	var forward: Vector3 = Vector3(sin(yaw) * cos(pitch), sin(pitch), -cos(yaw) * cos(pitch))
	var right: Vector3 = Vector3(cos(yaw), 0.0, sin(yaw))
	var pivot: Vector3 = Vector3(feet.x, _height + float(p["view_height"]), feet.z)
	var side: float = lerpf(float(p["view_side"]), float(p["aim_side"]), aim)
	var back: float = lerpf(float(p["view_distance"]), float(p["aim_distance"]), aim)

	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state if is_inside_tree() else null
	# Out to the shoulder first, as far as there is room, then back from there.
	var shoulder: Vector3 = pivot + right * side
	if space != null:
		_ray.from = pivot
		_ray.to = shoulder + right * CLEARANCE
		var beside: Dictionary = space.intersect_ray(_ray)
		if not beside.is_empty():
			shoulder = pivot + right * maxf(pivot.distance_to(beside["position"]) - CLEARANCE, 0.0)
	var free: float = back
	if space != null:
		_ray.from = shoulder
		_ray.to = shoulder - forward * (back + CLEARANCE)
		var behind: Dictionary = space.intersect_ray(_ray)
		if not behind.is_empty():
			free = maxf(shoulder.distance_to(behind["position"]) - CLEARANCE, MIN_DISTANCE)
	if delta <= 0.0:
		_distance = free
	elif free < _distance:
		_distance = lerpf(_distance, free, 1.0 - exp(-30.0 * delta))
	else:
		_distance = lerpf(_distance, free, 1.0 - exp(-5.0 * delta))
	_distance = minf(_distance, back)
	var eye: Vector3 = shoulder - forward * _distance
	if space != null:
		# Never sink into the ground when looking up from low down.
		_ray.from = eye + Vector3.UP * 1.2
		_ray.to = eye - Vector3.UP * 0.3
		var ground: Dictionary = space.intersect_ray(_ray)
		if not ground.is_empty():
			eye.y = maxf(eye.y, (ground["position"] as Vector3).y + 0.18)

	var xf: Transform3D = Transform3D(Basis.looking_at(forward, Vector3.UP), eye)
	if _shake > 0.001:
		_shake_time += delta
		var t: float = _shake_time * 46.0
		var wobble: Vector3 = Vector3(sin(t * 1.3) + sin(t * 2.9) * 0.5, sin(t * 1.7 + 1.0) + sin(t * 3.3) * 0.5, sin(t * 2.3)) * 0.006 * _shake
		xf.basis = xf.basis * Basis.from_euler(wobble)
		_shake = maxf(_shake - delta * 5.5, 0.0)
	_wanted_fov = lerpf(float(p["view_fov"]), float(p["aim_fov"]), aim)
	if _blend < 1.0:
		_blend = minf(_blend + delta / _blend_time, 1.0)
		var share: float = smoothstep(0.0, 1.0, _blend)
		global_transform = _blend_from.interpolate_with(xf, share)
		fov = lerpf(_blend_fov, _wanted_fov, share)
	else:
		global_transform = xf
		fov = _wanted_fov
