extends CanvasLayer
## The handling panel: every number in a handling file as a slider, changed while playing
## and saved back to the file, with live readouts beside it.
##
## It can be pointed at several things, each with a handling file of its own: the car, the
## player on foot, and each weapon. It shows whichever the player is using, and the row of
## names along the top picks another. The rows are built from that thing's schema, so a new
## handling value shows up here without touching this file. Nothing in the panel takes
## keyboard or stick focus, so the player stays under control while the mouse changes things.

const Handling := preload("res://src/vehicles/handling.gd")
const Meters := preload("res://src/vehicles/meters.gd")
const Kit := preload("res://src/ui/ui_kit.gd")
const Telemetry := preload("res://src/ui/telemetry_view.gd")

signal opened
signal closed
## Asks the game to put the vehicle back at its starting point.
signal restart_requested
## Asks the game to swap between London and the proving ground.
signal ground_swap_requested

const GROUP_WORLD := "World"
const GROUP_MEASURE := "Measure"
const PANEL_WIDTH := 600.0
const MPH := 2.23694

## The car, which the meters and the drawn readouts follow whatever else is shown.
var vehicle: RigidBody3D = null
## Everything the panel can be pointed at: {"object", "schema", "key", "title", "kind"}.
## Each object keeps its values in `params` and answers `apply_params` and `reload_params`.
var subjects: Array[Dictionary] = []
## The one being shown: its object, what kind of thing it is (&"vehicle", &"foot" or
## &"weapon"), its schema and the name of its handling file.
var subject: Object = null
var subject_kind: StringName = &"vehicle"
var schema: Array = []
var vehicle_key: String = ""
var vehicle_name: String = ""
var meters: Meters = Meters.new()

var _panel: PanelContainer = null
var _title: Label = null
var _subject_bar: HFlowContainer = null
var _subject_buttons: Dictionary = {}
var _readouts: VBoxContainer = null
var _readout_grid: GridContainer = null
var _readout_clock: float = 0.0
var _arsenal: Node = null
var _player: Node = null
var _status: Label = null
var _tip: Label = null
var _groups: HFlowContainer = null
var _rows: VBoxContainer = null
var _telemetry: Control = null
var _group: String = ""
var _group_buttons: Dictionary = {}
var _measure_labels: Dictionary = {}
var _dirty: bool = false
var _unsaved: Dictionary = {}
var _ground_button: Button = null
var _on_proving_ground: bool = false
var _soho_available: bool = true


func _ready() -> void:
	layer = 20
	visible = false
	_build()


## Points the panel at a vehicle. `entries` is its schema; `key` names its handling file.
func show_vehicle(body: RigidBody3D, entries: Array, key: String) -> void:
	vehicle = body
	meters.reset()
	_telemetry.set(&"vehicle", vehicle)
	add_subject(body, entries, key, &"vehicle")
	show_subject(key)


## Adds something else the panel can be pointed at: the player on foot, or a weapon.
func add_subject(object: Object, entries: Array, key: String, kind: StringName) -> void:
	var entry: Dictionary = {"object": object, "schema": entries, "key": key, "title": Handling.display_name(key), "kind": kind}
	for index: int in subjects.size():
		if str(subjects[index]["key"]) == key:
			subjects[index] = entry
			_build_subject_bar()
			return
	subjects.append(entry)
	_build_subject_bar()


## Shows the subject whose handling file is `key`.
func show_subject(key: String) -> void:
	for entry: Dictionary in subjects:
		if str(entry["key"]) != key:
			continue
		if subject == entry["object"] and vehicle_key == key:
			return
		# Changes made to the last one stay made; remember they were not saved.
		if subject != null:
			_unsaved[vehicle_key] = _dirty
		subject = entry["object"]
		subject_kind = entry["kind"]
		schema = entry["schema"]
		vehicle_key = key
		vehicle_name = str(entry["title"])
		_title.text = "Handling: %s" % vehicle_name
		_dirty = bool(_unsaved.get(key, false))
		for name_of: String in _subject_buttons.keys():
			(_subject_buttons[name_of] as Button).set_pressed_no_signal(name_of == key)
		_telemetry.visible = subject_kind == &"vehicle"
		_readouts.visible = subject_kind != &"vehicle"
		_readout_clock = 0.0
		_build_groups()
		_select_group(_group if _group_buttons.has(_group) else str(schema[0]["group"]))
		_refresh_status("")
		return


