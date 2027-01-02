extends Node
## Takes screenshots of the running game so it can be checked by eye.
##
##   godot --path . --fixed-fps 60 res://tests/shots.tscn -- plan=<name> [--track]
##
## Pictures are written to res://out/shots/. Each plan is a short script of waits,
## control inputs and camera moves; see `_run`.

const MAIN := preload("res://scenes/main.tscn")
const MapData := preload("res://src/world/map_data.gd")
## Frames drawn before each picture, enough for the sky's light to settle after a change of hour.
const DRAWN_FRAMES := 12

var main: Node = null
var car: RigidBody3D = null
var camera: Camera3D = null
var player: Node = null
var walker: CharacterBody3D = null
var arsenal: Node = null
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
	player = main.get(&"player")
	walker = main.get(&"walker")
	arsenal = main.get(&"arsenal")
	if player != null:
		player.set_physics_process(false)
		player.set_process_unhandled_input(false)
	await _run()
	# The game is put away before leaving, and the sound given a moment to let go of what
	# was playing: quitting with the engine and tyre loops still running leaves them behind.
	main.queue_free()
	for i: int in 6:
		await get_tree().process_frame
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
			# Every named place from street level and from above, to see what the map
			# looks like there. `only=a,b` on the command line keeps it to those places,
			# and `plan_view` adds a picture from straight overhead with north at the
			# top, 782 m by 440 m, for laying beside a plan of the street data.
			var world: Node3D = main.get(&"world")
			var map: RefCounted = world.get(&"map")
			var only: PackedStringArray = PackedStringArray()
			var plan_view: bool = false
			for arg: String in OS.get_cmdline_user_args():
				if arg.begins_with("only="):
					only = arg.substr(5).split(",", false)
				elif arg == "plan_view":
					plan_view = true
			var names: Array = (map.get(&"places") as Dictionary).keys()
			names.sort()
			for place_name: String in names:
				if not only.is_empty() and not only.has(place_name):
					continue
				var spot: Transform3D = map.call(&"place_transform", place_name)
				spot.origin.y += 0.3
				world.call(&"settle_at", spot.origin)
				car.call(&"place", spot)
				camera.make_current()
				camera.call(&"snap")
				await _wait(1.5, 3)
				await _shot("place_%s" % place_name)
				await _above(car.global_position, 120.0, 0.6, 3)
				await _shot("place_%s_above" % place_name)
				if plan_view:
					var overhead: Camera3D = _eye()
					overhead.projection = Camera3D.PROJECTION_ORTHOGONAL
					overhead.size = 440.0
					overhead.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), car.global_position + Vector3(0.0, 400.0, 0.0))
					await _wait(0.4, 3)
					await _shot("place_%s_plan" % place_name)
					overhead.projection = Camera3D.PROJECTION_PERSPECTIVE
		"far":
			# From high up and a long way back: the part of the map that is there in full,
			# and the scenery that goes on beyond it to the haze.
			var world: Node3D = main.get(&"world")
			var map: RefCounted = world.get(&"map")
			for view: Array in [["oxford_circus", 0.0], ["westminster_bridge", 0.6], ["west_carriage_drive", -1.2], ["outer_circle", 2.4]]:
				var spot: Transform3D = map.call(&"place_transform", str(view[0]))
				world.call(&"settle_at", spot.origin)
				car.call(&"place", Transform3D(spot.basis, spot.origin + Vector3(0.0, 0.3, 0.0)))
				await _wait(1.0, 1)
				var eye: Camera3D = _eye()
				var from: Vector3 = Vector3(sin(float(view[1])), 0.0, cos(float(view[1])))
				eye.global_position = spot.origin + from * 520.0 + Vector3(0.0, 170.0, 0.0)
				eye.look_at(spot.origin + Vector3(0.0, 10.0, 0.0), Vector3.UP)
				eye.fov = 55.0
				eye.far = 6000.0
				eye.make_current()
				await _wait(0.4, 4)
				await _shot("far_%s" % str(view[0]))
		"cordon":
			# Roads out of the map as the police have closed them: the first three wide
			# ones, or the closures nearest the places given as `at=x,z;x,z`. Each from
			# the car, from the pavement side and from above.
			var world: Node3D = main.get(&"world")
			var map: RefCounted = world.get(&"map")
			var exits: Array = map.get(&"exits")
			var chosen: Array = []
			for arg: String in OS.get_cmdline_user_args():
				if not arg.begins_with("at="):
					continue
				for pair: String in arg.substr(3).split(";", false):
					var xz: PackedFloat64Array = pair.split_floats(",")
					var nearest: Dictionary = {}
					for exit: Dictionary in exits:
						if nearest.is_empty() or Vector2(float(exit["x"]) - xz[0], float(exit["z"]) - xz[1]).length() \
								< Vector2(float(nearest["x"]) - xz[0], float(nearest["z"]) - xz[1]).length():
							nearest = exit
					chosen.append(nearest)
			if chosen.is_empty():
				for exit: Dictionary in exits:
					if float(exit.get("street_width", 0.0)) >= 9.0 and chosen.size() < 3:
						chosen.append(exit)
			var seen: int = 0
			for exit: Dictionary in chosen:
				seen += 1
				var out: Vector3 = Vector3(float(exit["dir_x"]), 0.0, float(exit["dir_z"]))
				var heading: float = rad_to_deg(atan2(out.x, -out.z))
				# Sixteen metres back from the tape, on the road as high as it is there.
				var back: Vector3 = Vector3(float(exit["x"]) - out.x * 16.0, 0.0, float(exit["z"]) - out.z * 16.0)
				world.call(&"settle_at", Vector3(back.x, float(exit.get("y", 0.0)), back.z))
				await get_tree().physics_frame
				var floor_y: float = MapData.ground_under(world.get_world_3d().direct_space_state, back)
				if is_nan(floor_y):
					floor_y = float(exit.get("y", 0.0))
				var at: Dictionary = {"x": back.x, "y": floor_y + 0.3, "z": back.z, "heading_deg": heading}
				car.call(&"place", map.spot_transform(at))
				camera.make_current()
				camera.call(&"snap")
				await _wait(1.6)
				await _shot("cordon_%d" % seen)
				# And from the pavement side with nothing in the way: the patrol car on its
				# wheels, the posts on the ground and the tape along them.
				var middle: Vector3 = Vector3(float(exit["x"]), float(exit.get("y", 0.0)), float(exit["z"]))
				var across: Vector3 = Vector3.UP.cross(-out).normalized()
				var stand: Vector3 = middle - out * 9.5 + across * 4.0
				var stand_y: float = MapData.ground_under(world.get_world_3d().direct_space_state, stand)
				var eye: Camera3D = _eye()
				eye.fov = 50.0
				eye.global_position = Vector3(stand.x, (middle.y if is_nan(stand_y) else stand_y) + 1.25, stand.z)
				eye.look_at(middle - out * 2.6 + Vector3(0.0, 0.55, 0.0), Vector3.UP)
				eye.make_current()
				await _frames(4)
				await _shot("cordon_%d_close" % seen)
				await _above(middle, 38.0, 1.15, 3)
				await _shot("cordon_%d_above" % seen)
		"menu":
			var menu: CanvasLayer = main.get(&"pause_menu")
			menu.call(&"open")
			await _wait(0.3)
			await _shot("menu_main")
			menu.call(&"_show", "controls")
			await _wait(0.3)
			await _shot("menu_controls")
			# The controls page as it reads with each kind of controller in hand.
			var pads: Array = [
				["dualsense", "DualSense Wireless Controller", 0x054C, 0x0CE6, true],
				["dualshock4", "PS4 Controller", 0x054C, 0x09CC, true],
				["dualshock3", "PS3 Controller", 0x054C, 0x0268, true],
				["xbox", "Xbox Series X Controller", 0x045E, 0x0B12, true],
				["switch", "Nintendo Switch Pro Controller", 0x057E, 0x2009, true],
				# Another maker's pad for a PlayStation, known only by its USB numbers.
				["other_maker", "HORIPAD 4 FPS Plus", 0x0F0D, 0x0066, true],
				["unrecognised", "Twin USB Joystick", 0x0810, 0x0001, false],
			]
			for i: int in pads.size():
				_plug_in(i, pads[i][1], pads[i][2], pads[i][3], pads[i][4])
				_pad_button(i, JOY_BUTTON_MISC1, true)
				_pad_button(i, JOY_BUTTON_MISC1, false)
				await _wait(0.3)
				await _shot("menu_controls_%s" % pads[i][0])
			# The menu itself with a controller in hand: the line under it names the buttons.
			_pad_button(0, JOY_BUTTON_MISC1, true)
			_pad_button(0, JOY_BUTTON_MISC1, false)
			menu.call(&"_show", "menu")
			await _wait(0.3)
			await _shot("menu_main_dualsense")
			for i: int in pads.size():
				Input.joy_connection_changed.emit(i, false)
			menu.call(&"_show", "settings")
			await _wait(0.3)
			await _shot("menu_settings")
			menu.call(&"_show", "credits")
			await _wait(0.3)
			await _shot("menu_credits")
			menu.call(&"_show", "places")
			await _wait(0.3)
			await _shot("menu_places")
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
		"figure":
			# The body from the side at eight points of its stride, at each pace, and from
			# in front and behind at two of them.
			await _get_out()
			for gait: Array in [["stand", 0.0, false, false], ["walk", 1.0, true, false], ["jog", 1.0, false, false], ["sprint", 1.0, false, true]]:
				_walk(Vector2(0.0, float(gait[1])), bool(gait[2]), bool(gait[3]))
				await _wait(2.5)
				for index: int in (1 if str(gait[0]) == "stand" else 8):
					if str(gait[0]) != "stand":
						await _until_phase(index / 8.0)
					_freeze(true)
					var all_round: bool = index % 4 == 1 or str(gait[0]) == "stand"
					await _around("figure_%s_%d" % [gait[0], index], ["side", "front", "back"] if all_round else ["side"])
					_freeze(false)
			_walk(Vector2.ZERO, false, false)
		"settle":
			# Coming to a stop from a jog, and turning on the spot: the feet step into place.
			await _get_out()
			_walk(Vector2(0.0, 1.0), false, false)
			await _wait(2.0)
			_walk(Vector2.ZERO, false, false)
			for index: int in 6:
				_freeze(true)
				await _around("settle_stop_%d" % index, ["side"])
				_freeze(false)
				await _frames(8)
			await _wait(1.0)
			_foot_controls().set(&"aim", true)
			await _wait(0.6)
			walker.set(&"look_yaw", float(walker.get(&"look_yaw")) + 1.9)
			for index: int in 6:
				_freeze(true)
				await _around("settle_turn_%d" % index, ["top", "front"])
				_freeze(false)
				await _frames(8)
			_foot_controls().set(&"aim", false)
		"moves":
			# Rifle up and stepping sideways, backwards and at a slant, a stride at a time;
			# then a jump and a landing.
			await _get_out()
			walker.call(&"place", (main.get(&"firing_range") as Node3D).get(&"firing_point"))
			main.get(&"foot_camera").call(&"snap")
			arsenal.call(&"select", 1)
			await _wait(1.4)
			for move: Array in [["forward", Vector2(0.0, 1.0)], ["left", Vector2(-1.0, 0.0)], ["right", Vector2(1.0, 0.0)], ["back", Vector2(0.0, -1.0)], ["back_right", Vector2(0.7, -0.7)]]:
				_walk(move[1], false, false)
				_foot_controls().set(&"aim", true)
				await _wait(1.5)
				for index: int in 4:
					await _until_phase(index * 0.25)
					_freeze(true)
					await _around("moves_%s_%d" % [move[0], index], ["side", "front"] if index % 2 == 0 else ["side"])
					_freeze(false)
			_foot_controls().set(&"aim", false)
			arsenal.call(&"holster")
			_walk(Vector2(0.0, 1.0), false, false)
			await _wait(1.5)
			_foot_controls().set(&"jump", true)
			for index: int in 4:
				await _frames(7)
				_freeze(true)
				await _around("moves_jump_%d" % index, ["side"])
				_freeze(false)
			_foot_controls().set(&"jump", false)
		"weapons":
			# Each weapon carried, aimed, firing and through its reload, out in the open at
			# the firing point with the targets behind.
			await _get_out()
			walker.call(&"place", (main.get(&"firing_range") as Node3D).get(&"firing_point"))
			main.get(&"foot_camera").call(&"snap")
			var only: String = ""
			for arg: String in OS.get_cmdline_user_args():
				if arg.begins_with("weapon="):
					only = arg.substr(7)
			for index: int in 3:
				arsenal.call(&"select", index)
				await _wait(1.4)
				var weapon: RefCounted = arsenal.get(&"current")
				var key: String = str(weapon.get(&"key"))
				if not only.is_empty() and only != key:
					continue
				await _around("weapons_%s_carry" % key, ["front_right", "back_left", "side"])
				_foot_controls().set(&"aim", true)
				await _wait(0.8)
				await _around("weapons_%s_aim" % key, ["side", "left", "front_right", "back_left", "over", "top"])
				await _game_view("weapons_%s_aim_game" % key)
				_foot_controls().set(&"fire", true)
				await _frames(2)
				_view_from("side")
				await _shot("weapons_%s_fire_side" % key)
				_foot_controls().set(&"fire", false)
				await _wait(0.5)
				# Fire it dry so the reload has to work the action too.
				weapon.set(&"rounds", 0)
				weapon.set(&"chambered", false)
				arsenal.call(&"reload")
				var total: float = 3.4 if key != "shotgun" else 2.6
				var stops: int = 7
				for stop: int in stops:
					await _wait(total / stops)
					await _around("weapons_%s_reload_%d" % [key, stop], ["front_left"] if stop % 2 == 1 else ["front_left", "back_left", "front"])
				_foot_controls().set(&"aim", false)
				await _wait(1.2)
			# Jogging with each in hand.
			for index: int in 3:
				arsenal.call(&"select", index)
				var key: String = str((arsenal.get(&"weapons") as Array)[index].get(&"key"))
				if not only.is_empty() and only != key:
					continue
				_walk(Vector2(0.0, 1.0), false, false)
				await _wait(2.0)
				await _until_phase(0.0)
				_freeze(true)
				await _around("weapons_%s_jog" % key, ["side", "front_right"])
				_freeze(false)
				_walk(Vector2.ZERO, false, false)
		"range":
			# The targets from the firing point, a few shots at them, and the marks left.
			await _get_out()
			var range_node: Node3D = main.get(&"firing_range")
			var point: Transform3D = range_node.get(&"firing_point")
			walker.call(&"place", point)
			main.get(&"foot_camera").call(&"snap")
			await _wait(1.0)
			await _game_view("range_from_the_line")
			arsenal.call(&"select", 1)
			await _wait(1.2)
			_foot_controls().set(&"aim", true)
			await _wait(0.6)
			await _game_view("range_aiming")
			_foot_controls().set(&"fire", true)
			await _frames(3)
			await _game_view("range_firing")
			await _wait(1.2)
			_foot_controls().set(&"fire", false)
			await _wait(0.6)
			await _game_view("range_after_a_burst")
			_foot_controls().set(&"aim", false)
			var forward: Vector3 = -point.basis.z
			var eye: Camera3D = _eye()
			eye.fov = 50.0
			eye.global_position = point.origin + forward * 4.0 + Vector3(0.0, 1.5, 0.0) + point.basis.x * 2.5
			eye.look_at(point.origin + forward * 12.0 + Vector3(0.0, 0.8, 0.0), Vector3.UP)
			eye.make_current()
			await _frames(4)
			await _shot("range_targets_near")
			eye.global_position = point.origin - forward * 6.0 + Vector3(0.0, 9.0, 0.0)
			eye.look_at(point.origin + forward * 25.0, Vector3.UP)
			await _frames(4)
			await _shot("range_overview")
		"selector":
			# Choosing a weapon, as someone holding a DualSense sees it, and then with keys.
			# The buttons are pressed for real here, so the player is left to read them.
			await _get_out()
			player.set_physics_process(true)
			arsenal.call(&"select", 0)
			await _wait(1.4)
			_plug_in(0, "PS5 Controller", 0x054C, 0x0CE6, true)
			_pad_button(0, JOY_BUTTON_MISC1, true)
			_pad_button(0, JOY_BUTTON_MISC1, false)
			main.get(&"hud").call(&"show_hints")
			await _wait(0.4)
			await _shot("selector_hints_dualsense")
			var card: CanvasLayer = main.get(&"selector")
			_pad_button(0, JOY_BUTTON_LEFT_SHOULDER, true)
			await _wait(0.6)
			await _shot("selector_open")
			for way: Array in [["rifle", JOY_AXIS_RIGHT_Y, -1.0], ["shotgun", JOY_AXIS_RIGHT_X, 1.0], ["empty", JOY_AXIS_RIGHT_Y, 1.0]]:
				_pad_axis(0, way[1], way[2])
				await _wait(0.4)
				await _shot("selector_%s" % way[0])
				_pad_axis(0, way[1], 0.0)
			_pad_axis(0, JOY_AXIS_RIGHT_Y, -1.0)
			await _wait(0.3)
			# Part way up, as it is for a moment while it opens and closes.
			_pad_button(0, JOY_BUTTON_LEFT_SHOULDER, false)
			await _frames(3)
			await _shot("selector_closing")
			_pad_axis(0, JOY_AXIS_RIGHT_Y, 0.0)
			await _wait(1.6)
			await _shot("selector_taken")
			# With the keyboard in hand the words under the card change.
			var key: InputEventKey = InputEventKey.new()
			key.physical_keycode = KEY_TAB
			key.pressed = true
			Input.parse_input_event(key)
			await _wait(0.6)
			var moved: InputEventMouseMotion = InputEventMouseMotion.new()
			moved.relative = Vector2(-200.0, 20.0)
			moved.screen_relative = moved.relative
			Input.parse_input_event(moved)
			await _wait(0.4)
			await _shot("selector_keys")
			key = InputEventKey.new()
			key.physical_keycode = KEY_TAB
			key.pressed = false
			Input.parse_input_event(key)
			await _wait(1.4)
			main.get(&"hud").call(&"show_hints")
			await _wait(0.3)
			await _shot("selector_hints_keys")
			print("selector: card open %s, in hand %s" % [card.call(&"is_open"), arsenal.get(&"current").get(&"key") if arsenal.get(&"current") != null else "nothing"])
			player.set_physics_process(false)
		"foot":
			# What the player sees on foot: getting out, looking round, the prompts.
			await _wait(1.0)
			await _shot("foot_in_the_car")
			player.call(&"get_out", true)
			await _wait(0.25)
			await _shot("foot_getting_out")
			await _wait(1.2)
			await _shot("foot_out")
			_walk(Vector2(0.0, 1.0), false, false)
			await _wait(1.6)
			await _shot("foot_jogging")
			_walk(Vector2(0.0, 1.0), false, true)
			await _wait(1.6)
			await _shot("foot_sprinting")
			_walk(Vector2.ZERO, false, false)
			arsenal.call(&"select", 0)
			await _wait(1.2)
			await _shot("foot_pistol_out")
			_foot_controls().set(&"aim", true)
			await _wait(0.6)
			await _shot("foot_pistol_aimed")
			_foot_controls().set(&"aim", false)
			var panel: CanvasLayer = main.get(&"debug_panel")
			panel.call(&"toggle")
			await _wait(0.4)
			await _shot("foot_panel_weapon")
			arsenal.call(&"holster")
			await _wait(0.8)
			panel.call(&"show_for_player")
			await _wait(0.3)
			await _shot("foot_panel_walking")
			panel.call(&"toggle")
		_:
			await _wait(1.0)
			await _shot(plan)


