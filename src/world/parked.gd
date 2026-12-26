extends Node3D
## Vehicles left at the kerb. They are our own invented shapes in ordinary colours, and
## they are real objects: hit one and it moves, at a cost to your own car.
##
## Each is a sleeping rigid body on a simple hull, so hundreds of them cost nothing until
## something touches them.

const BodyKit := preload("res://src/vehicles/body_kit.gd")
const CarVisual := preload("res://src/vehicles/car_visual.gd")

const LAYER_WORLD := 1
const LAYER_PROPS := 2
const LAYER_VEHICLES := 4
const RENDER_LAYER := 2

## Ordinary car colours with how common each is. White vans are picked separately.
const PAINTS: Array = [
	[Color(0.045, 0.047, 0.052), 16], [Color(0.33, 0.34, 0.36), 16], [Color(0.58, 0.60, 0.62), 12],
	[Color(0.84, 0.85, 0.84), 14], [Color(0.07, 0.11, 0.24), 8], [Color(0.11, 0.24, 0.42), 5],
	[Color(0.43, 0.05, 0.06), 7], [Color(0.10, 0.19, 0.14), 3], [Color(0.36, 0.30, 0.24), 3],
	[Color(0.62, 0.36, 0.08), 1], [Color(0.20, 0.27, 0.30), 4],
]
const CAR_SHAPES: Array = [["hatch", 9], ["saloon", 5], ["estate", 5]]
## How far away a parked vehicle is still drawn, by detail setting.
const DRAW_DISTANCE: Array[float] = [170.0, 260.0, 380.0]

var count: int = 0

var _meshes: Dictionary = {}
var _hulls: Dictionary = {}
var _material: PhysicsMaterial = null
var _bodies: Array[RigidBody3D] = []


func fill(map: RefCounted) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 5150
	_material = PhysicsMaterial.new()
	_material.friction = 0.85
	_material.bounce = 0.05
	var exits: Array = map.get(&"exits")
	for slot: Dictionary in map.get(&"parking"):
		var kind: String = str(slot.get("kind", "car"))
		# The police have cleared the kerb beside each cordon.
		var blocked: bool = false
		for exit: Dictionary in exits:
			if Vector2(float(slot["x"]) - float(exit["x"]), float(slot["z"]) - float(exit["z"])).length() < 11.0:
				blocked = true
				break
		if blocked:
			continue
		var shape_name: String = ""
		var paint: Color = _pick(PAINTS, rng)
		if kind == "van":
			shape_name = "van"
			if rng.randf() < 0.7:
				paint = Color(0.86, 0.87, 0.86)
		elif kind == "car":
			shape_name = _pick(CAR_SHAPES, rng)
		else:
			# Two-wheelers arrive with the motorbike.
			continue
		# Leave the odd gap, as real kerbs have.
		if rng.randf() < 0.12:
			continue
		var heading: float = deg_to_rad(float(slot.get("heading_deg", 0.0)))
		# Half of them face the other way; nobody parks in formation.
		if rng.randf() < 0.5 and kind != "van":
			heading += PI
		heading += rng.randf_range(-0.035, 0.035)
		var at: Vector3 = Vector3(float(slot["x"]), float(slot.get("y", 0.0)) + 0.02, float(slot["z"]))
		_add(shape_name, paint, Transform3D(Basis(Vector3.UP, -heading), at))
	count = _bodies.size()
	set_detail(int(Game.settings.get("detail", 1)))
	_settle.call_deferred()


func set_detail(detail: int) -> void:
	var reach: float = DRAW_DISTANCE[clampi(detail, 0, 2)]
	for body: RigidBody3D in _bodies:
		var mesh: MeshInstance3D = body.get_child(0)
		mesh.visibility_range_end = reach
		mesh.visibility_range_end_margin = 20.0
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if detail >= 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _add(shape_name: String, paint: Color, xform: Transform3D) -> void:
	if not _meshes.has(shape_name):
		_meshes[shape_name] = BodyKit.build(shape_name, true)
		var hull: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		hull.points = BodyKit.collision_points(shape_name)
		_hulls[shape_name] = hull
	var d: Dictionary = BodyKit.dimensions(shape_name)
	var body: RigidBody3D = RigidBody3D.new()
	body.mass = float(d["mass"])
	body.collision_layer = LAYER_PROPS
	body.collision_mask = LAYER_WORLD | LAYER_PROPS | LAYER_VEHICLES
	body.physics_material_override = _material
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3(0.0, 0.42, 0.1)
	body.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	# Brakes on and in gear: it takes a real shove to move one, and it soon stops.
	body.linear_damp = 0.6
	body.angular_damp = 1.2
	body.can_sleep = true
	body.set_meta(&"surface", "vehicle")
	var mesh: MeshInstance3D = MeshInstance3D.new()
	mesh.mesh = _meshes[shape_name]
	mesh.material_override = CarVisual.paint_material()
	mesh.layers = RENDER_LAYER
	mesh.set_instance_shader_parameter(&"paint", paint)
	mesh.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	body.add_child(mesh)
	var shape: CollisionShape3D = CollisionShape3D.new()
	shape.shape = _hulls[shape_name]
	body.add_child(shape)
	body.transform = xform
	add_child(body)
	_bodies.append(body)


## Stands every vehicle on the road under it, then lets it go to sleep.
func _settle() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()
	query.collision_mask = LAYER_WORLD
	for body: RigidBody3D in _bodies:
		var at: Vector3 = body.global_position
		query.from = at + Vector3(0.0, 3.0, 0.0)
		query.to = at + Vector3(0.0, -6.0, 0.0)
		var hit: Dictionary = space.intersect_ray(query)
		if not hit.is_empty():
			body.global_position = Vector3(at.x, (hit["position"] as Vector3).y + 0.01, at.z)
			body.reset_physics_interpolation()
		body.sleeping = true


static func _pick(table: Array, rng: RandomNumberGenerator) -> Variant:
	var total: int = 0
	for row: Array in table:
		total += int(row[1])
	var roll: int = rng.randi_range(0, total - 1)
	for row: Array in table:
		roll -= int(row[1])
		if roll < 0:
			return row[0]
	return table[0][0]
