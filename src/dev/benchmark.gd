extends CanvasLayer
## Measures how smoothly the game runs on this machine.
##
## The car drives itself along a set route through Soho (main roads, then back streets with
## parked vehicles) while every frame is timed. The result is shown on screen, copied to the
## clipboard and saved as a text file, so it can be pasted back to whoever is tuning the game.
##
## Started from the pause menu, or from the command line with `-- --benchmark`
## (add `seconds=20` for a shorter run). V-sync is switched off for the length of the test
## so the numbers show what the machine can do, not what the display asks for.

signal finished

const Autopilot := preload("res://src/dev/autopilot.gd")
const RouteFinder := preload("res://src/world/route_finder.gd")
const Kit := preload("res://src/ui/ui_kit.gd")

const ROUTE: Array[String] = ["oxford_circus", "golden_square", "soho_square", "old_compton_street", "cambridge_circus"]
const WARM_UP_S := 3.0
const REPORT_PATH := "user://benchmark.txt"

## How long to measure for, in seconds.
var seconds: float = 60.0
var running: bool = false
var report_text: String = ""
var report: Dictionary = {}

var _main: Node = null
var _pilot: Node = null
var _frames: PackedFloat32Array = PackedFloat32Array()
var _last_usec: int = 0
var _warm_up: float = 0.0
var _measured: float = 0.0
var _draw_calls: float = 0.0
var _primitives: float = 0.0
var _video_memory_peak: float = 0.0
var _status: Label = null
var _result: PanelContainer = null
## The map's tiles, and what they had read and waited for before the test began.
var _tiles: Node3D = null
var _tiles_read: int = 0
var _caught_up: int = 0


func _ready() -> void:
	layer = 40
	process_mode = Node.PROCESS_MODE_ALWAYS
	_status = Kit.label("", Kit.SIZE_BODY)
	_status.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_status.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_status.offset_top = 28.0
	_status.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.75))
	_status.add_theme_constant_override(&"outline_size", 6)
	_status.visible = false
	add_child(_status)


## Starts the test. `main` is the game's main scene node.
func start(main: Node) -> bool:
	if running:
		return false
	_main = main
	var world: Node3D = main.get(&"world")
	var map: RefCounted = world.get(&"map")
	if map == null or not bool(map.get(&"available")):
		Game.say("The frame-rate test needs the map")
		return false
	var line: PackedVector3Array = _route(world, map)
	if line.size() < 3:
		Game.say("The frame-rate test could not find its route")
		return false
	_close_result()
	var car: RigidBody3D = main.get(&"car")
	var lift: Vector3 = Vector3(0.0, 0.3, 0.0)
	car.call(&"repair")
	world.call(&"settle_at", line[0])
	car.call(&"place", Transform3D(Basis.IDENTITY, line[0] + lift).looking_at(line[2] + lift, Vector3.UP))
	_tiles = world.get(&"ground")
	_tiles.set(&"worst_ms", 0.0)
	_tiles_read = int(_tiles.get(&"tiles_read"))
	_caught_up = int(_tiles.get(&"caught_up"))
	(main.get(&"camera") as Node).call(&"snap")
	(main.get(&"player") as Node).set(&"hands_off", true)
	_pilot = Autopilot.new()
	_pilot.name = "BenchmarkDriver"
	add_child(_pilot)
	_pilot.process_mode = Node.PROCESS_MODE_PAUSABLE
	_pilot.call(&"drive", car, line)

	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_frames.clear()
	_warm_up = WARM_UP_S
	_measured = 0.0
	_draw_calls = 0.0
	_primitives = 0.0
	_video_memory_peak = 0.0
	_last_usec = Time.get_ticks_usec()
	_status.visible = true
	running = true
	return true


## Stops early and throws the numbers away.
func cancel() -> void:
	if not running:
		return
	_stop()
	Game.say("Frame-rate test stopped")
	finished.emit()


