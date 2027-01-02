extends Node3D
## Vehicles left at the kerb. They are our own invented shapes in ordinary colours, and
## they are real objects: hit one and it moves, at a cost to your own car.
##
## Each is a sleeping rigid body on a simple hull, so hundreds of them cost nothing until
## something touches them. They come and go with the tiles of the map: a tile's kerbs fill
## up once its ground is solid, a few vehicles a frame, and empty when the tile goes.

const BodyKit := preload("res://src/vehicles/body_kit.gd")
const CarVisual := preload("res://src/vehicles/car_visual.gd")
const MapData := preload("res://src/world/map_data.gd")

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

## The most vehicles put at the kerb in one frame, and the most taken away.
const PER_FRAME := 10
const AWAY_PER_FRAME := 24

## How many stand in the world now.
var count: int = 0

var _meshes: Dictionary = {}
var _hulls: Dictionary = {}
var _material: PhysicsMaterial = null
## Tile -> the vehicles standing in it.
var _by_tile: Dictionary = {}
## Vehicles still to be put out: [tile, shape, paint, where].
var _waiting: Array = []
## Vehicles of tiles that have gone, still to be taken away.
var _going: Array[RigidBody3D] = []
## Vehicles at the edge of what is in the world, with no ground under one wheel yet.
var _unstood: Array[RigidBody3D] = []
var _detail: int = 1


func setup() -> void:
	_material = PhysicsMaterial.new()
	_material.friction = 0.85
	_material.bounce = 0.05
	_detail = int(Game.settings.get("detail", 1))


## Fills a tile's kerbs. `slots` are the tile's own (the map build leaves the kerb clear
## beside each cordon).
func add_tile(key: Vector2i, slots: Array) -> void:
	if _by_tile.has(key):
		return
	_by_tile[key] = []
	for entry: Array in plan(key, slots):
		_waiting.append([key, entry[0], entry[1], entry[2]])
	# The new ground may be what a vehicle next door was waiting for. One that has been
	# knocked awake since is left where it has got to.
	var again: Array[RigidBody3D] = []
	for body: RigidBody3D in _unstood:
		if is_instance_valid(body) and not body.freeze and body.sleeping:
			again.append(body)
	_unstood.clear()
	if not again.is_empty():
		_settle(again)


## What will stand at a tile's kerbs: [shape, paint, where] for each vehicle. It depends
## only on the tile, so a street looks the same each time the player comes back to it,
## and a route can be planned round what is parked in a tile that is not in the world yet.
static func plan(key: Vector2i, slots: Array) -> Array:
	var out: Array = []
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 5150 + key.x * 73856093 + key.y * 19349663
	for slot: Dictionary in slots:
		var kind: String = str(slot.get("kind", "car"))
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
		out.append([shape_name, paint, Transform3D(Basis(Vector3.UP, -heading), at)])
	return out


## Takes a tile's vehicles away again.
func remove_tile(key: Vector2i) -> void:
	if not _by_tile.has(key):
		return
	for body: RigidBody3D in _by_tile[key]:
		if is_instance_valid(body):
			# out of sight and held still now; the rest of it a few at a time
			body.visible = false
			body.freeze = true
			_going.append(body)
			count -= 1
	_by_tile.erase(key)
	_waiting = _waiting.filter(func(entry: Array) -> bool: return entry[0] != key)


## Puts out everything that is still waiting, now: for a test that wants the street full.
func finish() -> void:
	while not _waiting.is_empty():
		_put_out(_waiting.size())


## Takes away, now, every vehicle that was waiting to be: for a test that jumps about.
func tidy() -> void:
	for body: RigidBody3D in _going:
		if is_instance_valid(body):
			body.free()
	_going.clear()


## Every vehicle standing in the world now.
func standing() -> Array[RigidBody3D]:
	var out: Array[RigidBody3D] = []
	for bodies: Array in _by_tile.values():
		for body: RigidBody3D in bodies:
			if is_instance_valid(body):
				out.append(body)
	return out


func set_detail(detail: int) -> void:
	_detail = detail
	for bodies: Array in _by_tile.values():
		for body: RigidBody3D in bodies:
			if is_instance_valid(body):
				_set_look(body, detail)


func _process(_delta: float) -> void:
	if not _waiting.is_empty():
		_put_out(PER_FRAME)
	for i: int in mini(AWAY_PER_FRAME, _going.size()):
		var body: RigidBody3D = _going.pop_back()
		if is_instance_valid(body):
			body.free()


func _put_out(most: int) -> void:
	var batch: Array[RigidBody3D] = []
	while not _waiting.is_empty() and batch.size() < most:
		var entry: Array = _waiting.pop_back()
		var body: RigidBody3D = _add(entry[1], entry[2], entry[3])
		(_by_tile[entry[0]] as Array).append(body)
		batch.append(body)
		count += 1
	if not batch.is_empty():
		_settle(batch)


func _set_look(body: RigidBody3D, detail: int) -> void:
	var mesh: MeshInstance3D = body.get_child(0)
	mesh.visibility_range_end = DRAW_DISTANCE[clampi(detail, 0, 2)]
	mesh.visibility_range_end_margin = 20.0
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if detail >= 1 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _add(shape_name: String, paint: Color, xform: Transform3D) -> RigidBody3D:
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
	body.set_meta(&"shape", shape_name)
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
	_set_look(body, _detail)
	add_child(body)
	return body


## Stands each of these vehicles on the road under its wheels, leaning as the road leans,
## then lets it go to sleep. The road is looked for near the height the vehicle was put
## at, so that on a bridge it is the bridge it stands on.
func _settle(bodies: Array[RigidBody3D]) -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	for body: RigidBody3D in bodies:
		if not is_instance_valid(body) or body.is_queued_for_deletion() or body.freeze:
			continue
		var stood: Transform3D = MapData.stand_on_ground(space, body.global_transform, BodyKit.wheel_positions(str(body.get_meta(&"shape"))))
		if stood == body.global_transform:
			# A wheel is over a part of the map that is not in the world yet: it is stood
			# again when that part arrives.
			_unstood.append(body)
			continue
		stood.origin += stood.basis.y * 0.01
		body.global_transform = stood
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO
		body.reset_physics_interpolation()
	# Being moved wakes a body, so they are put to sleep once the physics has seen the move.
	# Asleep they cost nothing until something runs into them.
	await get_tree().physics_frame
	for body: RigidBody3D in bodies:
		if is_instance_valid(body) and not body.is_queued_for_deletion() and not body.freeze:
			body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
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
