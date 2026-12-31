extends RefCounted
## Reads a weapon's model: the meshes that are drawn and the points marked on it.
##
## The three weapons are modelled in Blender by tools/blender/weapons.py and saved under
## res://assets/weapons/. Each model has its origin where the firing hand closes round the
## grip and its barrel along -Z, and carries named points: `muzzle`, `eject` (where spent
## cases leave), `support` (where the other hand holds), `sight_rear` and `sight_front`,
## `slide_back` (where the moving part ends up when it is right back) and, on the long
## guns, `stock` (the middle of the butt plate) and, on the shotgun, `port` (where shells
## go in). The moving part is a mesh called `slide`; the magazine is `magazine`; a spent
## case is `case`.
##
## A copy of the project without the models still works: plain blocks stand in and the
## points fall back to the figures below.

const PATH := "res://assets/weapons/%s/%s.glb"

## Used when there is no model. Metres, in the weapon's own space.
const STAND_INS: Dictionary = {
	"pistol": {
		"muzzle": Vector3(0.0, 0.070, -0.150), "eject": Vector3(0.012, 0.078, -0.040),
		"support": Vector3(-0.018, -0.012, -0.022), "sight_rear": Vector3(0.0, 0.092, 0.020),
		"sight_front": Vector3(0.0, 0.092, -0.135), "slide": Vector3(0.0, 0.075, -0.06),
		"slide_back": Vector3(0.0, 0.075, -0.015), "size": Vector3(0.028, 0.135, 0.19),
	},
	"rifle": {
		"muzzle": Vector3(0.0, 0.070, -0.640), "eject": Vector3(0.022, 0.075, -0.090),
		"support": Vector3(0.0, 0.030, -0.330), "sight_rear": Vector3(0.0, 0.118, -0.170),
		"sight_front": Vector3(0.0, 0.118, -0.560), "slide": Vector3(0.0, 0.085, -0.10),
		"slide_back": Vector3(0.0, 0.085, -0.02), "stock": Vector3(0.0, 0.020, 0.335),
		"size": Vector3(0.045, 0.21, 0.88),
	},
	"shotgun": {
		"muzzle": Vector3(0.0, 0.072, -0.700), "eject": Vector3(0.024, 0.074, -0.100),
		"support": Vector3(0.0, 0.020, -0.350), "sight_rear": Vector3(0.0, 0.110, -0.080),
		"sight_front": Vector3(0.0, 0.110, -0.680), "slide": Vector3(0.0, 0.074, -0.10),
		"slide_back": Vector3(0.0, 0.074, -0.03), "stock": Vector3(0.0, 0.010, 0.340),
		"port": Vector3(0.0, 0.020, -0.120), "size": Vector3(0.045, 0.19, 1.0),
	},
}
const POINTS: Array[String] = ["muzzle", "eject", "support", "sight_rear", "sight_front", "slide_back", "stock", "port"]

static var _cache: Dictionary = {}
static var _outlines: Dictionary = {}


static func has_model(key: String) -> bool:
	return ResourceLoader.exists(PATH % [key, key])


## The points marked on a weapon, in its own space, plus `modelled` (true when they were
## read from a model) and `slide` (where the moving part rests).
static func points(key: String) -> Dictionary:
	if _cache.has(key):
		return _cache[key]
	var out: Dictionary = (STAND_INS.get(key, STAND_INS["pistol"]) as Dictionary).duplicate()
	out["modelled"] = false
	if has_model(key):
		var packed: PackedScene = load(PATH % [key, key])
		if packed != null:
			var root: Node3D = packed.instantiate()
			for point: String in POINTS:
				var node: Node3D = root.find_child(point, true, false) as Node3D
				if node != null:
					out[point] = _place_of(node, root)
			var slide: Node3D = root.find_child("slide", true, false) as Node3D
			if slide != null:
				out["slide"] = _place_of(slide, root)
			out["modelled"] = true
			root.free()
	_cache[key] = out
	return out


## A copy of the weapon to draw, or blocks of about the right size if there is no model.
## The node holds children called `frame` and `slide`, and `magazine` where it has one.
static func build(key: String) -> Node3D:
	if has_model(key):
		var packed: PackedScene = load(PATH % [key, key])
		if packed != null:
			var root: Node3D = packed.instantiate()
			root.name = "Weapon_%s" % key
			return root
	return _stand_in(key)