## Lets the panel follow what the player is using: the car while driving, and on foot the
## weapon in hand, or the walking and running numbers when the hands are empty.
func watch_player(player: Node, arsenal: Node) -> void:
	_player = player
	_arsenal = arsenal
	arsenal.connect(&"switched", func(_weapon: RefCounted) -> void:
		# Changing weapon with a weapon's numbers up brings up the new one's.
		if subject_kind == &"weapon" and arsenal.get(&"current") != null:
			show_for_player())


## Shows whatever the player is using right now.
func show_for_player() -> void:
	if _player == null or not bool(_player.get(&"on_foot")):
		for entry: Dictionary in subjects:
			if entry["kind"] == &"vehicle":
				show_subject(str(entry["key"]))
				return
		return
	var held: RefCounted = _arsenal.get(&"current") if _arsenal != null else null
	if held != null:
		show_subject(str(held.get(&"key")))
		return
	for entry: Dictionary in subjects:
		if entry["kind"] == &"foot":
			show_subject(str(entry["key"]))
			return


func toggle() -> void:
	visible = not visible
	if visible:
		show_for_player()
		opened.emit()
	else:
		closed.emit()


## Tells the panel which ground the game is on, for the button that swaps between them.
func set_ground(on_proving_ground: bool, soho_available: bool) -> void:
	_on_proving_ground = on_proving_ground
	_soho_available = soho_available
	if _ground_button != null:
		_ground_button.text = "Back to London" if on_proving_ground else "Go to the proving ground"
		_ground_button.disabled = on_proving_ground and not soho_available


func _physics_process(dt: float) -> void:
	if vehicle == null or not is_instance_valid(vehicle):
		return
	var accel: Vector3 = vehicle.get(&"accel_g")
	meters.update(absf(float(vehicle.get(&"forward_speed"))), float(vehicle.get(&"throttle_applied")),
		float(vehicle.get(&"brake_applied")), accel.x, rad_to_deg(float(vehicle.get(&"rear_slide_angle"))), dt)


func _process(delta: float) -> void:
	if not visible or subject == null:
		return
	if subject_kind == &"vehicle":
		_telemetry.queue_redraw()
		if _group == GROUP_MEASURE:
			_update_measure()
		return
	_readout_clock -= delta
	if _readout_clock <= 0.0:
		_readout_clock = 0.1
		_update_readouts()


