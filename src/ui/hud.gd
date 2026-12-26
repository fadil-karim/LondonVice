extends CanvasLayer
## What is on the screen while driving, which is deliberately not much: the corner map,
## the name of a street as you turn into it, the odd short message, and the controls for
## the first few seconds.

const Kit := preload("res://src/ui/ui_kit.gd")
const AtlasMap := preload("res://src/ui/atlas_map.gd")

const MPH := 2.23694
const MAP_SIZE := 340.0
const MARGIN := 28.0
const PLATE_HOLD := 3.4

var vehicle: RigidBody3D = null
var map: RefCounted = null

var _atlas: Control = null
var _plate: PanelContainer = null
var _plate_label: Label = null
var _notice: PanelContainer = null
var _notice_label: Label = null
var _hints: PanelContainer = null
var _hint_grid: GridContainer = null
var _speed: Label = null
var _fps: Label = null

var _street: String = ""
var _pending: String = ""
var _pending_time: float = 0.0
var _plate_time: float = 0.0
var _notice_time: float = 0.0
var _hint_time: float = 16.0
var _poll: float = 0.0
var _told_pull: bool = false
var _told_fade: bool = false
var _told_roof: bool = false


func _ready() -> void:
	layer = 10
	_build()
	Inputs.device_changed.connect(func(_device: StringName, _style: StringName) -> void: _fill_hints())
	Inputs.bindings_changed.connect(_fill_hints)
	Game.notice.connect(say)
	Game.settings_changed.connect(_apply_settings)
	_apply_settings()


func watch(body: RigidBody3D, map_data: RefCounted) -> void:
	vehicle = body
	map = map_data
	_atlas.set(&"target", vehicle)
	_atlas.visible = map != null and bool(map.get(&"available"))
	if _atlas.visible:
		_atlas.call(&"prepare", map)
	_street = ""
	_pending = ""


## Shows a short message for a couple of seconds.
func say(text: String) -> void:
	_notice_label.text = text
	_notice_time = 2.6
	_notice.modulate.a = 1.0
	_notice.visible = true


## Brings the list of controls back, as at the start.
func show_hints() -> void:
	_hint_time = 14.0
	_hints.modulate.a = 1.0
	_hints.visible = true


func atlas_image() -> Image:
	return _atlas.call(&"atlas_image")


func _process(delta: float) -> void:
	if vehicle == null or not is_instance_valid(vehicle):
		return
	# Street name: shown when the vehicle has settled onto a different street.
	_poll -= delta
	if _poll <= 0.0 and map != null and bool(map.get(&"available")):
		_poll = 0.2
		var here: Dictionary = map.call(&"street_at", vehicle.global_position)
		var street_name: String = str(here.get("name", ""))
		if street_name.is_empty() or street_name == _street:
			_pending = ""
		elif street_name != _pending:
			_pending = street_name
			_pending_time = 0.0
		else:
			_pending_time += 0.2
			if _pending_time >= 0.4:
				_street = street_name
				_pending = ""
				_plate_label.text = street_name.to_upper()
				_plate_time = PLATE_HOLD
				_plate.visible = true
		_check_wear()
	if _plate_time > 0.0:
		_plate_time -= delta
		_plate.modulate.a = clampf(minf(_plate_time / 0.5, (PLATE_HOLD - _plate_time) / 0.2), 0.0, 1.0)
		if _plate_time <= 0.0:
			_plate.visible = false
	if _notice_time > 0.0:
		_notice_time -= delta
		_notice.modulate.a = clampf(_notice_time / 0.4, 0.0, 1.0)
		if _notice_time <= 0.0:
			_notice.visible = false
	if _hint_time > 0.0:
		# The list goes sooner once the player is clearly under way.
		_hint_time -= delta * (2.5 if absf(float(vehicle.get(&"forward_speed"))) > 8.0 else 1.0)
		_hints.modulate.a = clampf(_hint_time / 0.6, 0.0, 1.0)
		if _hint_time <= 0.0:
			_hints.visible = false
	if _speed.visible:
		_speed.text = "%d mph" % roundi(absf(float(vehicle.get(&"forward_speed"))) * MPH)
	if _fps.visible:
		_fps.text = "%d fps" % roundi(Engine.get_frames_per_second())


func _check_wear() -> void:
	var wear: Dictionary = vehicle.call(&"wear_report")
	if float(wear["alignment"]) > 0.45 and not _told_pull:
		_told_pull = true
		say("Steering is pulling. Repair: %s" % Inputs.prompt(&"repair"))
	elif float(wear["alignment"]) < 0.05:
		_told_pull = false
	if float(wear["brakes"]) > 0.5 and not _told_fade:
		_told_fade = true
		say("Brakes are fading. Ease off, or repair: %s" % Inputs.prompt(&"repair"))
	elif float(wear["brakes"]) < 0.05:
		_told_fade = false
	var stranded: bool = vehicle.call(&"is_stranded")
	if stranded and not _told_roof:
		_told_roof = true
		say("Back on the road: %s" % Inputs.prompt(&"recover"))
	elif not stranded:
		_told_roof = false


