extends SceneTree
## Physics checks on the baked map, run headless:
##
##   godot --headless --path . --script res://tools/godot/map_probe.gd
## Optional, for tests: -- <folder>   reads <folder>/built/ and <folder>/cache/probe/ instead of map_data/
##
## Reads  res://map_data/cache/probe/probe_input.json   (written by tools/map/build.py)
## Writes res://map_data/cache/probe/probe_result.json
##
## 1. times loading and instancing map_data/built/soho.scn
## 2. casts a ray down every 2 m along every drivable road: there must be road under it at the expected height
## 3. sweeps a 2.0 m wide, 1.2 m high box, 0.35 m above the road, along every drivable road and along the
##    two test routes from Oxford Circus to Cambridge Circus: nothing may touch it

var SCENE_PATH := "res://map_data/built/soho.scn"
var ROADS_PATH := "res://map_data/built/roads.json"
var INPUT_PATH := "res://map_data/cache/probe/probe_input.json"
var OUTPUT_PATH := "res://map_data/cache/probe/probe_result.json"
const BOX_SIZE := Vector3(2.0, 1.2, 1.0)        # across, up, along
const BOX_CLEARANCE := 0.35
const HEIGHT_TOLERANCE := 0.03
const STEP := 2.0
const DEAD_END_TRIM := 1.6


func _initialize() -> void:
	_run()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 1:
		var base: String = args[0].trim_suffix("/")
		SCENE_PATH = base + "/built/soho.scn"
		ROADS_PATH = base + "/built/roads.json"
		INPUT_PATH = base + "/cache/probe/probe_input.json"
		OUTPUT_PATH = base + "/cache/probe/probe_result.json"
	var out := {}
	var text := FileAccess.get_file_as_string(INPUT_PATH)
	if text.is_empty():
		push_error("probe: cannot read " + INPUT_PATH + " (run tools/map/build.py first)")
		quit(1)
		return
	var input: Dictionary = JSON.parse_string(text)

	# ---- load timing ----------------------------------------------------------------------
	var t0 := Time.get_ticks_usec()
	var packed: PackedScene = ResourceLoader.load(SCENE_PATH, "", ResourceLoader.CACHE_MODE_IGNORE)
	var t1 := Time.get_ticks_usec()
	if packed == null:
		push_error("probe: cannot load " + SCENE_PATH)
		quit(1)
		return
	var scene: Node3D = packed.instantiate()
	var t2 := Time.get_ticks_usec()
	root.add_child(scene)
	await physics_frame
	await physics_frame
	var t3 := Time.get_ticks_usec()
	var render_tris := 0
	var mesh_count := 0
	var collider_count := 0
	var collision_tris := 0
	var tris_by_group := {}
	for group in scene.get_children():
		var group_tris := 0
		for child in group.get_children():
			if child is MeshInstance3D:
				var mesh: Mesh = (child as MeshInstance3D).mesh
				for s in mesh.get_surface_count():
					group_tris += (mesh as ArrayMesh).surface_get_array_index_len(s) / 3
				mesh_count += 1
			elif child is StaticBody3D:
				collider_count += 1
				var shape: ConcavePolygonShape3D = (child.get_node("Shape") as CollisionShape3D).shape
				collision_tris += shape.get_faces().size() / 3
		tris_by_group[group.name] = group_tris
		render_tris += group_tris
	out["load"] = {
		"load_ms": snappedf((t1 - t0) / 1000.0, 0.1),
		"instantiate_ms": snappedf((t2 - t1) / 1000.0, 0.1),
		"enter_tree_and_two_physics_frames_ms": snappedf((t3 - t2) / 1000.0, 0.1),
		"render_triangles": render_tris, "triangles_by_group": tris_by_group,
		"mesh_instances": mesh_count, "colliders": collider_count, "collision_triangles": collision_tris,
		"physics_engine": str(ProjectSettings.get_setting("physics/3d/physics_engine")),
		"scene_root": scene.name,
		"children": scene.get_children().map(func(n: Node) -> String: return n.name),
	}

	var space := root.world_3d.direct_space_state

	# ---- rays under every drivable road ---------------------------------------------------
	var samples: Array = input["samples"]
	var misses: Array = []
	var wrong_height: Array = []
	var by_surface := {}
	var max_err := 0.0
	for sample: Array in samples:
		var p := Vector3(float(sample[0]), float(sample[1]), float(sample[2]))
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 3.0, 0), p - Vector3(0, 6.0, 0), 1)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			if misses.size() < 40:
				misses.append({"x": p.x, "z": p.z, "edge": int(sample[3])})
			by_surface["none"] = int(by_surface.get("none", 0)) + 1
			continue
		var surface := str((hit["collider"] as Node).get_meta("surface", "?"))
		by_surface[surface] = int(by_surface.get(surface, 0)) + 1
		var err := absf((hit["position"] as Vector3).y - p.y)
		max_err = maxf(max_err, err)
		if err > HEIGHT_TOLERANCE and wrong_height.size() < 40:
			wrong_height.append({"x": p.x, "z": p.z, "edge": int(sample[3]), "expected_y": p.y,
				"hit_y": snappedf((hit["position"] as Vector3).y, 0.001), "surface": surface})
	out["rays"] = {
		"samples": samples.size(), "by_surface": by_surface, "holes": by_surface.get("none", 0),
		"max_height_error_m": snappedf(max_err, 0.0001),
		"height_errors_over_tolerance": wrong_height.size(), "tolerance_m": HEIGHT_TOLERANCE,
		"first_holes": misses, "first_height_errors": wrong_height,
	}

	# ---- box sweeps -----------------------------------------------------------------------
	var box := BoxShape3D.new()
	box.size = BOX_SIZE
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = box
	params.collision_mask = 1
	params.margin = 0.0

	var roads_text := FileAccess.get_file_as_string(ROADS_PATH)
	var roads: Dictionary = JSON.parse_string(roads_text)
	var blocked_edges: Array = []
	var swept_edges := 0
	var swept_m := 0.0
	var degree := {}
	for edge: Dictionary in roads["edges"]:
		for key: String in ["a", "b"]:
			degree[int(edge[key])] = int(degree.get(int(edge[key]), 0)) + 1
	for edge: Dictionary in roads["edges"]:
		if str(edge["kind"]) != "road":
			continue
		var pts := _points(edge["pts"])
		# the closed end of a cul-de-sac is a wall: stop the box short of it
		if int(degree[int(edge["a"])]) == 1:
			pts = _trim_start(pts, DEAD_END_TRIM)
		if int(degree[int(edge["b"])]) == 1:
			pts.reverse()
			pts = _trim_start(pts, DEAD_END_TRIM)
			pts.reverse()
		if pts.size() < 2:
			continue
		var res := _sweep(space, params, pts)
		swept_edges += 1
		swept_m += float(res["length"])
		if not (res["hits"] as Array).is_empty():
			blocked_edges.append({"edge": int(edge["id"]), "name": edge["name"], "width": edge["width"],
				"hits": res["hits"]})
	out["edge_sweep"] = {"edges": swept_edges, "length_m": snappedf(swept_m, 0.1),
		"blocked_edges": blocked_edges.size(), "blocked": blocked_edges.slice(0, 60),
		"box_m": [BOX_SIZE.x, BOX_SIZE.y, BOX_SIZE.z], "clearance_m": BOX_CLEARANCE}

	var route_out := {}
	var routes: Dictionary = input["routes"]
	for key: String in routes:
		var pts := _points(routes[key]["pts"])
		var res := _sweep(space, params, pts)
		route_out[key] = {"length_m": snappedf(float(res["length"]), 0.1), "clear": (res["hits"] as Array).is_empty(),
			"hits": res["hits"]}
	out["route_sweep"] = route_out

	var f := FileAccess.open(OUTPUT_PATH, FileAccess.WRITE)
	f.store_string(JSON.stringify(out, " "))
	f.close()
	print("probe: load %.0f ms, instantiate %.0f ms; %d rays, %d holes, max height error %.4f m; " % [
		(t1 - t0) / 1000.0, (t2 - t1) / 1000.0, samples.size(), int(by_surface.get("none", 0)), max_err],
		"%d of %d edges blocked; routes: " % [blocked_edges.size(), swept_edges],
		route_out.keys().map(func(k: String) -> String: return k + ("=clear" if route_out[k]["clear"] else "=BLOCKED")))
	quit(0)