# --- Building the panel ------------------------------------------------------------------

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override(&"panel", Kit.flat(Kit.SLATE, 8, 14))
	_panel.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	_panel.offset_left = 14.0
	_panel.offset_top = 14.0
	_panel.offset_bottom = -14.0
	_panel.offset_right = 14.0 + PANEL_WIDTH
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)

	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 8)
	_panel.add_child(column)

	var head: HBoxContainer = HBoxContainer.new()
	head.add_theme_constant_override(&"separation", 8)
	column.add_child(head)
	_title = Kit.label("Handling", Kit.SIZE_TITLE)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	var save: Button = Kit.button("Save", false)
	save.tooltip_text = "Write these values to the handling file."
	save.pressed.connect(_on_save)
	head.add_child(save)
	var revert: Button = Kit.button("Revert", false)
	revert.tooltip_text = "Throw away unsaved changes and load the file again."
	revert.pressed.connect(_on_revert)
	head.add_child(revert)
	var factory: Button = Kit.button("Factory", false)
	factory.tooltip_text = "Load the values the game shipped with. Nothing is written until you save."
	factory.pressed.connect(_on_factory)
	head.add_child(factory)

	_status = Kit.label("", Kit.SIZE_SMALL, Kit.TEXT_DIM)
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(_status)

	# What the panel is pointed at. Hidden while there is only the one thing.
	_subject_bar = HFlowContainer.new()
	_subject_bar.add_theme_constant_override(&"h_separation", 6)
	_subject_bar.add_theme_constant_override(&"v_separation", 6)
	_subject_bar.visible = false
	column.add_child(_subject_bar)

	_groups = HFlowContainer.new()
	_groups.add_theme_constant_override(&"h_separation", 6)
	_groups.add_theme_constant_override(&"v_separation", 6)
	column.add_child(_groups)

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_rows = VBoxContainer.new()
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override(&"separation", 4)
	scroll.add_child(_rows)

	_tip = Kit.label("Point at a name to see what it does.", Kit.SIZE_SMALL, Kit.TEXT_DIM)
	_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tip.custom_minimum_size = Vector2(0.0, 44.0)
	column.add_child(_tip)

	_telemetry = Telemetry.new()
	_telemetry.custom_minimum_size = Vector2(0.0, 236.0)
	_telemetry.set(&"meters", meters)
	column.add_child(_telemetry)

	# On foot and for a weapon the live figures are a short list instead of a drawing.
	_readouts = VBoxContainer.new()
	_readouts.custom_minimum_size = Vector2(0.0, 150.0)
	_readouts.add_theme_constant_override(&"separation", 6)
	_readouts.visible = false
	column.add_child(_readouts)
	_readout_grid = GridContainer.new()
	_readout_grid.columns = 2
	_readout_grid.add_theme_constant_override(&"h_separation", 14)
	_readout_grid.add_theme_constant_override(&"v_separation", 4)
	_readouts.add_child(_readout_grid)


func _build_subject_bar() -> void:
	for child: Node in _subject_bar.get_children():
		child.queue_free()
	_subject_buttons.clear()
	_subject_bar.visible = subjects.size() > 1
	for entry: Dictionary in subjects:
		var key: String = entry["key"]
		var button: Button = Kit.button(str(entry["title"]), false)
		button.toggle_mode = true
		button.add_theme_font_size_override(&"font_size", Kit.SIZE_SMALL)
		button.set_pressed_no_signal(key == vehicle_key)
		button.pressed.connect(show_subject.bind(key))
		_subject_bar.add_child(button)
		_subject_buttons[key] = button


## The live figures for the player on foot or a weapon, as the thing itself reports them.
func _update_readouts() -> void:
	if subject == null or not subject.has_method(&"readouts"):
		return
	var rows: Array = subject.call(&"readouts")
	if _readout_grid.get_child_count() != rows.size() * 2:
		for child: Node in _readout_grid.get_children():
			_readout_grid.remove_child(child)
			child.queue_free()
		for row: Array in rows:
			var name_label: Label = Kit.label(str(row[0]), Kit.SIZE_SMALL, Kit.TEXT_DIM)
			name_label.custom_minimum_size = Vector2(150.0, 0.0)
			_readout_grid.add_child(name_label)
			_readout_grid.add_child(Kit.label("", Kit.SIZE_SMALL))
	for index: int in rows.size():
		(_readout_grid.get_child(index * 2) as Label).text = str((rows[index] as Array)[0])
		(_readout_grid.get_child(index * 2 + 1) as Label).text = str((rows[index] as Array)[1])


func _build_groups() -> void:
	for child: Node in _groups.get_children():
		child.queue_free()
	_group_buttons.clear()
	var names: Array[String] = []
	for entry: Dictionary in schema:
		if not names.has(str(entry["group"])):
			names.append(str(entry["group"]))
	names.append(GROUP_WORLD)
	if subject_kind == &"vehicle":
		names.append(GROUP_MEASURE)
	for group_name: String in names:
		var button: Button = Kit.button(group_name, false)
		button.toggle_mode = true
		button.add_theme_font_size_override(&"font_size", Kit.SIZE_SMALL)
		button.pressed.connect(_select_group.bind(group_name))
		_groups.add_child(button)
		_group_buttons[group_name] = button


