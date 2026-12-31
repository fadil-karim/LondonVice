extends Node
## The player: passes what the input layer reads to whichever vehicle they are in, or to
## their own body when they are on foot, and handles the buttons that are neither driving
## nor walking (lights, indicators, recover, repair, getting in and out, changing weapon).

signal vehicle_changed(vehicle: RigidBody3D, kind: StringName)
## The player got out (true) or got back in (false).
signal on_foot_changed(on_foot: bool)

## The vehicle has to be going slower than this to get out of, m/s.
const OUT_SPEED := 2.0
## Places to stand after getting out, in the vehicle's own space, best first: the driver's
## door (on the right, as the car is right-hand drive), the other door, then further out.
const DOOR_SPOTS: Array[Vector3] = [
	Vector3(1.45, 0.0, -0.1), Vector3(-1.45, 0.0, -0.1), Vector3(1.45, 0.0, -1.2), Vector3(1.45, 0.0, 1.0),
	Vector3(-1.45, 0.0, -1.2), Vector3(-1.45, 0.0, 1.0), Vector3(0.0, 0.0, 3.3), Vector3(0.0, 0.0, -3.3),
	Vector3(2.2, 0.0, -0.1), Vector3(-2.2, 0.0, -0.1),
]
## How close to the vehicle they have to be to get in: sideways and lengthways, metres.
const REACH := Vector2(2.3, 3.4)
## The weapons button held for this many ticks brings up the selector. Let go sooner and it
## was a tap, which puts the weapon away or brings the last one back out.
const SELECT_HOLD_TICKS := 22
const LAYER_WORLD := 1
const LAYER_PROPS := 2

var vehicle: RigidBody3D = null
var kind: StringName = &"car"
## False while a menu has the controls.
var driving: bool = true
## True while something else is driving (the frame-rate test): the player's inputs are ignored.
var hands_off: bool = false
## Their body, and what they carry. Both are set by `take_body`.
var walker: CharacterBody3D = null
var arsenal: Node = null
var on_foot: bool = false
## True while the mouse is a pointer for a panel: its buttons do not fire or aim.
var pointer_free: bool = false
## The card for choosing what to carry, once there is one.
var selector: Node = null

var _select_ticks: int = 0


func take(body: RigidBody3D, vehicle_kind: StringName) -> void:
	vehicle = body
	kind = vehicle_kind
	vehicle_changed.emit(vehicle, kind)


## Gives the player a body to get out with. It starts seated in the vehicle.
func take_body(body: CharacterBody3D, carried: Node) -> void:
	walker = body
	arsenal = carried
	walker.call(&"set_seated", not on_foot)


## True when they are on foot and close enough to the vehicle to get in.
func can_get_in() -> bool:
	if not on_foot or vehicle == null or walker == null:
		return false
	var local: Vector3 = vehicle.global_transform.affine_inverse() * walker.global_position
	return absf(local.x) < REACH.x and absf(local.z) < REACH.y and absf(local.y) < 1.6


## Gets out beside the vehicle. Returns false, and says why, if that cannot be done.
func get_out(quietly: bool = false) -> bool:
	if on_foot or walker == null or vehicle == null:
		return false
	if vehicle.linear_velocity.length() > OUT_SPEED:
		if not quietly:
			Game.say("Stop first")
		return false
	var spot: Variant = _door_spot()
	if spot == null:
		if not quietly:
			Game.say("No room to get out here")
		return false
	vehicle.set(&"parked", true)
	(vehicle.get(&"controls") as RefCounted).call(&"clear")
	on_foot = true
	walker.call(&"set_seated", false)
	walker.call(&"place", spot)
	on_foot_changed.emit(true)
	return true


## Gets back into the vehicle. With `from_anywhere` they are put back in it wherever they are.
func get_in(from_anywhere: bool = false) -> bool:
	if not on_foot or walker == null or vehicle == null:
		return false
	if not from_anywhere and not can_get_in():
		return false
	_drop_selector()
	if arsenal != null:
		arsenal.call(&"take", null, true)
	walker.call(&"set_seated", true)
	vehicle.set(&"parked", false)
	on_foot = false
	on_foot_changed.emit(false)
	return true


