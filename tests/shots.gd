extends Node
## Takes screenshots of the running game so it can be checked by eye.
##
##   godot --path . --fixed-fps 60 res://tests/shots.tscn -- plan=<name> [--track]
##
## Pictures are written to res://out/shots/. Each plan is a short script of waits,
## control inputs and camera moves; see `_run`.

const MAIN := preload("res://scenes/main.tscn")
## Frames drawn before each picture, enough for the sky's light to settle after a change of hour.
const DRAWN_FRAMES := 12

var main: Node = null
var car: RigidBody3D = null
var camera: Camera3D = null
var plan: String = "car"


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("plan="):
			plan = arg.substr(5)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://out/shots"))
	main = MAIN.instantiate()
	add_child(main)
	await get_tree().process_frame
	car = main.get(&"car")
	camera = main.get(&"camera")
	var player: Node = main.get(&"player")
	if player != null:
		player.set_physics_process(false)
		player.set_process_unhandled_input(false)
	await _run()
	get_tree().quit(0)


func _run() -> void:
	match plan:
		"car":
			await _wait(1.0)
			await _shot("car_rear")
			_look(2.4, 0.12)
			await _wait(0.3)
			await _shot("car_front_quarter")
			_look(1.57, 0.05)
			await _wait(0.3)
			await _shot("car_side")
			_look(0.6, 0.5)
			await _wait(0.3)
			await _shot("car_rear_quarter_high")
			_look(3.14, 0.02)
			await _wait(0.3)
			await _shot("car_front")
		"lamps":
			# Every lamp in turn, to see that each lights the right faces on the right side.
			await _wait(1.0)
			await _shot("lamps_held_at_rest")
			_controls(1.0, 0.0, 0.0)
			await _wait(2.5)
			_controls(0.0, 0.0, 0.0)
			await _wait(0.4)
			await _shot("lamps_coasting")
			await _indicate(-1)
			await _shot("lamps_left_rear")
			_look(2.5, 0.12)
			await _wait(0.3)
			await _indicate(-1)
			await _shot("lamps_left_front")
			await _indicate(1)
			await _shot("lamps_right_front")
			_look(0.0, 0.0)
			await _wait(0.3)
			await _indicate(1)
			await _shot("lamps_right_rear")
			car.set(&"indicator", 0)
			_controls(0.0, 1.0, 0.0)
			await _wait(0.25)
			await _shot("lamps_braking")
			await _wait(3.5)
			await _shot("lamps_reversing")
			Game.hour = 21.5
			car.call(&"toggle_headlights")
			_controls(1.0, 0.0, 0.0)
			await _wait(3.5)
			_controls(0.0, 0.0, 0.0)
			await _wait(0.4)
			await _shot("lamps_night_tail")
			_controls(0.0, 0.6, 0.0)
			await _wait(0.25)
			await _shot("lamps_night_braking")
			_controls(0.0, 0.0, 0.0)
			_look(2.5, 0.12)
			await _wait(0.4)
			await _shot("lamps_night_front")
		"drive":
			await _wait(0.5)
			_controls(1.0, 0.0, 0.0)
			await _wait(4.0)
			await _shot("drive_launch")
			_controls(1.0, 0.0, 0.6)
			await _wait(1.2)
			await _shot("drive_turn")
			_controls(0.0, 1.0, 0.0)
			await _wait(0.8)
			await _shot("drive_brake")
		"panel":
			var panel: CanvasLayer = main.get(&"debug_panel")
			panel.call(&"toggle")
			_controls(1.0, 0.0, 0.0)
			await _wait(3.0)
			_controls(1.0, 0.0, 0.5)
			await _wait(1.0)
			await _shot("panel_body")
			panel.call(&"_select_group", "Engine and gearbox")
			await _wait(0.2)
			await _shot("panel_engine")
			panel.call(&"_select_group", "World")
			await _wait(0.2)
			await _shot("panel_world")
			panel.call(&"_select_group", "Measure")
			await _wait(0.2)
			await _shot("panel_measure")
		"soho":
			# Street level at the start, the corner map, then from above.
			await _wait(1.5)
			await _shot("soho_start")
			_look(2.6, 0.10)
			await _wait(0.3)
			await _shot("soho_start_front")
			_look(0.0, 0.0)
			_controls(0.7, 0.0, 0.0)
			await _wait(6.0)
			await _shot("soho_driving")
			_controls(0.0, 1.0, 0.0)
			await _wait(2.5)
			_controls(0.0, 0.0, 0.0)
			await _above(car.global_position, 70.0, 0.9)
			await _shot("soho_above")
			await _above(car.global_position, 420.0, 1.45)
			await _shot("soho_high")
			var hud: CanvasLayer = main.get(&"hud")
			var atlas: Image = hud.call(&"atlas_image")
			if atlas != null:
				atlas.save_png(ProjectSettings.globalize_path("res://out/shots/atlas.png"))
		"places":
			# Every named place from street level, to see what the map looks like there.
			var world: Node3D = main.get(&"world")
			var map: RefCounted = world.get(&"map")
			for place_name: String in (map.get(&"places") as Dictionary).keys():
				var spot: Transform3D = map.call(&"place_transform", place_name)
				spot.origin.y += 0.3
				car.call(&"place", spot)
				camera.call(&"snap")
				await _wait(1.2)
				await _shot("place_%s" % place_name)
		"cordon":
			var world: Node3D = main.get(&"world")
			var map: RefCounted = world.get(&"map")
			var exits: Array = map.get(&"exits")
			var seen: int = 0
			for exit: Dictionary in exits:
				if float(exit.get("street_width", 0.0)) < 9.0 or seen >= 3:
					continue
				seen += 1
				var out: Vector3 = Vector3(float(exit["dir_x"]), 0.0, float(exit["dir_z"]))
				var heading: float = rad_to_deg(atan2(out.x, -out.z))
				var at: Dictionary = {"x": float(exit["x"]) - out.x * 16.0, "y": 0.3, "z": float(exit["z"]) - out.z * 16.0, "heading_deg": heading}
				car.call(&"place", map.spot_transform(at))
				camera.call(&"snap")
				await _wait(1.6)
				await _shot("cordon_%d" % seen)
		"menu":
			var menu: CanvasLayer = main.get(&"pause_menu")
			menu.call(&"open")
			await _wait(0.3)
			await _shot("menu_main")
			menu.call(&"_show", "controls")
			await _wait(0.3)
			await _shot("menu_controls")
			menu.call(&"_show", "settings")
			await _wait(0.3)
			await _shot("menu_settings")
			menu.call(&"_show", "credits")
			await _wait(0.3)
			await _shot("menu_credits")
			menu.call(&"close")
		"wet":
			Game.raining = true
			Game.wetness = 1.0
			await _wait(2.0)
			await _shot("soho_wet")
			Game.hour = 21.5
			car.call(&"toggle_headlights")
			await _wait(1.0)
			await _shot("soho_night")
		_:
			await _wait(1.0)
			await _shot(plan)