func _select_group(group_name: String) -> void:
	_group = group_name
	for key: String in _group_buttons.keys():
		(_group_buttons[key] as Button).set_pressed_no_signal(key == group_name)
	for child: Node in _rows.get_children():
		child.queue_free()
	_measure_labels.clear()
	_ground_button = null
	if group_name == GROUP_WORLD:
		_build_world_rows()
	elif group_name == GROUP_MEASURE:
		_build_measure_rows()
	else:
		for entry: Dictionary in schema:
			if str(entry["group"]) == group_name:
				_rows.add_child(_row_for(entry))


func _row_for(entry: Dictionary) -> Control:
	var key: String = entry["key"]
	var kind: String = entry.get("type", "float")
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	var name_label: Label = Kit.label(str(entry["label"]), Kit.SIZE_SMALL)
	name_label.custom_minimum_size = Vector2(204.0, 30.0)
	name_label.mouse_filter = Control.MOUSE_FILTER_STOP
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.mouse_entered.connect(_show_tip.bind("%s: %s" % [entry["label"], entry["tip"]]))
	row.add_child(name_label)
	row.mouse_entered.connect(_show_tip.bind("%s: %s" % [entry["label"], entry["tip"]]))

	match kind:
		"bool":
			var check: CheckButton = CheckButton.new()
			check.focus_mode = Control.FOCUS_NONE
			check.button_pressed = float(subject.get(&"params")[key]) > 0.5
			check.toggled.connect(func(on: bool) -> void: _set_value(key, 1.0 if on else 0.0))
			row.add_child(check)
		"enum":
			var picker: OptionButton = OptionButton.new()
			picker.focus_mode = Control.FOCUS_NONE
			picker.add_theme_font_size_override(&"font_size", Kit.SIZE_SMALL)
			for option: Variant in entry["options"]:
				picker.add_item(str(option))
			picker.selected = int(subject.get(&"params")[key])
			picker.item_selected.connect(func(index: int) -> void: _set_value(key, float(index)))
			row.add_child(picker)
		"array":
			var box: LineEdit = LineEdit.new()
			box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			box.add_theme_font_size_override(&"font_size", Kit.SIZE_SMALL)
			box.text = JSON.stringify(subject.get(&"params")[key])
			box.text_submitted.connect(func(text: String) -> void:
				_set_array(key, text, box)
				box.release_focus())
			row.add_child(box)
		_:
			var slider: HSlider = HSlider.new()
			slider.focus_mode = Control.FOCUS_NONE
			slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			slider.min_value = float(entry["min"])
			slider.max_value = float(entry["max"])
			slider.step = float(entry["step"])
			slider.value = float(subject.get(&"params")[key])
			row.add_child(slider)
			var spin: SpinBox = SpinBox.new()
			spin.min_value = float(entry["min"])
			spin.max_value = float(entry["max"])
			spin.step = float(entry["step"])
			spin.value = float(subject.get(&"params")[key])
			spin.custom_minimum_size = Vector2(108.0, 0.0)
			spin.get_line_edit().add_theme_font_size_override(&"font_size", Kit.SIZE_SMALL)
			spin.get_line_edit().text_submitted.connect(func(_text: String) -> void: spin.get_line_edit().release_focus())
			row.add_child(spin)
			slider.value_changed.connect(func(value: float) -> void:
				spin.set_value_no_signal(value)
				_set_value(key, value))
			spin.value_changed.connect(func(value: float) -> void:
				slider.set_value_no_signal(value)
				_set_value(key, value))
			var unit: Label = Kit.label(str(entry["unit"]), Kit.SIZE_SMALL, Kit.TEXT_DIM)
			unit.custom_minimum_size = Vector2(58.0, 0.0)
			row.add_child(unit)
	return row


