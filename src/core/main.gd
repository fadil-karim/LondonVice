extends Node3D
## Starts the game: the world, the car, the camera and the screen.
##
## Extra arguments after `--` on the command line:
##   --track        start on the flat proving ground instead of Soho
##   --windowed     never go fullscreen or capture the mouse (used when taking screenshots)
##   --benchmark    run the frame-rate test straight away (seconds=20 for a shorter one);
##                  with --windowed it prints the result and quits

const World := preload("res://src/world/world.gd")
const MapData := preload("res://src/world/map_data.gd")
const Car := preload("res://src/vehicles/car.gd")
const CarVisual := preload("res://src/vehicles/car_visual.gd")
const CarSchema := preload("res://src/vehicles/car_schema.gd")
const ChaseCamera := preload("res://src/camera/chase_camera.gd")
const Player := preload("res://src/core/player.gd")
const Hud := preload("res://src/ui/hud.gd")
const DebugPanel := preload("res://src/ui/debug_panel.gd")
const PauseMenu := preload("res://src/ui/pause_menu.gd")
const CarAudio := preload("res://src/audio/car_audio.gd")
const Ambience := preload("res://src/audio/ambience.gd")
const Benchmark := preload("res://src/dev/benchmark.gd")

## The player's car, modelled in Blender by tools/blender/warden.py.
const WARDEN_MODEL := "res://assets/vehicles/warden/warden.glb"

var world: Node3D = null
var car: RigidBody3D = null
var camera: Camera3D = null
var player: Node = null
var hud: CanvasLayer = null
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

	camera = ChaseCamera.new()
	camera.name = "ChaseCamera"
	add_child(camera)
	camera.call(&"follow", car, &"car")
	camera.make_current()
	car.connect(&"impact", func(strength: float, _where: Vector3) -> void: camera.call(&"jolt", strength))

	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.call(&"take", car, &"car")

	# Sound is made from arithmetic at start-up; there is no point when nothing can play it.
	if DisplayServer.get_name() != "headless":
		var sound: Node = CarAudio.new()
		sound.name = "Sound"
		car.add_child(sound)
		sound.call(&"attach", car)
		var ambience: Node = Ambience.new()
		ambience.name = "Ambience"
		add_child(ambience)

	hud = Hud.new()
	hud.name = "Hud"
	add_child(hud)
	hud.call(&"watch", car, world.get(&"map"))

	debug_panel = DebugPanel.new()
	debug_panel.name = "HandlingPanel"
	add_child(debug_panel)
	debug_panel.call(&"show_vehicle", car, CarSchema.entries(), CarSchema.VEHICLE)
	debug_panel.call(&"set_ground", bool(world.get(&"proving_ground")), MapData.has_soho())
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
	pause_menu.connect(&"benchmark_requested", func() -> void: benchmark.call(&"start", self))

	benchmark = Benchmark.new()
	benchmark.name = "Benchmark"
	add_child(benchmark)

	Game.settings_changed.connect(_apply_settings)
	_apply_settings()
	_refresh_mouse()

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


## Puts the vehicle back where the game starts.
func restart() -> void:
	car.call(&"place", world.call(&"spawn_transform"))
	car.call(&"repair")
	camera.call(&"snap")


## Changes between Soho and the proving ground. The scene is rebuilt from scratch.
func swap_ground() -> void:
	Game.start_on_proving_ground = not bool(world.get(&"proving_ground"))
	get_tree().paused = false
	get_tree().reload_current_scene.call_deferred()


## The mouse steers the camera while driving and is a pointer while a panel is open.
func _refresh_mouse() -> void:
	var pointer: bool = debug_panel.visible or get_tree().paused or (benchmark != null and bool(benchmark.call(&"wants_pointer")))
	camera.set(&"mouse_look_enabled", not pointer)
	if Game.unattended:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if pointer else Input.MOUSE_MODE_CAPTURED


func _apply_settings() -> void:
	camera.set(&"mouse_sensitivity", 0.0032 * float(Game.settings.get("mouse_sensitivity", 1.0)))
	camera.set(&"invert_look_y", bool(Game.settings.get("invert_look", false)))
