extends Node3D
## Starts the game: the world, the car, the player's own body and weapons, the cameras
## and the screen.
##
## Extra arguments after `--` on the command line:
##   --track        start on the flat proving ground instead of London
##   --on-foot      start standing beside the car instead of sitting in it
##   --windowed     never go fullscreen or capture the mouse (used when taking screenshots)
##   --benchmark    run the frame-rate test straight away (seconds=20 for a shorter one);
##                  with --windowed it prints the result and quits

const World := preload("res://src/world/world.gd")
const MapData := preload("res://src/world/map_data.gd")
const Car := preload("res://src/vehicles/car.gd")
const CarVisual := preload("res://src/vehicles/car_visual.gd")
const CarSchema := preload("res://src/vehicles/car_schema.gd")
const ChaseCamera := preload("res://src/camera/chase_camera.gd")
const FootCamera := preload("res://src/camera/foot_camera.gd")
const Player := preload("res://src/core/player.gd")
const Walker := preload("res://src/foot/walker.gd")
const Figure := preload("res://src/foot/figure.gd")
const FootSchema := preload("res://src/foot/foot_schema.gd")
const Arsenal := preload("res://src/weapons/arsenal.gd")
const Ballistics := preload("res://src/weapons/ballistics.gd")
const Impacts := preload("res://src/weapons/impacts.gd")
const WeaponSchema := preload("res://src/weapons/weapon_schema.gd")
const FiringRange := preload("res://src/world/firing_range.gd")
const FootAudio := preload("res://src/audio/foot_audio.gd")
const Hud := preload("res://src/ui/hud.gd")
const WeaponSelector := preload("res://src/ui/weapon_selector.gd")
const DebugPanel := preload("res://src/ui/debug_panel.gd")
const PauseMenu := preload("res://src/ui/pause_menu.gd")
const CarAudio := preload("res://src/audio/car_audio.gd")
const Ambience := preload("res://src/audio/ambience.gd")
const Benchmark := preload("res://src/dev/benchmark.gd")
const Rescue := preload("res://src/core/rescue.gd")

## The player's car, modelled in Blender by tools/blender/warden.py.
const WARDEN_MODEL := "res://assets/vehicles/warden/warden.glb"

var world: Node3D = null
var car: RigidBody3D = null
## The chase camera, behind the vehicle.
var camera: Camera3D = null
## The camera over the shoulder when on foot.
var foot_camera: Camera3D = null
var player: Node = null
## The player's own body, what it carries, and what you see of it.
var walker: CharacterBody3D = null
var arsenal: Node = null
var figure: Node3D = null
var ballistics: Node3D = null
var impacts: Node3D = null
## Targets to try the weapons on.
var firing_range: Node3D = null
var hud: CanvasLayer = null
## The card for choosing what to carry.
var selector: CanvasLayer = null
var debug_panel: CanvasLayer = null
var pause_menu: CanvasLayer = null
var benchmark: CanvasLayer = null


