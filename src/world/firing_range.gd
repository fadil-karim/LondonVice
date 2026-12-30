extends Node3D
## Things to shoot at while the weapons are being tried: steel plates that fall and stand
## up again, hanging gongs for long shots, and ringed boards that show where shots land.
##
## On the proving ground it is a proper range beside the start: boards at 10 and 25 m in
## front of a wall, plates at 10, 25 and 50 m, gongs at 100 and 200 m. In Soho a few
## targets stand in Argyll Street, a short walk from Oxford Circus. These are test pieces,
## here until the game has something of its own to shoot at.

const Target := preload("res://src/weapons/target.gd")
const Bank := preload("res://src/audio/sound_bank.gd")

## Where the range stands on the proving ground: the middle of the firing line, and the
## compass heading the shooter faces.
const PROVING_LINE := Vector3(20.0, 0.0, -4.0)
const PROVING_HEADING := 0.0
## In Soho: a spot in Argyll Street and the heading down it, away from Oxford Street.
const SOHO_LINE := Vector3(-411.4, 0.0, -232.6)
const SOHO_HEADING := 151.0
const LAYER_WORLD := 1

var targets: Array[Node3D] = []
## Where to stand, facing the targets.
var firing_point: Transform3D = Transform3D.IDENTITY

var _impacts: Node = null
var _ray: PhysicsRayQueryParameters3D = null


## Lays the range out on the flat proving ground.
func build_on_proving_ground() -> void:
	firing_point = Transform3D(Basis(Vector3.UP, -deg_to_rad(PROVING_HEADING)), PROVING_LINE)
	_add_line(18.0)
	# Boards in front of a wall, so that misses show as well as hits.
	_add_target(Vector3(-6.7, 0.0, 10.0), Target.KIND_BOARD)
	_add_target(Vector3(-5.3, 0.0, 25.0), Target.KIND_BOARD)
	_add_wall(Vector3(-6.0, 0.0, 29.0), Vector3(8.0, 3.2, 0.4))
	_add_sign(Vector3(-8.2, 0.0, 10.0), "10 m")
	_add_sign(Vector3(-8.2, 0.0, 25.0), "25 m")
	# Plates: two rows of five and a row of three.
	for i: int in 5:
		_add_target(Vector3((float(i) - 2.0) * 0.6, 0.0, 10.0), Target.KIND_PLATE)
		_add_target(Vector3((float(i) - 2.0) * 0.6, 0.0, 25.0), Target.KIND_PLATE)
	for i: int in 3:
		_add_target(Vector3((float(i) - 1.0) * 0.8, 0.0, 50.0), Target.KIND_PLATE)
	_add_sign(Vector3(2.1, 0.0, 10.0), "10 m")
	_add_sign(Vector3(2.1, 0.0, 25.0), "25 m")
	_add_sign(Vector3(2.1, 0.0, 50.0), "50 m")
	# Gongs for the rifle.
	_add_target(Vector3(6.0, 0.0, 100.0), Target.KIND_GONG)
	_add_target(Vector3(8.0, 0.0, 200.0), Target.KIND_GONG)
	_add_sign(Vector3(7.0, 0.0, 100.0), "100 m")
	_add_sign(Vector3(9.0, 0.0, 200.0), "200 m")


## Stands a few targets in Argyll Street. The ground is found by looking for it, so call
## this once the map is in the world; it waits for the physics to know about the map.
func build_in_soho() -> void:
	firing_point = Transform3D(Basis(Vector3.UP, -deg_to_rad(SOHO_HEADING)), SOHO_LINE)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var floor_y: float = _ground_under(firing_point.origin)
	if is_nan(floor_y):
		return
	firing_point.origin.y = floor_y
	for i: int in 3:
		_add_target(Vector3((float(i) - 1.0) * 0.6 - 0.6, 0.0, 12.0), Target.KIND_PLATE, true)
	_add_target(Vector3(1.4, 0.0, 12.0), Target.KIND_BOARD, true)
	for i: int in 3:
		_add_target(Vector3((float(i) - 1.0) * 0.7 + 0.4, 0.0, 25.0), Target.KIND_PLATE, true)
	_add_target(Vector3(-0.3, 0.0, 44.0), Target.KIND_GONG, true)