## Describes a controller to the input layer as the system would, and plugs it in.
func _plug_in(pad: int, pad_name: String, vendor: int, product: int, known: bool) -> void:
	# A window that is not in front is not sent controller presses; this one may not be.
	Input.ignore_joypad_on_unfocused_application = false
	Inputs.pretend_pad(pad, pad_name, vendor, product, known)
	Input.joy_connection_changed.emit(pad, true)


func _pad_button(pad: int, button: int, down: bool) -> void:
	var event: InputEventJoypadButton = InputEventJoypadButton.new()
	event.device = pad
	event.button_index = button as JoyButton
	event.pressed = down
	event.pressure = 1.0 if down else 0.0
	Input.parse_input_event(event)


func _pad_axis(pad: int, axis: int, value: float) -> void:
	var event: InputEventJoypadMotion = InputEventJoypadMotion.new()
	event.device = pad
	event.axis = axis as JoyAxis
	event.axis_value = value
	Input.parse_input_event(event)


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


# --- On foot ------------------------------------------------------------------------------

## Gets the player out of the car and waits for them to be standing beside it.
func _get_out() -> void:
	await _wait(0.8)
	player.call(&"get_out", true)
	await _wait(1.0)


func _foot_controls() -> RefCounted:
	return walker.get(&"controls")


