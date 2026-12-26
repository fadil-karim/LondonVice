extends Node3D
## The edge of the map is a police cordon. Every road out is closed: tape across it, and
## on the wider roads a patrol car parked across the way with its light going.
##
## The livery is our own invention: navy with one broad white band.

const BodyKit := preload("res://src/vehicles/body_kit.gd")
const CarVisual := preload("res://src/vehicles/car_visual.gd")
const TAPE_SHADER := preload("res://src/world/tape.gdshader")

const LAYER_WORLD := 1
const RENDER_LAYER := 2
const NAVY := Color(0.035, 0.060, 0.150)
const WHITE := Color(0.88, 0.89, 0.90)
## How close the player gets before being told the road is closed.
const WARN_DISTANCE := 34.0

var exits: Array = []

var _beacons: Array[MeshInstance3D] = []
var _flash: float = 0.0
var _warned: int = -1
var _poll: float = 0.0
var _car_mesh: ArrayMesh = null
var _tape_material: ShaderMaterial = null
var _post_material: StandardMaterial3D = null


func close_exits(map: RefCounted) -> void:
	exits = map.get(&"exits")
	_tape_material = ShaderMaterial.new()
	_tape_material.shader = TAPE_SHADER
	_post_material = StandardMaterial3D.new()
	_post_material.albedo_color = Color(0.82, 0.83, 0.84)
	_post_material.roughness = 0.7
	_car_mesh = BodyKit.build("estate", true, {"band": true, "beacon": true})
	var hull: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
	hull.points = BodyKit.collision_points("estate")
	for exit: Dictionary in exits:
		_close(exit, hull)
	_wall_boundary(map.get(&"boundary"))


func _process(delta: float) -> void:
	# Blue lights: two quick flashes, a pause, like a real light bar.
	_flash = fmod(_flash + delta, 1.0)
	var on: bool = _flash < 0.07 or (_flash > 0.14 and _flash < 0.21)
	var level: Vector2 = Vector2(0.0, 1.0 if on else 0.04)
	for beacon: MeshInstance3D in _beacons:
		beacon.set_instance_shader_parameter(&"extra_lamps", level)

	_poll -= delta
	if _poll > 0.0:
		return
	_poll = 0.25
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	var here: Vector3 = camera.global_position
	var nearest: int = -1
	var nearest_distance: float = WARN_DISTANCE
	for i: int in exits.size():
		var exit: Dictionary = exits[i]
		var d: float = Vector2(here.x - float(exit["x"]), here.z - float(exit["z"])).length()
		if d < nearest_distance:
			nearest_distance = d
			nearest = i
	if nearest >= 0 and nearest != _warned:
		Game.say("Road closed. Police cordon.")
	_warned = nearest