func _controls(throttle: float, brake: float, steer: float) -> void:
	var controls: RefCounted = car.get(&"controls")
	controls.set(&"throttle", throttle)
	controls.set(&"brake", brake)
	controls.set(&"steer", steer)


## Starts an indicator's blink afresh (-1 left, +1 right) so the next picture catches it lit.
func _indicate(direction: int) -> void:
	car.set(&"indicator", 0)
	await _wait(0.05)
	car.set(&"indicator", direction)
	await _wait(0.1)


func _look(yaw: float, pitch: float) -> void:
	camera.set(&"_mouse_yaw", yaw)
	camera.set(&"_mouse_pitch", pitch)
	camera.set(&"_mouse_idle", -1000.0)


## Looks down at `at` from `height` metres up, tilted `pitch` radians below level.
func _above(at: Vector3, height: float, pitch: float) -> void:
	var eye: Camera3D = get_node_or_null("Eye")
	if eye == null:
		eye = Camera3D.new()
		eye.name = "Eye"
		eye.far = 3000.0
		add_child(eye)
	var back: float = height / tan(pitch)
	eye.global_position = at + Vector3(0.0, height, back)
	eye.look_at(at, Vector3.UP)
	eye.fov = 55.0
	eye.make_current()
	await _wait(0.4)


## Drawing is switched off for all but the last frames of a wait: on a machine with no
## graphics card nearly all of a run goes on frames nobody keeps. It relies on --fixed-fps,
## and must go if the game ever gets particles that only move on drawn frames.
func _wait(seconds: float) -> void:
	var frames: int = int(ceil(seconds * 60.0))
	RenderingServer.render_loop_enabled = frames <= DRAWN_FRAMES
	for i: int in frames:
		if i == frames - DRAWN_FRAMES:
			RenderingServer.render_loop_enabled = true
		await get_tree().process_frame
	RenderingServer.render_loop_enabled = true


func _shot(shot_name: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_viewport().get_texture().get_image()
	var path: String = "res://out/shots/%s.png" % shot_name
	image.save_png(ProjectSettings.globalize_path(path))
	print("shot ", path)
