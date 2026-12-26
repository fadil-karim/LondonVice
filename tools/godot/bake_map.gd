extends SceneTree
## Turns the arrays written by tools/map/build.py into map_data/built/soho.scn.
##
## Run headless from the project root:
##   godot --headless --path . --script res://tools/godot/bake_map.gd
## Optional, for tests: -- <bake dir> <scene path>   (both res:// paths)
## Add --force after the -- to bake even when nothing changed.
##
## Godot gives every node of a packed scene a random id, so two bakes of the same input never
## come out byte for byte the same. To keep the built file (and git) quiet, the bake puts a
## fingerprint of its input on the root node (meta "bake_input") and leaves an existing scene
## alone when the fingerprint still matches.
##
## Scene layout:
##   Soho (Node3D)
##     Ground    MeshInstance3D chunks + StaticBody3D colliders (meta "surface": road | pavement | grass)
##     Buildings MeshInstance3D chunks + StaticBody3D colliders (meta "surface": building)
##     Markings  MeshInstance3D chunks, no collision
## Materials are referenced from res://src/world/, not embedded.

var BAKE_DIR := "res://map_data/cache/bake/"
var OUT_PATH := "res://map_data/built/soho.scn"
const MATERIALS := {
	"ground": "res://src/world/ground_material.tres",
	"building": "res://src/world/building_material.tres",
	"marking": "res://src/world/marking_material.tres",
}
const GROUPS: Array[String] = ["Ground", "Buildings", "Markings"]


var _force := false


func _init() -> void:
	var args: Array[String] = []
	for arg: String in OS.get_cmdline_user_args():
		if arg == "--force":
			_force = true
		else:
			args.append(arg)
	if args.size() >= 2:
		BAKE_DIR = args[0] if args[0].ends_with("/") else args[0] + "/"
		OUT_PATH = args[1]
	var code := _bake()
	quit(code)