func _close(exit: Dictionary, hull: ConvexPolygonShape3D) -> void:
	var out: Vector3 = Vector3(float(exit.get("dir_x", 0.0)), 0.0, float(exit.get("dir_z", 1.0))).normalized()
	var at: Vector3 = Vector3(float(exit["x"]), float(exit.get("y", 0.0)), float(exit["z"]))
	var street: float = maxf(float(exit.get("street_width", exit.get("width", 6.0))), 3.0)
	# x runs across the road and -z points out of the map.
	var across: Vector3 = Vector3.UP.cross(-out).normalized()
	var basis: Basis = Basis(across, Vector3.UP, -out)

	# Something solid just past the tape, so nothing gets through whatever it hits.
	var wall: StaticBody3D = StaticBody3D.new()
	wall.collision_layer = LAYER_WORLD
	wall.set_meta(&"surface", "building")
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(street + 8.0, 30.0, 1.0)
	var box_node: CollisionShape3D = CollisionShape3D.new()
	box_node.shape = box
	wall.add_child(box_node)
	wall.transform = Transform3D(basis, at + out * 3.2 + Vector3(0.0, 15.0, 0.0))
	add_child(wall)

	# Tape between posts, right across the street.
	var half: float = street * 0.5 + 0.4
	var tape: MeshInstance3D = MeshInstance3D.new()
	var strip: QuadMesh = QuadMesh.new()
	strip.size = Vector2(half * 2.0, 0.085)
	tape.mesh = strip
	tape.material_override = _tape_material
	tape.set_instance_shader_parameter(&"length_m", half * 2.0)
	tape.transform = Transform3D(basis, at + Vector3(0.0, 0.98, 0.0))
	tape.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tape.visibility_range_end = 220.0
	add_child(tape)
	var posts: int = maxi(2, int(ceil(half * 2.0 / 4.5)) + 1)
	for i: int in posts:
		var post: MeshInstance3D = MeshInstance3D.new()
		var cylinder: CylinderMesh = CylinderMesh.new()
		cylinder.top_radius = 0.03
		cylinder.bottom_radius = 0.03
		cylinder.height = 1.05
		cylinder.radial_segments = 8
		cylinder.rings = 1
		post.mesh = cylinder
		post.material_override = _post_material
		post.position = at + across * lerpf(-half, half, float(i) / float(posts - 1)) + Vector3(0.0, 0.525, 0.0)
		post.visibility_range_end = 160.0
		add_child(post)

	# A patrol car across any road wide enough to take one.
	if str(exit.get("kind", "road")) == "road" and street >= 5.5:
		var car: StaticBody3D = StaticBody3D.new()
		car.collision_layer = LAYER_WORLD
		car.set_meta(&"surface", "building")
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.shape = hull
		car.add_child(shape)
		var mesh: MeshInstance3D = MeshInstance3D.new()
		mesh.mesh = _car_mesh
		mesh.material_override = CarVisual.paint_material()
		mesh.layers = RENDER_LAYER
		mesh.set_instance_shader_parameter(&"paint", NAVY)
		mesh.set_instance_shader_parameter(&"paint_two", WHITE)
		mesh.set_instance_shader_parameter(&"lamps", Vector4(0.22, 0.28, 0.0, 0.0))
		mesh.visibility_range_end = 320.0
		car.add_child(mesh)
		_beacons.append(mesh)
		for side: float in [-1.0, 1.0]:
			var word: Label3D = Label3D.new()
			word.text = "POLICE"
			word.font_size = 64
			word.pixel_size = 0.0034
			word.modulate = NAVY
			word.outline_size = 0
			word.shaded = false
			word.double_sided = false
			word.position = Vector3(side * 0.925, 0.72, 0.35)
			word.rotation = Vector3(0.0, side * PI * 0.5, 0.0)
			word.visibility_range_end = 60.0
			car.add_child(word)
		# Nose-on to the kerb, a little way in from the tape, slightly off square.
		var yaw: Basis = basis.rotated(Vector3.UP, PI * 0.5 + 0.12)
		car.transform = Transform3D(yaw, at - out * 3.4 + Vector3(0.0, 0.01, 0.0))
		add_child(car)


## A wall round the whole playable area, in case a gap between buildings is ever found.
func _wall_boundary(corners: Array) -> void:
	if corners.size() < 3:
		return
	var centre: Vector2 = Vector2.ZERO
	for corner: Array in corners:
		centre += Vector2(float(corner[0]), float(corner[1]))
	centre /= float(corners.size())
	for i: int in corners.size():
		var a: Vector2 = Vector2(float(corners[i][0]), float(corners[i][1]))
		var b: Vector2 = Vector2(float(corners[(i + 1) % corners.size()][0]), float(corners[(i + 1) % corners.size()][1]))
		var mid: Vector2 = (a + b) * 0.5
		var along: Vector2 = (b - a).normalized()
		var outward: Vector2 = Vector2(-along.y, along.x)
		if outward.dot(mid - centre) < 0.0:
			outward = -outward
		var wall: StaticBody3D = StaticBody3D.new()
		wall.collision_layer = LAYER_WORLD
		wall.set_meta(&"surface", "building")
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(a.distance_to(b) + 8.0, 60.0, 2.0)
		var node: CollisionShape3D = CollisionShape3D.new()
		node.shape = box
		wall.add_child(node)
		var z_axis: Vector3 = Vector3(outward.x, 0.0, outward.y)
		var x_axis: Vector3 = Vector3.UP.cross(z_axis).normalized()
		var place: Vector2 = mid + outward * 5.0
		wall.transform = Transform3D(Basis(x_axis, Vector3.UP, z_axis), Vector3(place.x, 30.0, place.y))
		add_child(wall)