func _ready() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	world = World.new()
	world.name = "World"
	add_child(world)
	world.call(&"build", args.has("--track") or Game.start_on_proving_ground)

	car = Car.new()
	car.name = "Car"
	add_child(car)
	var visual: Node3D = CarVisual.new()
	visual.name = "Visual"
	car.add_child(visual)
	if not visual.call(&"build_model", WARDEN_MODEL):
		# no model in this copy of the project: the code-built stand-in drives just the same
		visual.call(&"build", "saloon", Color(0.16, 0.19, 0.23), {"ghost": true})
	car.call(&"set_visual", visual)
	car.call(&"place", world.call(&"spawn_transform"))
	# The map comes and goes round the car, and stays under it when the player walks off.
	world.call(&"follow", car)
	world.call(&"keep", car)

	camera = ChaseCamera.new()
	camera.name = "ChaseCamera"
	add_child(camera)
	camera.call(&"follow", car, &"car")
	camera.make_current()
	car.connect(&"impact", func(strength: float, _where: Vector3) -> void: camera.call(&"jolt", strength))

	# Every shot in the air, and what each leaves where it lands.
	ballistics = Ballistics.new()
	ballistics.name = "Ballistics"
	add_child(ballistics)
	impacts = Impacts.new()
	impacts.name = "Impacts"
	add_child(impacts)
	impacts.call(&"watch", ballistics)

	# The player's own body. It sits out of the world until they get out of the car.
	walker = Walker.new()
	walker.name = "Walker"
	add_child(walker)
	arsenal = Arsenal.new()
	arsenal.name = "Arsenal"
	walker.add_child(arsenal)
	arsenal.call(&"stock", walker, ballistics)
	figure = Figure.new()
	figure.name = "Figure"
	walker.add_child(figure)
	figure.call(&"setup", walker, arsenal)
	foot_camera = FootCamera.new()
	foot_camera.name = "FootCamera"
	add_child(foot_camera)
	foot_camera.call(&"follow", walker)
	arsenal.set(&"view", Callable(foot_camera, &"view"))
	arsenal.connect(&"shot", func(weapon: RefCounted, _muzzle: Vector3, _direction: Vector3) -> void:
		foot_camera.call(&"jolt", float((weapon.get(&"params") as Dictionary)["shake"])))

	firing_range = FiringRange.new()
	firing_range.name = "FiringRange"
	add_child(firing_range)
	firing_range.call(&"connect_to", ballistics, impacts)
	if bool(world.get(&"proving_ground")):
		firing_range.call(&"build_on_proving_ground")
	else:
		firing_range.call(&"build_in_soho", world.get(&"map"))

	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.call(&"take", car, &"car")
	player.call(&"take_body", walker, arsenal)
	player.connect(&"on_foot_changed", _on_foot_changed)

	# Nobody can swim yet: whoever ends up in deep water is put back on dry land.
	var rescue: Node = Rescue.new()
	rescue.name = "Rescue"
	add_child(rescue)
	rescue.call(&"watch", world, player, car, walker)

	# Sound is made from arithmetic at start-up; there is no point when nothing can play it.
	if DisplayServer.get_name() != "headless":
		var sound: Node = CarAudio.new()
		sound.name = "Sound"
		car.add_child(sound)
		sound.call(&"attach", car)
		var ambience: Node = Ambience.new()
		ambience.name = "Ambience"
		add_child(ambience)
		var foot_sound: Node = FootAudio.new()
		foot_sound.name = "FootSound"
		walker.add_child(foot_sound)
		foot_sound.call(&"attach", walker, arsenal, figure.get(&"weapon_view"), impacts)

	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.call(&"watch", car, world.get(&"map"), null if bool(world.get(&"proving_ground")) else world.get(&"ground"))
	hud.call(&"watch_foot", player, walker, arsenal)

	selector = WeaponSelector.new()
	selector.name = "WeaponSelector"
	add_child(selector)
	selector.set(&"arsenal", arsenal)
	player.set(&"selector", selector)

	debug_panel = DebugPanel.new()
	debug_panel.name = "HandlingPanel"
	add_child(debug_panel)
	debug_panel.call(&"show_vehicle", car, CarSchema.entries(), CarSchema.VEHICLE)
	debug_panel.call(&"add_subject", walker, FootSchema.entries(), FootSchema.VEHICLE, &"foot")
	for weapon: RefCounted in arsenal.get(&"weapons"):
		var key: String = str(weapon.get(&"key"))
		debug_panel.call(&"add_subject", weapon, WeaponSchema.entries(key), key, &"weapon")
	debug_panel.call(&"watch_player", player, arsenal)
	debug_panel.call(&"set_ground", bool(world.get(&"proving_ground")), MapData.has_map())
	debug_panel.connect(&"opened", _refresh_mouse)
	debug_panel.connect(&"closed", _refresh_mouse)
	debug_panel.connect(&"restart_requested", restart)
	debug_panel.connect(&"ground_swap_requested", swap_ground)

	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)
	pause_menu.connect(&"opened", _refresh_mouse)
	pause_menu.connect(&"closed", _refresh_mouse)
	pause_menu.connect(&"hints_requested", func() -> void: hud.call(&"show_hints"))
	pause_menu.connect(&"restart_requested", restart)
	pause_menu.connect(&"place_requested", go_to)
	pause_menu.set(&"places", world.call(&"place_list"))
	pause_menu.connect(&"benchmark_requested", func() -> void:
		player.call(&"get_in", true)
		benchmark.call(&"start", self))

	benchmark = Benchmark.new()
	benchmark.name = "Benchmark"
	add_child(benchmark)

	Inputs.pad_changed.connect(_on_pad_changed)
	Game.settings_changed.connect(_apply_settings)
	_apply_settings()
	_refresh_mouse()

	if args.has("--on-foot"):
		# Give the car a moment to settle on its wheels before the door opens.
		await get_tree().create_timer(0.6).timeout
		player.call(&"get_out", true)

	if args.has("--benchmark"):
		for arg: String in args:
			if arg.begins_with("seconds="):
				benchmark.set(&"seconds", maxf(2.0, float(arg.substr(8))))
		if Game.unattended:
			benchmark.connect(&"finished", func() -> void: get_tree().quit())
		# Let the world finish arriving before the clock starts.
		await get_tree().create_timer(1.0).timeout
		if not bool(benchmark.call(&"start", self)) and Game.unattended:
			get_tree().quit(1)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"debug_panel") and not event.is_echo():
		debug_panel.call(&"toggle")
		get_viewport().set_input_as_handled()