func _process(_delta: float) -> void:
	if not running:
		return
	var now: int = Time.get_ticks_usec()
	var frame_ms: float = float(now - _last_usec) / 1000.0
	_last_usec = now
	if get_tree().paused:
		return
	if _warm_up > 0.0:
		_warm_up -= frame_ms / 1000.0
		_status.text = "Frame-rate test: settling…"
		return
	_frames.append(frame_ms)
	_measured += frame_ms / 1000.0
	_draw_calls += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	_primitives += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	_video_memory_peak = maxf(_video_memory_peak, Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))
	_status.text = "Frame-rate test: %d s left.  %s stops it." % [ceili(seconds - _measured), Inputs.prompt(&"pause")]
	if _measured >= seconds or bool(_pilot.get(&"finished")):
		_finish()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_echo():
		return
	if running and event.is_action_pressed(&"pause"):
		get_viewport().set_input_as_handled()
		cancel()
	elif _result != null and (event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel") or event.is_action_pressed(&"ui_accept")):
		get_viewport().set_input_as_handled()
		_close_result()


func _stop() -> void:
	running = false
	_status.visible = false
	if _pilot != null:
		_pilot.queue_free()
		_pilot = null
	if _main != null:
		(_main.get(&"player") as Node).set(&"hands_off", false)
		var controls: RefCounted = (_main.get(&"car") as Node).get(&"controls")
		controls.call(&"clear")
	Game.apply_settings()


func _finish() -> void:
	var frames: PackedFloat32Array = _frames.duplicate()
	var count: int = frames.size()
	_stop()
	if count < 10:
		Game.say("Frame-rate test: too few frames to measure")
		finished.emit()
		return
	var total_ms: float = 0.0
	var slow_60: int = 0
	var slow_30: int = 0
	for ms: float in frames:
		total_ms += ms
		if ms > 1000.0 / 60.0 * 1.05:
			slow_60 += 1
		if ms > 1000.0 / 30.0 * 1.05:
			slow_30 += 1
	frames.sort()
	# "1% low": the frame rate of the slowest hundredth of the frames, which is what a
	# stutter feels like.
	var worst_count: int = maxi(1, count / 100)
	var worst_total: float = 0.0
	for i: int in range(count - worst_count, count):
		worst_total += frames[i]
	var average_fps: float = 1000.0 * float(count) / total_ms
	var low_fps: float = 1000.0 * float(worst_count) / worst_total
	var verdict: String = "below 30 fps"
	if low_fps >= 57.0:
		verdict = "holds 60 fps"
	elif average_fps >= 57.0:
		verdict = "averages 60 fps, with dips"
	elif low_fps >= 28.5:
		verdict = "holds 30 fps"
	elif average_fps >= 28.5:
		verdict = "averages 30 fps, with dips"

	var window: Window = get_window()
	var scale_3d: float = get_viewport().scaling_3d_scale
	var memory: Dictionary = OS.get_memory_info()
	report = {
		"verdict": verdict,
		"average_fps": snappedf(average_fps, 0.1),
		"low_1_percent_fps": snappedf(low_fps, 0.1),
		"median_frame_ms": snappedf(frames[count / 2], 0.01),
		"worst_frame_ms": snappedf(frames[count - 1], 0.01),
		"frames": count,
		"seconds": snappedf(total_ms / 1000.0, 0.1),
		"frames_slower_than_60fps_percent": snappedf(100.0 * float(slow_60) / float(count), 0.1),
		"frames_slower_than_30fps_percent": snappedf(100.0 * float(slow_30) / float(count), 0.1),
		"window": "%d x %d" % [window.size.x, window.size.y],
		"view_3d": "%d x %d (%d%%)" % [roundi(window.size.x * scale_3d), roundi(window.size.y * scale_3d), roundi(scale_3d * 100.0)],
		"fullscreen": window.mode == Window.MODE_FULLSCREEN or window.mode == Window.MODE_EXCLUSIVE_FULLSCREEN,
		"detail": ["Low", "Medium", "High"][clampi(int(Game.settings.get("detail", 1)), 0, 2)],
		"display_hz": _display_hz(),
		"draw_calls_per_frame": roundi(_draw_calls / float(count)),
		"triangles_per_frame": roundi(_primitives / float(count)),
		"video_memory_peak_mb": roundi(_video_memory_peak / 1048576.0),
		"map_tiles_read": int(_tiles.get(&"tiles_read")) - _tiles_read,
		"map_worst_hold_up_ms": snappedf(float(_tiles.get(&"worst_ms")), 0.1),
		"map_waits": int(_tiles.get(&"caught_up")) - _caught_up,
		"graphics": RenderingServer.get_video_adapter_name(),
		"graphics_driver": "%s, %s" % [RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_api_version()],
		"processor": "%s (%d threads)" % [OS.get_processor_name(), OS.get_processor_count()],
		"memory_gb": snappedf(float(memory.get("physical", 0)) / 1073741824.0, 0.1),
		"system": "%s %s" % [OS.get_name(), OS.get_version()],
		"engine": "Godot %s" % str(Engine.get_version_info().get("string", "")),
		"build": "debug" if OS.is_debug_build() else "release",
	}
	report_text = _as_text(report)
	var file: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(report_text)
		file.close()
	print(report_text)
	if Game.unattended:
		finished.emit()
		return
	DisplayServer.clipboard_set(report_text)
	_show_result()


static func _display_hz() -> float:
	var hz: float = DisplayServer.screen_get_refresh_rate()
	return snappedf(hz, 0.1) if is_finite(hz) and hz > 0.0 else 0.0


static func _as_text(result: Dictionary) -> String:
	var lines: PackedStringArray = PackedStringArray()
	lines.append("LondonVice frame-rate test")
	lines.append("Result: %s" % result["verdict"])
	lines.append("Average: %.1f fps    1%% low: %.1f fps" % [result["average_fps"], result["low_1_percent_fps"]])
	lines.append("Typical frame: %.2f ms    Worst frame: %.2f ms" % [result["median_frame_ms"], result["worst_frame_ms"]])
	lines.append("Frames slower than 60 fps: %.1f%%    slower than 30 fps: %.1f%%" % [result["frames_slower_than_60fps_percent"], result["frames_slower_than_30fps_percent"]])
	lines.append("Measured: %d frames in %.1f s, V-sync off" % [result["frames"], result["seconds"]])
	var display: String = "%.0f Hz" % result["display_hz"] if float(result["display_hz"]) > 0.0 else "refresh rate unknown"
	lines.append("Window: %s%s    3D view: %s    Detail: %s    Display: %s" % [result["window"], " fullscreen" if result["fullscreen"] else "", result["view_3d"], result["detail"], display])
	lines.append("Scene: %d draw calls, %d triangles a frame, %d MB video memory at most" % [result["draw_calls_per_frame"], result["triangles_per_frame"], result["video_memory_peak_mb"]])
	lines.append("Map: %d tiles read on the way, longest hold-up %.1f ms, stopped to wait for it %d times" % [result["map_tiles_read"], result["map_worst_hold_up_ms"], result["map_waits"]])
	lines.append("Graphics: %s (%s)" % [result["graphics"], result["graphics_driver"]])
	lines.append("Processor: %s    Memory: %.1f GB" % [result["processor"], result["memory_gb"]])
	lines.append("System: %s    %s, %s build" % [result["system"], result["engine"], result["build"]])
	return "\n".join(lines) + "\n"


func _show_result() -> void:
	_result = PanelContainer.new()
	_result.add_theme_stylebox_override(&"panel", Kit.flat(Kit.SLATE, 8, 26))
	_result.set_anchors_preset(Control.PRESET_CENTER)
	_result.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_result.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(_result)
	var box: VBoxContainer = VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 10)
	_result.add_child(box)
	var colour: Color = Kit.GOOD if str(report["verdict"]).begins_with("holds") else Kit.WARN
	if str(report["verdict"]).begins_with("below"):
		colour = Kit.BAD
	box.add_child(Kit.label("Frame-rate test: %s" % report["verdict"], Kit.SIZE_TITLE, colour))
	var lines: PackedStringArray = report_text.strip_edges().split("\n")
	for i: int in range(2, lines.size()):
		box.add_child(Kit.label(lines[i], Kit.SIZE_BODY, Kit.TEXT if i < 6 else Kit.TEXT_DIM))
	box.add_child(Kit.label("Copied to the clipboard, ready to paste. Also saved as benchmark.txt.", Kit.SIZE_BODY, Kit.TEXT))
	var buttons: HBoxContainer = HBoxContainer.new()
	buttons.add_theme_constant_override(&"separation", 10)
	box.add_child(buttons)
	var folder: Button = Kit.button("Show the saved file")
	folder.pressed.connect(func() -> void: OS.shell_show_in_file_manager(ProjectSettings.globalize_path(REPORT_PATH)))
	buttons.add_child(folder)
	var done: Button = Kit.button("Carry on")
	done.pressed.connect(_close_result)
	buttons.add_child(done)
	done.grab_focus.call_deferred()
	if _main != null:
		_main.call(&"_refresh_mouse")


func _close_result() -> void:
	if _result == null:
		return
	_result.queue_free()
	_result = null
	if _main != null:
		_main.call(&"_refresh_mouse")
	finished.emit()


## True while the result is on screen and wants a mouse pointer.
func wants_pointer() -> bool:
	return _result != null


func _route(world: Node3D, map: RefCounted) -> PackedVector3Array:
	var finder: RefCounted = RouteFinder.new()
	finder.call(&"setup", map)
	var stops: Array[Vector3] = []
	for place: String in ROUTE:
		stops.append((map.call(&"place_transform", place) as Transform3D).origin)
	var line: PackedVector3Array = finder.call(&"through", stops)
	if line.size() < 3:
		return PackedVector3Array()
	# Most of the way is through parts of the map that are not in the world yet, so where
	# the parked vehicles stand is read from the map.
	var standing: Array[Vector3] = world.call(&"standing_in", finder.call(&"tiles_along", line))
	return Autopilot.keep_clear(Autopilot.widen_corners(line), standing)