func _walk(move: Vector2, slowly: bool, sprinting: bool) -> void:
	var controls: RefCounted = _foot_controls()
	controls.set(&"move", move)
	controls.set(&"walk", slowly)
	controls.set(&"sprint", sprinting)


## Holds the body exactly as it is, so one moment can be looked at from several sides.
func _freeze(on: bool) -> void:
	walker.set_physics_process(not on)


## Runs on, without drawing, until the stride reaches `phase` (0 as the left foot lands).
func _until_phase(phase: float) -> void:
	RenderingServer.render_loop_enabled = false
	var before: float = float(walker.get(&"gait_phase"))
	for i: int in 600:
		await get_tree().process_frame
		var now: float = float(walker.get(&"gait_phase"))
		var gone: float = fposmod(now - before, 1.0)
		if fposmod(phase - before, 1.0) <= gone and gone < 0.5:
			break
		before = now
	RenderingServer.render_loop_enabled = true


func _frames(count: int) -> void:
	for i: int in count:
		await get_tree().process_frame


## Where the free camera stands for each named view of the body, in the body's own space
## (x to its right, -z ahead), and what it looks at.
const VIEWS: Dictionary = {
	"side": [Vector3(4.6, 1.0, 0.0), Vector3(0.0, 0.95, 0.0), 26.0],
	"left": [Vector3(-4.6, 1.0, 0.0), Vector3(0.0, 0.95, 0.0), 26.0],
	"front": [Vector3(0.0, 1.0, -4.6), Vector3(0.0, 0.95, 0.0), 26.0],
	"back": [Vector3(0.0, 1.0, 4.6), Vector3(0.0, 0.95, 0.0), 26.0],
	"front_right": [Vector3(2.2, 1.5, -2.6), Vector3(0.0, 1.15, -0.1), 30.0],
	"front_left": [Vector3(-1.7, 1.55, -1.9), Vector3(0.05, 1.25, -0.2), 30.0],
	"back_left": [Vector3(-1.6, 1.7, 2.2), Vector3(0.0, 1.25, -0.2), 30.0],
	"over": [Vector3(0.55, 1.72, 1.0), Vector3(0.15, 1.5, -1.0), 50.0],
	"top": [Vector3(0.0, 4.4, 0.01), Vector3(0.0, 1.2, -0.25), 26.0],
}


