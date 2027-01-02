extends Node
## Nobody can swim yet, so nobody is left in the river. Whoever ends up on the bed of
## deep water, on foot or in the car, is put back on the last dry ground they were on.
##
## Deep water is the Thames, the docks and the canals; they have a wall along them, so
## getting in takes some doing. Lakes and fountains are shallow and can be waded.

## How long somebody is left on the bottom before being pulled out, in seconds.
const PATIENCE := 1.2
## How often the last dry spot on foot is remembered.
const REMEMBER_EVERY := 0.5

var _world: Node3D = null
var _player: Node = null
var _car: RigidBody3D = null
var _walker: CharacterBody3D = null
var _under: float = 0.0
var _remember: float = 0.0
var _dry_spot: Transform3D = Transform3D.IDENTITY
var _has_dry_spot: bool = false


func watch(world: Node3D, player: Node, car: RigidBody3D, walker: CharacterBody3D) -> void:
	_world = world
	_player = player
	_car = car
	_walker = walker


func _physics_process(dt: float) -> void:
	if _player == null:
		return
	if bool(_player.get(&"on_foot")):
		_watch_walker(dt)
	else:
		_watch_car(dt)


func _watch_walker(dt: float) -> void:
	var ground: StringName = _walker.get(&"ground")
	var standing: bool = bool(_walker.get(&"grounded"))
	if standing and ground == &"deep":
		_under += dt
		if _under > PATIENCE:
			_under = 0.0
			if _has_dry_spot:
				_walker.call(&"place", _dry_spot)
			else:
				_back_to_the_start()
			Game.say("Pulled out of the water")
		return
	_under = 0.0
	_remember -= dt
	if standing and ground != &"shallows" and _remember <= 0.0:
		_remember = REMEMBER_EVERY
		_dry_spot = _walker.global_transform
		_has_dry_spot = true


func _watch_car(dt: float) -> void:
	var wet: int = 0
	for wheel: RefCounted in _car.get(&"wheels"):
		if bool(wheel.get(&"in_contact")) and wheel.get(&"surface") == &"deep":
			wet += 1
	# On its side or its roof the car touches nothing with its wheels, so what it has
	# come to rest on is asked of the ground under it.
	if wet < 2 and _car.global_basis.y.y < 0.5 and _car.linear_velocity.length() < 1.0 and _under_the_car() == &"deep":
		wet = 2
	if wet < 2:
		_under = 0.0
		return
	_under += dt
	if _under > PATIENCE:
		_under = 0.0
		if bool(_car.get(&"_has_safe")):
			_car.call(&"recover")
		else:
			_back_to_the_start()
		Game.say("Pulled out of the water")


## The kind of ground straight under the car, or nothing where there is none close by.
func _under_the_car() -> StringName:
	var ray: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
	ray.collision_mask = 1
	ray.from = _car.global_position + Vector3.UP * 0.5
	ray.to = _car.global_position + Vector3.DOWN * 3.0
	var hit: Dictionary = _car.get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty():
		return &""
	return StringName(str((hit["collider"] as Object).get_meta(&"surface", "")))


func _back_to_the_start() -> void:
	var start: Transform3D = _world.call(&"spawn_transform")
	_world.call(&"settle_at", start.origin)
	if bool(_player.get(&"on_foot")):
		_walker.call(&"place", Transform3D(start.basis, start.origin - Vector3(0.0, 0.25, 0.0)))
	else:
		_car.call(&"place", start)