## The mesh of one spent case, or null if the model has none.
static func case_mesh(key: String) -> Mesh:
	if not has_model(key):
		return null
	var packed: PackedScene = load(PATH % [key, key])
	if packed == null:
		return null
	var root: Node3D = packed.instantiate()
	var node: MeshInstance3D = root.find_child("case", true, false) as MeshInstance3D
	var mesh: Mesh = node.mesh if node != null else null
	root.free()
	return mesh


## The weapon seen from its right side as a flat shape, to print on the screen: a mesh of
## triangles in metres with the muzzle to the right and up being up the screen (so y runs
## downwards, as it does on a screen), and `rect`, the box it fills. It is cut from the
## model itself, so whatever the model becomes, its picture follows.
static func outline(key: String) -> Dictionary:
	if _outlines.has(key):
		return _outlines[key]
	var root: Node3D = build(key)
	var flat: PackedVector2Array = PackedVector2Array()
	var todo: Array[Node] = [root]
	while not todo.is_empty():
		var node: Node = todo.pop_back()
		todo.append_array(node.get_children())
		var part: MeshInstance3D = node as MeshInstance3D
		# The spent case lies loose in the model, to be thrown out when a shot is fired.
		if part == null or part.mesh == null or part.name == &"case":
			continue
		var xf: Transform3D = Transform3D.IDENTITY
		var at: Node = part
		while at != null and at != root:
			if at is Node3D:
				xf = (at as Node3D).transform * xf
			at = at.get_parent()
		for surface: int in part.mesh.get_surface_count():
			var arrays: Array = part.mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var order: Variant = arrays[Mesh.ARRAY_INDEX]
			var count: int = (order as PackedInt32Array).size() if order is PackedInt32Array else points.size()
			for i: int in count:
				var point: Vector3 = xf * points[(order as PackedInt32Array)[i] if order is PackedInt32Array else i]
				flat.append(Vector2(-point.z, -point.y))
	root.free()
	var rect: Rect2 = Rect2(flat[0], Vector2.ZERO) if not flat.is_empty() else Rect2()
	for point: Vector2 in flat:
		rect = rect.expand(point)
	var mesh: ArrayMesh = ArrayMesh.new()
	if flat.size() >= 3:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = flat
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var out: Dictionary = {"mesh": mesh, "rect": rect, "triangles": flat.size() / 3}
	_outlines[key] = out
	return out


## Where a node sits relative to the top of its model, without needing the scene tree.
static func _place_of(node: Node3D, root: Node3D) -> Vector3:
	var xf: Transform3D = Transform3D.IDENTITY
	var at: Node = node
	while at != null and at != root:
		if at is Node3D:
			xf = (at as Node3D).transform * xf
		at = at.get_parent()
	return (root.transform * xf).origin if at == root else xf.origin


static func _stand_in(key: String) -> Node3D:
	var info: Dictionary = STAND_INS.get(key, STAND_INS["pistol"])
	var size: Vector3 = info["size"]
	var root: Node3D = Node3D.new()
	root.name = "Weapon_%s" % key
	var dark: StandardMaterial3D = StandardMaterial3D.new()
	dark.albedo_color = Color(0.09, 0.09, 0.10)
	dark.roughness = 0.6
	var muzzle: Vector3 = info["muzzle"]
	# A grip, and a barrel block from the back of the weapon to the muzzle.
	var back: float = (info["stock"] as Vector3).z if info.has("stock") else 0.035
	for part: Array in [
		["frame", Vector3(0.0, -0.02, 0.0), Vector3(size.x, 0.10, 0.045)],
		["slide", Vector3(0.0, muzzle.y, (muzzle.z + back) * 0.5), Vector3(size.x, 0.036, back - muzzle.z)],
	]:
		var mesh: MeshInstance3D = MeshInstance3D.new()
		mesh.name = str(part[0])
		var box: BoxMesh = BoxMesh.new()
		box.size = part[2]
		box.material = dark
		mesh.mesh = box
		mesh.position = part[1]
		root.add_child(mesh)
	return root
