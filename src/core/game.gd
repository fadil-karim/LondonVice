extends Node
## Session state shared across scenes: the weather, the hour, the player's settings and
## what each kind of ground does to grip.

signal wetness_changed(value: float)
signal hour_changed(value: float)
signal rain_changed(on: bool)
signal settings_changed
## A short message for the screen. Anything may send one with `say`.
signal notice(text: String)

const SETTINGS_PATH := "user://settings.json"
const DEFAULT_SETTINGS: Dictionary = {
	"fullscreen": true,
	"vsync": true,
	## 0 low, 1 medium, 2 high.
	"detail": 1,
	## Share of the window's pixels the 3D view is drawn at. 0 picks one that suits the screen.
	"render_scale": 0.0,
	"volume": 0.8,
	"mouse_sensitivity": 1.0,
	"invert_look": false,
	"show_speed": false,
	"show_fps": false,
}

## Grip of each kind of ground when dry, relative to dry tarmac, and how much of a
## vehicle's wet-weather loss applies to it (grass loses more than tarmac does).
const SURFACES: Dictionary = {
	&"road": {"dry": 1.0, "wet_share": 1.0},
	&"pavement": {"dry": 0.96, "wet_share": 1.1},
	&"paving": {"dry": 0.96, "wet_share": 1.1},
	&"plaza": {"dry": 0.96, "wet_share": 1.1},
	&"kerb": {"dry": 0.96, "wet_share": 1.1},
	&"grass": {"dry": 0.62, "wet_share": 1.5},
	&"building": {"dry": 0.9, "wet_share": 1.0},
	# the bed of a lake or a fountain, and of the river: mud under water
	&"shallows": {"dry": 0.50, "wet_share": 1.0},
	&"deep": {"dry": 0.40, "wet_share": 1.0},
}

## How wet the roads are: 0 dry, 1 soaked.
var wetness: float = 0.0: set = set_wetness
## Hour of the day, 0 to 24. The slice is set at three on a grey afternoon.
var hour: float = 15.0: set = set_hour
## While it rains the roads get wetter; when it stops they dry out again.
var raining: bool = false: set = set_raining
var settings: Dictionary = DEFAULT_SETTINGS.duplicate()
## True when the game was started just to be measured or photographed.
var unattended: bool = false
## Which ground the next start uses. The handling panel flips it to change ground.
var start_on_proving_ground: bool = false

var _drying: bool = false
var _setting_from_rain: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var args: PackedStringArray = OS.get_cmdline_user_args()
	unattended = args.has("--windowed") or DisplayServer.get_name() == "headless"
	_load_settings()
	apply_settings.call_deferred()


func _process(delta: float) -> void:
	if get_tree().paused:
		return
	if raining and wetness < 1.0:
		_setting_from_rain = true
		wetness = move_toward(wetness, 1.0, delta / 20.0)
		_setting_from_rain = false
	elif _drying and wetness > 0.0:
		_setting_from_rain = true
		wetness = move_toward(wetness, 0.0, delta / 60.0)
		_setting_from_rain = false


func set_wetness(value: float) -> void:
	wetness = clampf(value, 0.0, 1.0)
	if not _setting_from_rain:
		# Set by hand: leave it where it was put.
		_drying = false
	RenderingServer.global_shader_parameter_set(&"wetness", wetness)
	wetness_changed.emit(wetness)


func set_hour(value: float) -> void:
	hour = fposmod(value, 24.0)
	hour_changed.emit(hour)


func set_raining(on: bool) -> void:
	if on == raining:
		return
	raining = on
	_drying = not on
	rain_changed.emit(raining)


func say(text: String) -> void:
	notice.emit(text)


## Grip multiplier for a tyre on `surface`. `wet_grip` is the share of dry grip that the
## tyre keeps on a soaked road, from the vehicle's handling file.
func surface_grip(surface: StringName, wet_grip: float) -> float:
	var entry: Dictionary = SURFACES.get(surface, SURFACES[&"road"])
	var loss: float = clampf((1.0 - wet_grip) * float(entry["wet_share"]), 0.0, 0.9)
	return float(entry["dry"]) * (1.0 - loss * wetness)


# --- Settings ----------------------------------------------------------------------------

func set_setting(key: String, value: Variant) -> void:
	settings[key] = value
	apply_settings()
	_save_settings()


## The share of the window's pixels the 3D view is drawn at right now.
func render_scale() -> float:
	var chosen: float = float(settings.get("render_scale", 0.0))
	if chosen > 0.0:
		return clampf(chosen, 0.4, 1.0)
	# Automatic: draw the 3D view at about 1080 lines and scale it up to the window.
	var height: int = get_window().size.y
	return clampf(1080.0 / float(maxi(height, 1)), 0.5, 1.0)


func apply_settings() -> void:
	if DisplayServer.get_name() != "headless":
		if not unattended and not OS.has_feature("editor"):
			var want: int = DisplayServer.WINDOW_MODE_FULLSCREEN if bool(settings["fullscreen"]) else DisplayServer.WINDOW_MODE_WINDOWED
			if DisplayServer.window_get_mode() != want and not (want == DisplayServer.WINDOW_MODE_WINDOWED and DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MAXIMIZED):
				DisplayServer.window_set_mode(want)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(settings["vsync"]) else DisplayServer.VSYNC_DISABLED)
		var viewport: Viewport = get_viewport()
		var scale: float = render_scale()
		viewport.scaling_3d_scale = scale
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if scale < 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
		var detail: int = int(settings["detail"])
		viewport.msaa_3d = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X][clampi(detail, 0, 2)]
		viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if detail == 0 else Viewport.SCREEN_SPACE_AA_DISABLED
	AudioServer.set_bus_volume_linear(0, clampf(float(settings["volume"]), 0.0, 1.0))
	settings_changed.emit()


func _load_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	if not parsed is Dictionary:
		return
	for key: String in DEFAULT_SETTINGS.keys():
		if (parsed as Dictionary).has(key) and typeof(parsed[key]) in [TYPE_BOOL, TYPE_FLOAT, TYPE_INT]:
			var default: Variant = DEFAULT_SETTINGS[key]
			if default is bool:
				settings[key] = bool(parsed[key])
			elif default is int:
				settings[key] = int(parsed[key])
			else:
				settings[key] = float(parsed[key])


func _save_settings() -> void:
	var file: FileAccess = FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(settings, "\t") + "\n")
		file.close()