func _apply_settings() -> void:
	_speed.visible = bool(Game.settings.get("show_speed", false))
	_fps.visible = bool(Game.settings.get("show_fps", false))


# --- Building ----------------------------------------------------------------------------

func _build() -> void:
	var root: Control = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_atlas = AtlasMap.new()
	_atlas.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_atlas.offset_left = -MAP_SIZE - MARGIN
	_atlas.offset_right = -MARGIN
	_atlas.offset_top = MARGIN
	_atlas.offset_bottom = MARGIN + MAP_SIZE
	root.add_child(_atlas)

	# Street name: ink on paper with one accent bar, in the same hand as the map.
	_plate = PanelContainer.new()
	var plate_box: StyleBoxFlat = Kit.flat(Kit.PAPER, 3, 0)
	plate_box.content_margin_left = 0
	plate_box.content_margin_right = 22
	plate_box.content_margin_top = 0
	plate_box.content_margin_bottom = 0
	_plate.add_theme_stylebox_override(&"panel", plate_box)
	_plate.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_plate.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_plate.offset_left = MARGIN
	_plate.offset_bottom = -MARGIN
	_plate.visible = false
	_plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_plate)
	var plate_row: HBoxContainer = HBoxContainer.new()
	plate_row.add_theme_constant_override(&"separation", 16)
	_plate.add_child(plate_row)
	var bar: ColorRect = ColorRect.new()
	bar.color = Kit.ACCENT
	bar.custom_minimum_size = Vector2(9.0, 58.0)
	plate_row.add_child(bar)
	_plate_label = Kit.label("", Kit.SIZE_PLATE, Kit.INK)
	_plate_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	plate_row.add_child(_plate_label)

	_notice = PanelContainer.new()
	_notice.add_theme_stylebox_override(&"panel", Kit.flat(Kit.SLATE, 4, 10))
	_notice.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_notice.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_notice.offset_left = MARGIN
	_notice.offset_bottom = -MARGIN - 72.0
	_notice.visible = false
	_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_notice)
	_notice_label = Kit.label("", Kit.SIZE_BODY)
	_notice.add_child(_notice_label)

	# The controls, bottom right for the first few seconds, clear of the vehicle.
	_hints = PanelContainer.new()
	_hints.add_theme_stylebox_override(&"panel", Kit.flat(Kit.SLATE, 6, 14))
	_hints.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_hints.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_hints.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hints.offset_right = -MARGIN
	_hints.offset_bottom = -MARGIN
	_hints.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_hints)
	_hint_grid = GridContainer.new()
	_hint_grid.columns = 4
	_hint_grid.add_theme_constant_override(&"h_separation", 12)
	_hint_grid.add_theme_constant_override(&"v_separation", 5)
	_hints.add_child(_hint_grid)
	_fill_hints()

	_speed = Kit.label("", Kit.SIZE_TITLE)
	_speed.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_speed.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_speed.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_speed.offset_bottom = -MARGIN
	_speed.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.7))
	_speed.add_theme_constant_override(&"outline_size", 6)
	root.add_child(_speed)

	_fps = Kit.label("", Kit.SIZE_SMALL)
	_fps.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_fps.offset_left = MARGIN
	_fps.offset_top = MARGIN * 0.5
	_fps.add_theme_color_override(&"font_outline_color", Color(0, 0, 0, 0.7))
	_fps.add_theme_constant_override(&"outline_size", 5)
	root.add_child(_fps)


func _fill_hints() -> void:
	if _hint_grid == null:
		return
	for child: Node in _hint_grid.get_children():
		child.queue_free()
	var steer: String = _both(&"steer_left", &"steer_right")
	var rows: Array = [
		["Accelerate", Inputs.prompt(&"accelerate")], ["Brake, reverse", Inputs.prompt(&"brake")], ["Steer", steer],
		["Handbrake", Inputs.prompt(&"handbrake")], ["Look behind", Inputs.prompt(&"look_behind")], ["Lights", Inputs.prompt(&"headlights")],
		["Back on the road", Inputs.prompt(&"recover")], ["Repair", Inputs.prompt(&"repair")], ["Horn", Inputs.prompt(&"horn")],
		["Handling panel", Inputs.prompt(&"debug_panel")], ["Pause, controls", Inputs.prompt(&"pause")], ["Indicators", _both(&"indicator_left", &"indicator_right")],
	]
	for row: Array in rows:
		var key: Label = Kit.label(str(row[1]), Kit.SIZE_SMALL, Kit.ACCENT.lightened(0.25))
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_hint_grid.add_child(key)
		_hint_grid.add_child(Kit.label(str(row[0]), Kit.SIZE_SMALL))


## One name for a pair of opposite bindings: "A / D", or "Left stick" when both are one stick.
func _both(first: StringName, second: StringName) -> String:
	var a: String = Inputs.prompt(first)
	var b: String = Inputs.prompt(second)
	for stem: String in ["Left stick", "Right stick", "D-pad"]:
		if a.begins_with(stem) and b.begins_with(stem):
			return stem
	return "%s / %s" % [a, b]
