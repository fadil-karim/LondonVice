extends RefCounted
## Turns a modelled vehicle into meshes the game draws like every other vehicle.
##
## Models are our own designs, made in Blender by the scripts in tools/blender/ and saved
## as glTF with one flat-coloured material per kind of surface (paint, glass, lamps and so
## on). Here each part becomes one surface whose vertex colours say what every face is
## made of, drawn by res://src/vehicles/vehicle_paint.gdshader, so a modelled car takes
## its paint and lamp levels the same way the code-built ones do. Window glass is kept as
## a second, see-through surface so the cabin shows.
##
## What a model must hold: a mesh node called `body`, four called `wheel_fl`, `wheel_fr`,
## `wheel_rl` and `wheel_rr` with their origins at the hub centres, and optionally a
## steering wheel called `steering` that turns about its own Y axis. (Not "steering_wheel":
## the importer turns any node whose name ends in "wheel" into a physics wheel.) The nose
## points along -Z, the ground is Y = 0 and the origin is the middle of the wheelbase, as
## in the physics.

const BodyKit := preload("res://src/vehicles/body_kit.gd")
const PAINT_SHADER := preload("res://src/vehicles/vehicle_paint.gdshader")
const GLASS_SHADER := preload("res://src/vehicles/vehicle_glass.gdshader")

## What each material name in a model is made of, for the paint shader.
const KINDS: Dictionary = {
	"paint": BodyKit.KIND_PAINT,
	"paint_ghost": BodyKit.KIND_GHOST,
	"trim_black": BodyKit.KIND_TRIM,
	"interior": BodyKit.KIND_TRIM,
	"tyre": BodyKit.KIND_TRIM,
	"rim": BodyKit.KIND_PLATE,
	"badge": BodyKit.KIND_RIM,
	"plate_white": BodyKit.KIND_PLATE,
	"plate_yellow": BodyKit.KIND_PLATE,
	"headlight": BodyKit.KIND_HEAD,
	"taillight": BodyKit.KIND_TAIL,
	"reverse_light": BodyKit.KIND_REVERSE,
}
## Indicators share one material in a model; the side a face is on says which lamp it is.
const INDICATORS: Array[String] = ["indicator_front", "indicator_rear"]
const GLASS := "glass"
## Node names in a model, in the order the physics keeps its wheels.
const WHEEL_NODES: Array[String] = ["wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"]

static var _cache: Dictionary = {}
static var _paint_material: ShaderMaterial = null


## The material every vehicle body and wheel shares.
static func paint_material() -> ShaderMaterial:
	if _paint_material == null:
		_paint_material = ShaderMaterial.new()
		_paint_material.shader = PAINT_SHADER
	return _paint_material


## Loads a model and returns its parts, or an empty dictionary if it cannot be read:
##   body: ArrayMesh            surface 0 painted, surface 1 glass if the model has any
##   wheels: Array[ArrayMesh]   front left, front right, rear left, rear right
##   wheel_positions: Array[Vector3]   hub centres
##   steering_wheel: ArrayMesh or null, steering_wheel_transform: Transform3D
##   paint: Color               the colour the model was painted in
##   headlights: Array[Vector3] middle of the left and of the right headlamps
##   bounds: AABB               of the body, door mirrors included
static func load_model(path: String) -> Dictionary:
	if _cache.has(path):
		return _cache[path]
	var out: Dictionary = {}
	_cache[path] = out
	if not ResourceLoader.exists(path):
		push_warning("no vehicle model at %s" % path)
		return out
	var packed: PackedScene = load(path) as PackedScene
	if packed == null:
		push_warning("%s is not a scene" % path)
		return out
	var root: Node = packed.instantiate()
	var body: MeshInstance3D = _find(root, "body")
	var wheels: Array[ArrayMesh] = []
	var spots: Array[Vector3] = []
	var converted: Dictionary = {}
	for wheel_name: String in WHEEL_NODES:
		var node: MeshInstance3D = _find(root, wheel_name)
		if node == null or node.mesh == null:
			break
		if not converted.has(node.mesh):
			converted[node.mesh] = _convert(node.mesh, {})
		wheels.append(converted[node.mesh])
		spots.append(node.position)
	if body != null and body.mesh != null and wheels.size() == 4:
		var notes: Dictionary = {}
		out["body"] = _convert(body.mesh, notes)
		out["wheels"] = wheels
		out["wheel_positions"] = spots
		out["bounds"] = body.mesh.get_aabb()
		out["paint"] = notes.get("paint", Color(0.45, 0.47, 0.5))
		out["headlights"] = notes.get("headlights", [])
		var steering: MeshInstance3D = _find(root, "steering")
		var has_steering: bool = steering != null and steering.mesh != null
		out["steering_wheel"] = _convert(steering.mesh, {}) if has_steering else null
		out["steering_wheel_transform"] = steering.transform if has_steering else Transform3D.IDENTITY
	else:
		push_warning("%s is not a vehicle model: it needs a body and four wheels" % path)
	root.free()
	return out