## A fingerprint of everything the baked scene depends on: the arrays, their manifest, this
## script and the engine version.
func _fingerprint(manifest_text: String, data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var chunk := 1 << 20
	var at := 0
	while at < data.size():
		ctx.update(data.slice(at, mini(at + chunk, data.size())))
		at += chunk
	ctx.update(manifest_text.to_utf8_buffer())
	var own: Script = get_script()
	ctx.update(FileAccess.get_file_as_string(own.resource_path).to_utf8_buffer())
	ctx.update(str(Engine.get_version_info().get("string", "")).to_utf8_buffer())
	return ctx.finish().hex_encode()


## The fingerprint stored on the root of an already baked scene, or "" when there is none.
func _baked_fingerprint() -> String:
	if not FileAccess.file_exists(OUT_PATH):
		return ""
	var old: PackedScene = ResourceLoader.load(OUT_PATH, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if old == null:
		return ""
	var state := old.get_state()
	if state.get_node_count() == 0:
		return ""
	for i: int in state.get_node_property_count(0):
		if state.get_node_property_name(0, i) == &"metadata/bake_input":
			return str(state.get_node_property_value(0, i))
	return ""


func _write_summary(summary: Dictionary) -> void:
	var f := FileAccess.open(BAKE_DIR + "bake_result.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(summary))
		f.close()


func _slice(data: PackedByteArray, span: Array) -> PackedByteArray:
	var start: int = int(span[0])
	return data.slice(start, start + int(span[1]))


func _bake() -> int:
	var t0 := Time.get_ticks_msec()
	var manifest_text := FileAccess.get_file_as_string(BAKE_DIR + "manifest.json")
	if manifest_text.is_empty():
		push_error("bake: no manifest at " + BAKE_DIR + " (run tools/map/build.py first)")
		return 1
	var manifest: Dictionary = JSON.parse_string(manifest_text)
	var data := FileAccess.get_file_as_bytes(BAKE_DIR + "data.bin")
	if data.is_empty():
		push_error("bake: data.bin is missing or empty")
		return 1

	var tri_sum := 0
	for entry: Dictionary in manifest["meshes"]:
		tri_sum += int(entry["triangles"])
	var col_sum := 0
	for entry: Dictionary in manifest["colliders"]:
		col_sum += int(entry["triangles"])
	var fingerprint := _fingerprint(manifest_text, data)
	if not _force and _baked_fingerprint() == fingerprint:
		var kept := FileAccess.get_file_as_bytes(OUT_PATH).size()
		print("bake: %d meshes (%d triangles), %d colliders (%d triangles): %s is up to date, left as it is" % [
			manifest["meshes"].size(), tri_sum, manifest["colliders"].size(), col_sum, OUT_PATH])
		_write_summary({
			"meshes": manifest["meshes"].size(), "render_triangles": tri_sum,
			"colliders": manifest["colliders"].size(), "collision_triangles": col_sum,
			"scene_bytes": kept, "rebaked": false, "bake_input": fingerprint,
		})
		return 0

	var materials := {}
	for key: String in MATERIALS:
		var mat: Material = load(MATERIALS[key])
		if mat == null:
			push_error("bake: cannot load material " + str(MATERIALS[key]))
			return 1
		materials[key] = mat

	var root := Node3D.new()
	root.name = "Soho"
	root.set_meta("bake_input", fingerprint)
	var groups := {}
	for g in GROUPS:
		var n := Node3D.new()
		n.name = g
		root.add_child(n)
		n.owner = root
		groups[g] = n

	var tri_total := 0
	for entry: Dictionary in manifest["meshes"]:
		var arrays_info: Dictionary = entry["arrays"]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _slice(data, arrays_info["pos"]).to_vector3_array()
		arrays[Mesh.ARRAY_NORMAL] = _slice(data, arrays_info["normal"]).to_vector3_array()
		if arrays_info.has("uv"):
			arrays[Mesh.ARRAY_TEX_UV] = _slice(data, arrays_info["uv"]).to_vector2_array()
		if arrays_info.has("uv2"):
			arrays[Mesh.ARRAY_TEX_UV2] = _slice(data, arrays_info["uv2"]).to_vector2_array()
		if arrays_info.has("colour"):
			arrays[Mesh.ARRAY_COLOR] = _slice(data, arrays_info["colour"]).to_color_array()
		var flags := 0
		if arrays_info.has("custom0"):
			arrays[Mesh.ARRAY_CUSTOM0] = _slice(data, arrays_info["custom0"]).to_float32_array()
			flags |= Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		arrays[Mesh.ARRAY_INDEX] = _slice(data, arrays_info["index"]).to_int32_array()
		var mesh := ArrayMesh.new()
		# A fixed id in place of the random one the saver would make up, so that the same input
		# bakes to the same file, byte for byte.
		mesh.resource_scene_unique_id = "mesh_" + str(entry["name"])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		mesh.surface_set_material(0, materials[entry["material"]])
		var mi := MeshInstance3D.new()
		mi.name = entry["name"]
		mi.mesh = mesh
		if not bool(entry.get("cast_shadow", true)):
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var parent: Node3D = groups[entry["group"]]
		parent.add_child(mi)
		mi.owner = root
		tri_total += int(entry["triangles"])

	var col_tris := 0
	for entry: Dictionary in manifest["colliders"]:
		var faces := _slice(data, entry["data"]).to_vector3_array()
		var shape := ConcavePolygonShape3D.new()
		shape.resource_scene_unique_id = "shape_" + str(entry["name"])
		shape.set_faces(faces)
		var body := StaticBody3D.new()
		body.name = entry["name"]
		body.collision_layer = 1
		body.collision_mask = 0
		body.set_meta("surface", entry["surface"])
		var cs := CollisionShape3D.new()
		cs.name = "Shape"
		cs.shape = shape
		var parent: Node3D = groups[entry["group"]]
		parent.add_child(body)
		body.owner = root
		body.add_child(cs)
		cs.owner = root
		col_tris += int(entry["triangles"])

	var packed := PackedScene.new()
	var err := packed.pack(root)
	if err != OK:
		push_error("bake: pack failed: " + str(err))
		return 1
	err = ResourceSaver.save(packed, OUT_PATH, ResourceSaver.FLAG_COMPRESS)
	if err != OK:
		push_error("bake: save failed: " + str(err))
		return 1
	root.free()
	var size := FileAccess.get_file_as_bytes(OUT_PATH).size()
	print("bake: %d meshes (%d triangles), %d colliders (%d triangles) -> %s (%.1f MB) in %.1f s" % [
		manifest["meshes"].size(), tri_total, manifest["colliders"].size(), col_tris, OUT_PATH,
		size / 1048576.0, (Time.get_ticks_msec() - t0) / 1000.0])
	_write_summary({
		"meshes": manifest["meshes"].size(), "render_triangles": tri_total,
		"colliders": manifest["colliders"].size(), "collision_triangles": col_tris,
		"scene_bytes": size, "rebaked": true, "bake_input": fingerprint,
	})
	return 0
