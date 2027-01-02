extends CanvasLayer
## What is on the screen while playing, which is deliberately not much: the corner map,
## the name of a street as you turn into it, the odd short message, and the controls for
## the first few seconds. On foot with a weapon out there is also a mark where it points
## and a tag saying what it is and how many rounds are left in it.

const Kit := preload("res://src/ui/ui_kit.gd")
const AtlasMap := preload("res://src/ui/atlas_map.gd")

const MPH := 2.23694
const MAP_SIZE := 340.0
const MARGIN := 28.0
const PLATE_HOLD := 3.4

var vehicle: RigidBody3D = null
var map: RefCounted = null
## The player, their body and what it carries, once they can get out of the car.
var player: Node = null
var walker: CharacterBody3D = null
var arsenal: Node = null
var on_foot: bool = false

var _atlas: Control = null
var _sight: Control = null
var _tag: PanelContainer = null
var _tag_name: Label = null
var _tag_rounds: Label = null
var _tag_note: Label = null
var _door: PanelContainer = null
var _door_label: Label = null
var _sight_radius: float = 0.0
var _sight_show: float = 0.0
var _sight_aimed: float = 0.0
var _told_foot: bool = false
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


## `tiles` is the node that keeps the map in the world, which the corner map is drawn
## from; null on the proving ground.
func watch(body: RigidBody3D, map_data: RefCounted, tiles: Node3D = null) -> void:
	vehicle = body
	map = map_data
	_atlas.set(&"target", vehicle)
	_atlas.visible = tiles != null and map != null and bool(map.get(&"available"))
	if _atlas.visible:
		_atlas.call(&"prepare", map, tiles)
	# The weapon tag hangs under the corner map; with no map it takes the corner itself.
	_tag.offset_top = MARGIN + MAP_SIZE + 12.0 if _atlas.visible else MARGIN
	_street = ""
	_pending = ""


## Tells the screen about the player's own body and weapons.
func watch_foot(who: Node, body: CharacterBody3D, carried: Node) -> void:
	player = who
	walker = body
	arsenal = carried


## The player got out of the car, or back into it.
func set_on_foot(now_on_foot: bool) -> void:
	on_foot = now_on_foot
	_atlas.set(&"target", walker if on_foot else vehicle)
	_fill_hints()
	if on_foot and not _told_foot:
		# The first time out of the car, the controls for being on foot come up.
		_told_foot = true
		show_hints()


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
	var walking: bool = on_foot and walker != null
	var speed_now: float = walker.speed if walking else absf(float(vehicle.get(&"forward_speed")))
	_update_weapon(delta, walking)
	_poll -= delta
	if _poll <= 0.0:
		if walking:
			_door.visible = bool(player.call(&"can_get_in"))
			_door_label.text = "Get in   %s" % Inputs.prompt(&"swap_vehicle")
		else:
			_door.visible = false
			_check_wear()
	# Street name: shown when the player has settled onto a different street.
	if _poll <= 0.0 and map != null and bool(map.get(&"available")):
		var here: Dictionary = map.call(&"street_at", walker.global_position if walking else vehicle.global_position, 14.0, _street)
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
	if _poll <= 0.0:
		_poll = 0.2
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
		_hint_time -= delta * (2.5 if speed_now > (2.5 if walking else 8.0) else 1.0)
		_hints.modulate.a = clampf(_hint_time / 0.6, 0.0, 1.0)
		if _hint_time <= 0.0:
			_hints.visible = false
	if _speed.visible:
		_speed.text = "%d mph" % roundi(speed_now * MPH)
	if _fps.visible:
		_fps.text = "%d fps" % roundi(Engine.get_frames_per_second())