func _view_from(view: String) -> void:
	var body: Transform3D = Transform3D(Basis(Vector3.UP, -float(walker.get(&"facing"))), walker.global_position)
	var spec: Array = VIEWS[view]
	var eye: Camera3D = _eye()
	eye.fov = float(spec[2])
	eye.global_position = body * (spec[0] as Vector3)
	eye.look_at(body * (spec[1] as Vector3), Vector3.UP)
	eye.make_current()


## Pictures of the body as it is now, from each of the named views.
func _around(shot_name: String, views: Array) -> void:
	for view: String in views:
		_view_from(view)
		await _frames(3)
		await _shot("%s_%s" % [shot_name, view])
	(main.get(&"foot_camera") as Camera3D).make_current()


## A picture through the game's own camera.
func _game_view(shot_name: String) -> void:
	(main.get(&"foot_camera") as Camera3D).make_current()
	await _frames(4)
	await _shot(shot_name)


func _eye() -> Camera3D:
	var eye: Camera3D = get_node_or_null("Eye")
	if eye == null:
		eye = Camera3D.new()
		eye.name = "Eye"
		eye.far = 3000.0
		add_child(eye)
	return eye


## Looks down at `at` from `height` metres up, tilted `pitch` radians below level.
func _above(at: Vector3, height: float, pitch: float, drawn: int = DRAWN_FRAMES) -> void:
	var eye: Camera3D = _eye()
	var back: float = height / tan(pitch)
	eye.global_position = at + Vector3(0.0, height, back)
	eye.look_at(at, Vector3.UP)
	eye.fov = 55.0
	eye.make_current()
	await _wait(0.4, drawn)


## Drawing is switched off for all but the last frames of a wait: on a machine with no
## graphics card nearly all of a run goes on frames nobody keeps. It relies on --fixed-fps,
## and must go if the game ever gets particles that only move on drawn frames.
func _wait(seconds: float, drawn: int = DRAWN_FRAMES) -> void:
	var frames: int = int(ceil(seconds * 60.0))
	RenderingServer.render_loop_enabled = frames <= drawn
	for i: int in frames:
		if i == frames - drawn:
			RenderingServer.render_loop_enabled = true
		await get_tree().process_frame
	RenderingServer.render_loop_enabled = true


func _shot(shot_name: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_viewport().get_texture().get_image()
	var path: String = "res://out/shots/%s.png" % shot_name
	image.save_png(ProjectSettings.globalize_path(path))
	print("shot ", path)