static func _find(root: Node, node_name: String) -> MeshInstance3D:
	return root.find_child(node_name, true, false) as MeshInstance3D


## One mesh, redrawn in at most two surfaces: everything solid, then the glass.
static func _convert(mesh: Mesh, notes: Dictionary) -> ArrayMesh:
	var points: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	var glass_points: PackedVector3Array = PackedVector3Array()
	var glass_normals: PackedVector3Array = PackedVector3Array()
	var glass_indices: PackedInt32Array = PackedInt32Array()
	var glass_material: ShaderMaterial = null
	var head_left: Vector3 = Vector3.ZERO
	var head_right: Vector3 = Vector3.ZERO
	var head_counts: Vector2i = Vector2i.ZERO

	for surface: int in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(surface)
		var surface_points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var surface_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var surface_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var source: BaseMaterial3D = mesh.surface_get_material(surface) as BaseMaterial3D
		var slot: String = source.resource_name if source != null else ""
		var shown: Color = source.albedo_color if source != null else Color(0.5, 0.5, 0.5)
		# A material's colour is kept as it looks on screen; the paint shader works on plain light.
		var base: Color = shown.srgb_to_linear()

		if slot == GLASS:
			var first_glass: int = glass_points.size()
			glass_points.append_array(surface_points)
			glass_normals.append_array(surface_normals)
			for index: int in surface_indices:
				glass_indices.append(first_glass + index)
			if glass_material == null:
				glass_material = ShaderMaterial.new()
				glass_material.shader = GLASS_SHADER
				glass_material.set_shader_parameter(&"tint", Color(shown.r, shown.g, shown.b))
				glass_material.set_shader_parameter(&"opacity", shown.a)
			continue

		var first: int = points.size()
		points.append_array(surface_points)
		normals.append_array(surface_normals)
		for index: int in surface_indices:
			indices.append(first + index)
		var surface_colors: PackedColorArray = PackedColorArray()
		surface_colors.resize(surface_points.size())
		if INDICATORS.has(slot):
			for i: int in surface_points.size():
				var kind: float = BodyKit.KIND_INDICATOR_LEFT if surface_points[i].x < 0.0 else BodyKit.KIND_INDICATOR_RIGHT
				surface_colors[i] = Color(base.r, base.g, base.b, kind)
		else:
			if not KINDS.has(slot):
				push_warning("model material '%s' is not one the game knows; drawn as trim" % slot)
			surface_colors.fill(Color(base.r, base.g, base.b, float(KINDS.get(slot, BodyKit.KIND_TRIM))))
		colors.append_array(surface_colors)
		if slot == "paint":
			notes["paint"] = Color(shown.r, shown.g, shown.b)
		elif slot == "headlight":
			for point: Vector3 in surface_points:
				if point.x < 0.0:
					head_left += point
					head_counts.x += 1
				else:
					head_right += point
					head_counts.y += 1

	if head_counts.x > 0 and head_counts.y > 0:
		notes["headlights"] = [head_left / float(head_counts.x), head_right / float(head_counts.y)]

	var out: ArrayMesh = ArrayMesh.new()
	if not points.is_empty():
		var solid: Array = []
		solid.resize(Mesh.ARRAY_MAX)
		solid[Mesh.ARRAY_VERTEX] = points
		solid[Mesh.ARRAY_NORMAL] = normals
		solid[Mesh.ARRAY_COLOR] = colors
		solid[Mesh.ARRAY_INDEX] = indices
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, solid)
		out.surface_set_material(out.get_surface_count() - 1, paint_material())
	if not glass_points.is_empty():
		var glass: Array = []
		glass.resize(Mesh.ARRAY_MAX)
		glass[Mesh.ARRAY_VERTEX] = glass_points
		glass[Mesh.ARRAY_NORMAL] = glass_normals
		glass[Mesh.ARRAY_INDEX] = glass_indices
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, glass)
		out.surface_set_material(out.get_surface_count() - 1, glass_material)
	return out
