extends SceneTree
## Renders pictures of the baked map for checking it by eye.
##
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --path . --audio-driver Dummy \
##       --script res://tools/godot/map_shots.gd -- res://out/map/shots.json
##
## The shot list is JSON written by tools/map/checks.py:
##   {"out_dir": "res://out/map/", "wetness": 0.0, "night": 0.0, "scene": "(optional, another baked scene)",
##    "shots": [{"name": "top", "ortho": 1000.0, "pos": [x, y, z], "look_at": [x, y, z],
##               "up": [0, 0, -1], "size": [w, h], "fov": 60, "shadows": false}]}

const SCENE_PATH := "res://map_data/built/soho.scn"


func _initialize() -> void:
	_run()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var list_path := "res://out/map/shots.json"
	if args.size() > 0:
		list_path = args[0]
	var text := FileAccess.get_file_as_string(list_path)
	if text.is_empty():
		push_error("shots: cannot read " + list_path)
		quit(1)
		return
	var cfg: Dictionary = JSON.parse_string(text)
	var out_dir: String = cfg.get("out_dir", "res://out/map/")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))

	var scene_path: String = cfg.get("scene", SCENE_PATH)
	var packed: PackedScene = load(scene_path)
	if packed == null:
		push_error("shots: cannot load " + scene_path)
		quit(1)
		return
	var world := Node3D.new()
	world.name = "World"
	root.add_child(world)
	world.add_child(packed.instantiate())

	RenderingServer.global_shader_parameter_set("wetness", float(cfg.get("wetness", 0.0)))
	RenderingServer.global_shader_parameter_set("night", float(cfg.get("night", 0.0)))

	# a grey London afternoon: bright flat sky, weak sun, soft shadows
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.62, 0.65, 0.69)
	sky_mat.sky_horizon_color = Color(0.74, 0.76, 0.78)
	sky_mat.ground_bottom_color = Color(0.30, 0.31, 0.32)
	sky_mat.ground_horizon_color = Color(0.70, 0.72, 0.74)
	sky_mat.sun_angle_max = 0.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.74, 0.77)
	env.fog_density = float(cfg.get("fog_density", 0.0002))
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -140.0, 0.0)
	sun.light_energy = 0.55
	sun.light_color = Color(1.0, 0.97, 0.93)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 400.0
	world.add_child(sun)

	var sv := SubViewport.new()
	sv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	sv.msaa_3d = Viewport.MSAA_2X
	root.add_child(sv)
	var cam := Camera3D.new()
	sv.add_child(cam)
	cam.current = true
	cam.far = 4000.0
	cam.near = 0.1

	for shot: Dictionary in cfg["shots"]:
		var size: Array = shot.get("size", [1600, 900])
		sv.size = Vector2i(int(size[0]), int(size[1]))
		var pos := _v3(shot["pos"])
		var target := _v3(shot["look_at"])
		var up := _v3(shot.get("up", [0, 1, 0]))
		if shot.has("ortho"):
			cam.projection = Camera3D.PROJECTION_ORTHOGONAL
			cam.size = float(shot["ortho"])
		else:
			cam.projection = Camera3D.PROJECTION_PERSPECTIVE
			cam.fov = float(shot.get("fov", 65.0))
		cam.look_at_from_position(pos, target, up)
		sun.shadow_enabled = bool(shot.get("shadows", true))
		env.fog_enabled = not shot.has("ortho")
		for i in 3:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := sv.get_texture().get_image()
		var path: String = out_dir + str(shot["name"]) + ".png"
		img.save_png(path)
		print("shots: wrote ", path, " ", img.get_width(), "x", img.get_height())
	quit(0)


func _v3(a: Array) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))