## Has every target hear about hits, and gives a falling plate its sound.
func connect_to(ballistics: Node, impacts: Node) -> void:
	_impacts = impacts
	for target: Node3D in targets:
		_wire(target, ballistics)
	set_meta(&"ballistics", ballistics)


## How many plates are standing, out of how many.
func plates_standing() -> Vector2i:
	var up: int = 0
	var all: int = 0
	for target: Node3D in targets:
		if target.get(&"kind") == Target.KIND_PLATE:
			all += 1
			if bool(target.get(&"standing")):
				up += 1
	return Vector2i(up, all)


func _wire(target: Node3D, ballistics: Node) -> void:
	if ballistics == null:
		return
	ballistics.connect(&"struck", Callable(target, &"on_struck"))
	target.connect(&"fell", _on_fell)


func _on_fell(at: Vector3) -> void:
	if _impacts != null:
		_impacts.call(&"sound_at", Bank.plate_fall(), at, 0.8)


## `offset` is metres to the shooter's right and metres down the range from the line.
func _add_target(offset: Vector3, kind: StringName, find_ground: bool = false) -> void:
	var at: Vector3 = firing_point * Vector3(offset.x, 0.0, -offset.z)
	if find_ground:
		var floor_y: float = _ground_under(at)
		if is_nan(floor_y):
			return
		at.y = floor_y
	var target: Node3D = Target.new()
	add_child(target)
	# A target's -Z is the side it is shot from: it faces back up the range.
	target.call(&"set_up", Transform3D(firing_point.basis * Basis(Vector3.UP, PI), at), kind)
	targets.append(target)
	if has_meta(&"ballistics"):
		_wire(target, get_meta(&"ballistics"))


func _ground_under(at: Vector3) -> float:
	if _ray == null:
		_ray = PhysicsRayQueryParameters3D.new()
		_ray.collision_mask = LAYER_WORLD
	_ray.from = Vector3(at.x, 6.0, at.z)
	_ray.to = Vector3(at.x, -6.0, at.z)
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(_ray)
	# A roof or an awning is not the street.
	if hit.is_empty() or (hit["position"] as Vector3).y > 1.5:
		return NAN
	return (hit["position"] as Vector3).y


## The firing line: a painted strip, `width` metres long.
func _add_line(width: float) -> void:
	var strip: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(width, 0.006, 0.12)
	var paint: StandardMaterial3D = StandardMaterial3D.new()
	paint.albedo_color = Color(0.82, 0.80, 0.72)
	paint.roughness = 0.9
	box.material = paint
	strip.mesh = box
	strip.transform = firing_point * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.004, 0.0))
	add_child(strip)


func _add_wall(offset: Vector3, size: Vector3) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = LAYER_WORLD
	body.collision_mask = 0
	body.set_meta("surface", "building")
	body.transform = firing_point * Transform3D(Basis.IDENTITY, Vector3(offset.x, size.y * 0.5, -offset.z))
	var shape: CollisionShape3D = CollisionShape3D.new()
	var solid: BoxShape3D = BoxShape3D.new()
	solid.size = size
	shape.shape = solid
	body.add_child(shape)
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	var concrete: StandardMaterial3D = StandardMaterial3D.new()
	concrete.albedo_color = Color(0.56, 0.55, 0.52)
	concrete.roughness = 0.95
	box.material = concrete
	mesh.mesh = box
	body.add_child(mesh)
	add_child(body)


## A low post with the distance on it, facing the shooter.
func _add_sign(offset: Vector3, text: String) -> void:
	var post: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = Vector3(0.04, 0.5, 0.04)
	var dark: StandardMaterial3D = StandardMaterial3D.new()
	dark.albedo_color = Color(0.16, 0.17, 0.18)
	box.material = dark
	post.mesh = box
	post.transform = firing_point * Transform3D(Basis.IDENTITY, Vector3(offset.x, 0.25, -offset.z))
	add_child(post)
	var label: Label3D = Label3D.new()
	label.text = text
	label.font_size = 96
	label.pixel_size = 0.0022
	label.modulate = Color(0.92, 0.90, 0.82)
	label.outline_modulate = Color(0.05, 0.05, 0.05)
	label.outline_size = 16
	# Text reads from the side its +Z faces: back towards the shooter.
	label.transform = firing_point * Transform3D(Basis.IDENTITY, Vector3(offset.x, 0.66, -offset.z))
	add_child(label)