## The mark where the weapon points and the tag that says what is in it.
func _update_weapon(delta: float, walking: bool) -> void:
	var weapon: RefCounted = arsenal.get(&"current") if walking and arsenal != null else null
	_tag.visible = weapon != null
	var wanted: float = 0.0
	if weapon != null:
		var ready_rounds: int = int(weapon.call(&"ready_rounds"))
		var reloading: bool = bool(weapon.get(&"reloading"))
		_tag_name.text = str(weapon.get(&"title")).to_upper()
		_tag_rounds.text = str(ready_rounds)
		_tag_rounds.add_theme_color_override(&"font_color", Kit.ACCENT if ready_rounds == 0 else Kit.INK)
		if reloading:
			_tag_note.text = "reloading"
		elif ready_rounds == 0:
			_tag_note.text = "empty   %s" % Inputs.prompt(&"reload")
		else:
			_tag_note.text = "of %d" % int(weapon.call(&"capacity"))
		wanted = float(arsenal.get(&"drawn")) * (1.0 - 0.75 * float(arsenal.get(&"reload_pose")))
		# How wide a shot fired now could fall, as it looks on the screen.
		var camera: Camera3D = get_viewport().get_camera_3d()
		if camera != null:
			var half_height: float = get_viewport().get_visible_rect().size.y * 0.5
			var radius: float = tan(deg_to_rad(float(arsenal.call(&"spread_now")) * 0.5)) / tan(deg_to_rad(camera.fov * 0.5)) * half_height
			_sight_radius = lerpf(_sight_radius, radius, 1.0 - exp(-18.0 * delta))
		_sight_aimed = float(arsenal.get(&"raised"))
	_sight_show = move_toward(_sight_show, wanted, delta / 0.12)
	_sight.visible = _sight_show > 0.01
	if _sight.visible:
		_sight.queue_redraw()


## The aiming mark: a dot where the shot goes and four ticks as far out as it could stray.
func _draw_sight() -> void:
	var centre: Vector2 = (_sight.size * 0.5).round()
	var strength: float = _sight_show * lerpf(0.55, 1.0, _sight_aimed)
	var paper: Color = Color(Kit.PAPER, strength)
	var ink: Color = Color(Kit.INK, strength * 0.8)
	_sight.draw_circle(centre, 3.2, ink)
	_sight.draw_circle(centre, 1.9, paper)
	var out: float = maxf(_sight_radius, 5.0) + 3.0
	var reach: float = lerpf(5.0, 8.0, _sight_aimed)
	for way: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		var across: Vector2 = Vector2(absf(way.y), absf(way.x))
		var from: Vector2 = centre + way * out
		var to: Vector2 = centre + way * (out + reach)
		_sight.draw_rect(Rect2(from, Vector2.ZERO).expand(to).grow(0.9).grow_individual(across.x * 1.7, across.y * 1.7, across.x * 1.7, across.y * 1.7), ink)
		_sight.draw_rect(Rect2(from, Vector2.ZERO).expand(to).grow_individual(across.x * 0.8, across.y * 0.8, across.x * 0.8, across.y * 0.8), paper)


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

	# Where the weapon points: drawn in the middle of the picture.
	_sight = Control.new()
	_sight.set_anchors_preset(Control.PRESET_FULL_RECT)
	_sight.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sight.visible = false
	_sight.draw.connect(_draw_sight)
	root.add_child(_sight)

	# The weapon in hand, under the corner map: paper and ink like the street plate.
	_tag = PanelContainer.new()
	var tag_box: StyleBoxFlat = Kit.flat(Kit.PAPER, 3, 0)
	tag_box.content_margin_right = 16
	_tag.add_theme_stylebox_override(&"panel", tag_box)
	_tag.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_tag.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_tag.offset_right = -MARGIN
	_tag.offset_top = MARGIN + MAP_SIZE + 12.0
	_tag.visible = false
	_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_tag)
	var tag_row: HBoxContainer = HBoxContainer.new()
	tag_row.add_theme_constant_override(&"separation", 12)
	_tag.add_child(tag_row)
	var tag_bar: ColorRect = ColorRect.new()
	tag_bar.color = Kit.ACCENT
	tag_bar.custom_minimum_size = Vector2(7.0, 50.0)
	tag_row.add_child(tag_bar)
	_tag_rounds = Kit.label("0", Kit.SIZE_PLATE, Kit.INK)
	_tag_rounds.custom_minimum_size = Vector2(40.0, 0.0)
	_tag_rounds.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_tag_rounds.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tag_row.add_child(_tag_rounds)
	var tag_words: VBoxContainer = VBoxContainer.new()
	tag_words.alignment = BoxContainer.ALIGNMENT_CENTER
	tag_words.add_theme_constant_override(&"separation", -2)
	tag_row.add_child(tag_words)
	_tag_name = Kit.label("", Kit.SIZE_SMALL, Kit.INK)
	tag_words.add_child(_tag_name)
	_tag_note = Kit.label("", Kit.SIZE_SMALL, Kit.INK_SOFT)
	tag_words.add_child(_tag_note)

	# Close enough to the car to get in.
	_door = PanelContainer.new()
	_door.add_theme_stylebox_override(&"panel", Kit.flat(Kit.SLATE, 4, 10))
	_door.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_door.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_door.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_door.offset_bottom = -MARGIN - 44.0
	_door.visible = false
	_door.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_door)
	_door_label = Kit.label("", Kit.SIZE_BODY)
	_door.add_child(_door_label)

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
		["Get out", Inputs.prompt(&"swap_vehicle")], ["Pause, controls", Inputs.prompt(&"pause")], ["Indicators", _both(&"indicator_left", &"indicator_right")],
		["Handling panel", Inputs.prompt(&"debug_panel")],
	]
	if on_foot:
		var weapons: String = Inputs.prompt(&"weapon_select")
		rows = [
			["Move", _move_keys()], ["Sprint", _sprint_keys()], ["Jump", Inputs.prompt(&"jump")],
			["Aim", Inputs.prompt(&"aim")], ["Fire", Inputs.prompt(&"fire")], ["Reload", Inputs.prompt(&"reload")],
			["Choose a weapon", "-" if weapons == "-" else "hold %s" % weapons], ["Draw, put away", "-" if weapons == "-" else "tap %s" % weapons], ["Next weapon", _both(&"previous_weapon", &"next_weapon")],
			["Pistol, rifle, shotgun", _three(&"weapon_1", &"weapon_2", &"weapon_3")], ["Get in", Inputs.prompt(&"swap_vehicle")], ["Walk", Inputs.prompt(&"walk_slowly")],
			["Handling panel", Inputs.prompt(&"debug_panel")], ["Pause, controls", Inputs.prompt(&"pause")],
		]
	# A control with nothing bound on this device is left off the list.
	rows = rows.filter(func(row: Array) -> bool: return str(row[1]) != "-" and not str(row[1]).is_empty())
	if rows.is_empty():
		# A controller with nothing set from it yet: say where that is done, and with what.
		rows = [["Pause, then Controls, to set this controller up", Inputs.binding_text(&"pause", Inputs.DEVICE_KEYS)]]
	for row: Array in rows:
		var key: Label = Kit.label(str(row[1]), Kit.SIZE_SMALL, Kit.ACCENT.lightened(0.25))
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_hint_grid.add_child(key)
		_hint_grid.add_child(Kit.label(str(row[0]), Kit.SIZE_SMALL))