func _points(raw: Array) -> PackedVector3Array:
	var pts := PackedVector3Array()
	for p: Array in raw:
		pts.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	return pts


func _trim_start(pts: PackedVector3Array, dist: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var left := dist
	var i := 0
	while i < pts.size() - 1:
		var seg := pts[i].distance_to(pts[i + 1])
		if seg > left:
			out.append(pts[i].lerp(pts[i + 1], left / seg))
			for j in range(i + 1, pts.size()):
				out.append(pts[j])
			return out
		left -= seg
		i += 1
	return out


## Moves the box along a polyline in steps. Returns {"length": metres, "hits": [first few contacts]}.
func _sweep(space: PhysicsDirectSpaceState3D, params: PhysicsShapeQueryParameters3D, pts: PackedVector3Array) -> Dictionary:
	var hits: Array = []
	var length := 0.0
	var lift := Vector3(0.0, BOX_CLEARANCE + BOX_SIZE.y * 0.5, 0.0)
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var seg := b - a
		var seg_len := seg.length()
		if seg_len < 0.01:
			continue
		var flat := Vector3(seg.x, 0.0, seg.z)
		if flat.length() < 0.001:
			continue
		var basis := Basis.looking_at(flat.normalized(), Vector3.UP)
		var steps := int(ceil(seg_len / STEP))
		for k in steps:
			var p0 := a + seg * (float(k) / steps)
			var p1 := a + seg * (float(k + 1) / steps)
			params.transform = Transform3D(basis, p0 + lift)
			params.motion = p1 - p0
			var res := space.cast_motion(params)
			if res[0] < 0.999:
				if hits.size() < 6:
					var at := p0 + (p1 - p0) * res[1]
					params.transform = Transform3D(basis, at + lift)
					params.motion = Vector3.ZERO
					var info := space.get_rest_info(params)
					var what := "?"
					var where := at
					if not info.is_empty():
						var body := instance_from_id(int(info["collider_id"])) as Node
						if body != null:
							what = body.name + " (" + str(body.get_meta("surface", "?")) + ")"
						where = info["point"]
					hits.append({"at_m": snappedf(length + seg_len * float(k) / steps, 0.1),
						"x": snappedf(at.x, 0.01), "z": snappedf(at.z, 0.01),
						"contact": [snappedf(where.x, 0.01), snappedf(where.y, 0.01), snappedf(where.z, 0.01)],
						"collider": what})
				else:
					return {"length": length + seg_len, "hits": hits}
		length += seg_len
	return {"length": length, "hits": hits}