func _physics_process(_dt: float) -> void:
	if hands_off:
		_drop_selector()
		return
	if on_foot:
		if walker == null:
			return
		var asked: RefCounted = walker.get(&"controls")
		if not driving:
			_drop_selector()
			asked.call(&"clear")
			return
		_weapons_button()
		Inputs.read_walking(asked, not pointer_free)
		return
	if vehicle == null or not is_instance_valid(vehicle):
		return
	var controls: RefCounted = vehicle.get(&"controls")
	if not driving:
		controls.call(&"clear")
		return
	Inputs.read_driving(controls)


func _unhandled_input(event: InputEvent) -> void:
	if vehicle == null or not driving or hands_off or event.is_echo():
		return
	if on_foot:
		_on_foot_input(event)
		return
	if event.is_action_pressed(&"headlights"):
		vehicle.call(&"toggle_headlights")
	elif event.is_action_pressed(&"indicator_left"):
		vehicle.call(&"set_indicator", -1)
	elif event.is_action_pressed(&"indicator_right"):
		vehicle.call(&"set_indicator", 1)
	elif event.is_action_pressed(&"recover"):
		vehicle.call(&"recover")
		Game.say("Back on the road")
	elif event.is_action_pressed(&"repair"):
		vehicle.call(&"repair")
		Game.say("Repaired")
	elif event.is_action_pressed(&"swap_vehicle"):
		get_out()


## The weapons button, read once a tick: a tap puts the weapon away or brings it back, a
## hold brings up the selector and letting go takes what it points at. It is read as held
## or not, never from the press and the release, so one that happens while a menu has the
## game cannot be missed.
func _weapons_button() -> void:
	if arsenal == null:
		return
	if Input.is_action_pressed(&"weapon_select") and not pointer_free:
		_select_ticks += 1
		if _select_ticks == SELECT_HOLD_TICKS and selector != null:
			selector.call(&"open")
		return
	if _select_ticks > 0:
		if selector != null and bool(selector.call(&"is_open")):
			selector.call(&"close", true)
		elif _select_ticks < SELECT_HOLD_TICKS:
			arsenal.call(&"holster")
	_select_ticks = 0


## Puts the selector away without taking anything from it.
func _drop_selector() -> void:
	_select_ticks = 0
	if selector != null and bool(selector.call(&"is_open")):
		selector.call(&"close", false)


func _on_foot_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"swap_vehicle"):
		if not get_in():
			Game.say("Too far from the car")
		return
	if arsenal == null:
		return
	# While the selector is up, the other weapon buttons wait.
	if selector != null and bool(selector.call(&"is_open")):
		return
	# A wheel or a click with the pointer free belongs to the panel under it.
	if pointer_free and event is InputEventMouseButton:
		return
	if event.is_action_pressed(&"reload"):
		arsenal.call(&"reload")
	elif event.is_action_pressed(&"next_weapon"):
		arsenal.call(&"cycle", 1)
	elif event.is_action_pressed(&"previous_weapon"):
		arsenal.call(&"cycle", -1)
	elif event.is_action_pressed(&"holster"):
		arsenal.call(&"holster")
	else:
		for i: int in 3:
			if event.is_action_pressed(StringName("weapon_%d" % (i + 1))):
				arsenal.call(&"select", i)
				return


## Somewhere beside the vehicle with room to stand, as a transform facing the way the
## vehicle faces, or null if every spot is taken.
func _door_spot() -> Variant:
	var space: PhysicsDirectSpaceState3D = vehicle.get_world_3d().direct_space_state
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
	ray.collision_mask = LAYER_WORLD | LAYER_PROPS
	ray.exclude = [vehicle.get_rid()]
	var forward: Vector3 = -vehicle.global_basis.z
	var heading: float = atan2(forward.x, -forward.z)
	var seat: Vector3 = vehicle.global_position + Vector3.UP * 0.9
	for offset: Vector3 in DOOR_SPOTS:
		var at: Vector3 = vehicle.global_transform * offset
		var floor_y: float = walker.call(&"ground_under", Vector3(at.x, vehicle.global_position.y + 0.3, at.z), 1.6)
		if is_nan(floor_y):
			continue
		var feet: Vector3 = Vector3(at.x, floor_y, at.z)
		# Nothing solid between the seat and the spot: not the far side of a wall.
		ray.from = seat
		ray.to = feet + Vector3.UP * 0.9
		if not space.intersect_ray(ray).is_empty():
			continue
		if not bool(walker.call(&"fits_at", feet)):
			continue
		return Transform3D(Basis(Vector3.UP, -heading), feet)
	return null