## Puts the vehicle back where the game starts, with the player in it.
func restart() -> void:
	player.call(&"get_in", true)
	var start: Transform3D = world.call(&"spawn_transform")
	world.call(&"settle_at", start.origin)
	car.call(&"place", start)
	car.call(&"repair")
	impacts.call(&"clean", car)
	camera.call(&"snap")


## Puts the car down at one of the map's named places, with the player in it, as it is:
## nothing is mended on the way.
func go_to(key: String) -> void:
	if not bool(world.call(&"has_place", key)):
		return
	player.call(&"get_in", true)
	var spot: Transform3D = world.call(&"spawn_transform", key)
	world.call(&"settle_at", spot.origin)
	car.call(&"place", spot)
	camera.call(&"snap")
	Game.say(str(world.call(&"place_title", key)))


## The player got out of the car or back into it: the other camera takes the picture.
func _on_foot_changed(on_foot: bool) -> void:
	world.call(&"follow", walker if on_foot else car)
	if on_foot:
		# They start out looking the way the chase camera was looking.
		var ahead: Vector3 = -camera.global_basis.z
		walker.set(&"look_yaw", atan2(ahead.x, -ahead.z))
		walker.set(&"look_pitch", clampf(asin(clampf(ahead.y, -1.0, 1.0)), -0.5, 0.3))
		foot_camera.call(&"snap")
		foot_camera.call(&"take_over_from", camera)
		foot_camera.make_current()
	else:
		camera.call(&"snap")
		camera.call(&"take_over_from", foot_camera)
		camera.make_current()
	hud.call(&"set_on_foot", on_foot)
	debug_panel.call(&"show_for_player")
	_refresh_mouse()


## A controller was plugged in or taken away. Losing the one in the player's hands stops
## the game, so the car does not carry on by itself while they find the cable.
func _on_pad_changed(title: String, connected: bool, in_use: bool, known: bool) -> void:
	if connected:
		Game.say("%s connected" % title if known else "%s connected. Set it up under Controls in the pause menu." % title)
		return
	Game.say("%s disconnected" % title)
	# Not during the frame-rate test, which is driving by itself and must not be stopped.
	if in_use and not bool(player.get(&"hands_off")) and not bool(pause_menu.call(&"is_open")):
		pause_menu.call(&"open")


## Changes between London and the proving ground. The scene is rebuilt from scratch.
func swap_ground() -> void:
	Game.start_on_proving_ground = not bool(world.get(&"proving_ground"))
	get_tree().paused = false
	get_tree().reload_current_scene.call_deferred()


## The mouse steers the camera while driving and is a pointer while a panel is open.
func _refresh_mouse() -> void:
	var pointer: bool = debug_panel.visible or get_tree().paused or (benchmark != null and bool(benchmark.call(&"wants_pointer")))
	camera.set(&"mouse_look_enabled", not pointer)
	foot_camera.set(&"mouse_look_enabled", not pointer)
	player.set(&"pointer_free", pointer)
	if Game.unattended:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if pointer else Input.MOUSE_MODE_CAPTURED


func _apply_settings() -> void:
	for each: Camera3D in [camera, foot_camera]:
		each.set(&"mouse_sensitivity", 0.0032 * float(Game.settings.get("mouse_sensitivity", 1.0)))
		each.set(&"invert_look_y", bool(Game.settings.get("invert_look", false)))