## The four ways to move, as one name: "W A S D", or "Left stick".
func _move_keys() -> String:
	var names: Array[String] = []
	for action: StringName in [&"walk_forward", &"walk_left", &"walk_back", &"walk_right"]:
		names.append(Inputs.prompt(action))
	for stem: String in ["Left stick", "Right stick", "D-pad"]:
		if names.all(func(text: String) -> bool: return text.begins_with(stem)):
			return stem
	return " ".join(names)


## What sprints. On a stick click it is one click and the stick held over, not a hold.
func _sprint_keys() -> String:
	var text: String = Inputs.prompt(&"sprint")
	return "click %s" % text if Inputs.sprint_is_a_click() else text


## Three bindings in a row, or nothing if none of them is set on this device.
func _three(first: StringName, second: StringName, third: StringName) -> String:
	var names: Array[String] = []
	for action: StringName in [first, second, third]:
		var text: String = Inputs.prompt(action)
		if text != "-":
			names.append(text)
	return " ".join(names)


## One name for a pair of opposite bindings: "A / D", or "Left stick" when both are one stick.
func _both(first: StringName, second: StringName) -> String:
	var a: String = Inputs.prompt(first)
	var b: String = Inputs.prompt(second)
	for stem: String in ["Left stick", "Right stick", "D-pad"]:
		if a.begins_with(stem) and b.begins_with(stem):
			return stem
	if a == "-" and b == "-":
		return "-"
	return "%s / %s" % [a, b]