func _build_world_rows() -> void:
	_rows.add_child(_world_slider("Road wetness", 0.0, 1.0, 0.05, Game.wetness, "",
		"How wet the road is. 0 is dry, 1 is soaked. Grip falls by the vehicle's own wet-grip figure.",
		func(value: float) -> void: Game.wetness = value))
	_rows.add_child(_world_slider("Hour", 0.0, 23.75, 0.25, Game.hour, "h",
		"Time of day. The slice is set on a grey weekday afternoon; this is for looking at other light.",
		func(value: float) -> void: Game.hour = value))

	var buttons: HFlowContainer = HFlowContainer.new()
	buttons.add_theme_constant_override(&"h_separation", 8)
	buttons.add_theme_constant_override(&"v_separation", 8)
	_rows.add_child(buttons)
	var repair: Button = Kit.button("Repair", false)
	repair.pressed.connect(func() -> void: vehicle.call(&"repair"))
	buttons.add_child(repair)
	var recover: Button = Kit.button("Back on the road", false)
	recover.pressed.connect(func() -> void: vehicle.call(&"recover"))
	buttons.add_child(recover)
	var restart: Button = Kit.button("Return to the start", false)
	restart.pressed.connect(func() -> void: restart_requested.emit())
	buttons.add_child(restart)
	_ground_button = Kit.button("Go to the proving ground", false)
	_ground_button.tooltip_text = "A flat, empty test area for measuring the handling."
	_ground_button.pressed.connect(func() -> void: ground_swap_requested.emit())
	buttons.add_child(_ground_button)
	set_ground(_on_proving_ground, _soho_available)


func _world_slider(text: String, lo: float, hi: float, step: float, value: float, unit_text: String, tip: String, on_change: Callable) -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 8)
	var name_label: Label = Kit.label(text, Kit.SIZE_SMALL)
	name_label.custom_minimum_size = Vector2(204.0, 30.0)
	name_label.mouse_filter = Control.MOUSE_FILTER_STOP
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.mouse_entered.connect(_show_tip.bind("%s: %s" % [text, tip]))
	row.add_child(name_label)
	var slider: HSlider = HSlider.new()
	slider.focus_mode = Control.FOCUS_NONE
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.value = value
	row.add_child(slider)
	var readout: Label = Kit.label("%s %s" % [str(snappedf(value, step)), unit_text], Kit.SIZE_SMALL, Kit.TEXT_DIM)
	readout.custom_minimum_size = Vector2(108.0 + 58.0 + 8.0, 0.0)
	row.add_child(readout)
	slider.value_changed.connect(func(new_value: float) -> void:
		readout.text = "%s %s" % [str(snappedf(new_value, step)), unit_text]
		on_change.call(new_value))
	return row


func _build_measure_rows() -> void:
	var note: Label = Kit.label("These fill in as you drive. Floor it from a standstill for 0 to 60; brake hard from above 60 mph for the stopping distance.", Kit.SIZE_SMALL, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rows.add_child(note)
	for item: Array in [
		["zero_sixty", "0 to 60 mph"],
		["zero_hundred", "0 to 100 km/h"],
		["stop", "60 mph to a stop"],
		["corner", "Cornering"],
		["slide", "Tail slide"],
		["top", "Top speed"],
		["now", "Timing now"],
	]:
		var row: HBoxContainer = HBoxContainer.new()
		var name_label: Label = Kit.label(str(item[1]), Kit.SIZE_BODY)
		name_label.custom_minimum_size = Vector2(204.0, 32.0)
		row.add_child(name_label)
		var value: Label = Kit.label("-", Kit.SIZE_BODY)
		row.add_child(value)
		_rows.add_child(row)
		_measure_labels[item[0]] = value
	var reset: Button = Kit.button("Clear the figures", false)
	reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reset.pressed.connect(func() -> void: meters.reset())
	_rows.add_child(reset)
	_update_measure()


func _update_measure() -> void:
	if _measure_labels.is_empty():
		return
	(_measure_labels["zero_sixty"] as Label).text = _pair(meters.zero_to_sixty_last, meters.zero_to_sixty_best, "s", 2)
	(_measure_labels["zero_hundred"] as Label).text = ("%.2f s" % meters.zero_to_hundred_last) if meters.zero_to_hundred_last > 0.0 else "-"
	(_measure_labels["stop"] as Label).text = _pair(meters.stop_last, meters.stop_best, "m", 1)
	(_measure_labels["corner"] as Label).text = "%.2f g now, %.2f g best" % [meters.corner_recent, meters.corner_best]
	(_measure_labels["slide"] as Label).text = "%.0f degrees" % meters.slide_peak
	(_measure_labels["top"] as Label).text = "%.0f mph" % (meters.top_speed * MPH)
	var now: String = "-"
	if meters.timing == "launch":
		now = "0 to 60: %.1f s" % meters.timing_value
	elif meters.timing == "stop":
		now = "stopping: %.1f m" % meters.timing_value
	(_measure_labels["now"] as Label).text = now


func _pair(last: float, best: float, unit_text: String, places: int) -> String:
	if last <= 0.0:
		return "-"
	var pattern: String = "%." + str(places) + "f"
	return (pattern + " %s last, " + pattern + " %s best") % [last, unit_text, best, unit_text]


# --- Changing and saving ---------------------------------------------------------------

func _set_value(key: String, value: float) -> void:
	var params: Dictionary = subject.get(&"params")
	params[key] = value
	subject.call(&"apply_params")
	_dirty = true
	_refresh_status("")


func _set_array(key: String, text: String, box: LineEdit) -> void:
	var parsed: Variant = JSON.parse_string(text)
	var good: bool = parsed is Array and not (parsed as Array).is_empty()
	if good:
		for item: Variant in parsed:
			var number: bool = item is float or item is int
			var pair: bool = item is Array and (item as Array).size() == 2
			good = good and (number or pair)
	if not good:
		box.add_theme_color_override(&"font_color", Kit.BAD)
		_refresh_status("That list could not be read. Use numbers in square brackets, like [4.7, 3.1, 2.1].")
		return
	box.remove_theme_color_override(&"font_color")
	var params: Dictionary = subject.get(&"params")
	params[key] = parsed
	subject.call(&"apply_params")
	_dirty = true
	_refresh_status("")


func _on_save() -> void:
	var path: String = Handling.save_values(vehicle_key, schema, subject.get(&"params"), vehicle_name)
	if path.is_empty():
		_refresh_status("Could not save. See the log for why.")
		return
	_dirty = false
	_refresh_status("Saved to %s" % ProjectSettings.globalize_path(path))


func _on_revert() -> void:
	subject.call(&"reload_params")
	_dirty = false
	_select_group(_group)
	_refresh_status("Loaded the saved values again.")


func _on_factory() -> void:
	subject.set(&"params", Handling.load_values(vehicle_key, schema, false))
	subject.call(&"apply_params")
	_dirty = true
	_select_group(_group)
	_refresh_status("")


func _refresh_status(message: String) -> void:
	if not message.is_empty():
		_status.text = message
	elif _dirty:
		_status.text = "Unsaved changes. Save writes them to the handling file."
	else:
		var where: String = Handling.project_path(vehicle_key) if Handling.saves_into_project() else Handling.user_path(vehicle_key)
		_status.text = "Saves go to %s" % ProjectSettings.globalize_path(where)
	_status.add_theme_color_override(&"font_color", Kit.WARN if _dirty and message.is_empty() else Kit.TEXT_DIM)


func _show_tip(text: String) -> void:
	_tip.text = text
