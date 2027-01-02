extends CanvasLayer
## The pause menu: carry on, change the controls, change the settings, read the credits.
##
## It works with a mouse, with the keyboard, and with a controller (D-pad or stick to
## move, the bottom face button to choose, the right-hand one to go back).

const Kit := preload("res://src/ui/ui_kit.gd")
const Credits := preload("res://src/ui/credits_text.gd")

signal opened
signal closed
## The player asked to see the list of controls again.
signal hints_requested
## The player asked to go back to where the game starts.
signal restart_requested
## The player asked for the frame-rate test.
signal benchmark_requested
## Asks the game to put the player down at one of the map's named places.
signal place_requested(key: String)

const PAGE_MENU := "menu"
const PAGE_CONTROLS := "controls"
const PAGE_SETTINGS := "settings"
const PAGE_CREDITS := "credits"
const PAGE_PLACES := "places"
const PLACE_COLUMNS := 3
const PANEL_WIDTH := 860.0
const SCALES: Array = [[0.0, "Automatic (about 1080 lines)"], [0.5, "50%"], [0.67, "67%"], [0.75, "75%"], [0.85, "85%"], [1.0, "100% (sharpest)"]]
## What each controller layout is, in the order `Inputs.LAYOUTS` lists them.
const LAYOUT_NOTES: Array[String] = [
	"Standard: on foot, click the left stick to sprint and press the bottom button to jump. Every controller binding is back to this layout.",
	"Classic: on foot, hold the bottom button to sprint and press the left one to jump. Every controller binding is now this layout.",
	"Left-handed: the two sticks, the two triggers, the two shoulder buttons and the two stick clicks change sides. Every controller binding is now this layout.",
]

## The map's named places, for the page that goes to one: {"key", "title"} each, in the
## order they are shown. Empty where there is no map to go about in.
var places: Array[Dictionary] = []

var _root: Control = null
var _title: Label = null
var _body: VBoxContainer = null
var _note: Label = null
var _page: String = PAGE_MENU
var _bind_buttons: Dictionary = {}
var _capture_action: StringName = &""
var _capture_slot: StringName = &""
var _capture_time: float = 0.0
## The line on the controls page that says which controller is in use, and which of the
## two sets of controller bindings that page is showing.
var _pad_line: Label = null
var _pad_slot: StringName = &""
var _layout_pick: OptionButton = null


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build()
	Inputs.bindings_changed.connect(_refresh_bindings)
	Inputs.device_changed.connect(func(_device: StringName, _family: StringName) -> void: _on_device_changed())
	Inputs.pad_changed.connect(func(_title: String, _connected: bool, _in_use: bool, _known: bool) -> void: _on_device_changed())


func is_open() -> bool:
	return visible


func open() -> void:
	if visible:
		return
	visible = true
	get_tree().paused = true
	_show(PAGE_MENU)
	opened.emit()


func close() -> void:
	if not visible:
		return
	_capture_action = &""
	visible = false
	get_tree().paused = false
	closed.emit()


func _input(event: InputEvent) -> void:
	if not visible:
		if event.is_action_pressed(&"pause") and not event.is_echo():
			open()
			get_viewport().set_input_as_handled()
		return
	if _capture_action != &"":
		_capture(event)
		return
	if (event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel")) and not event.is_echo():
		get_viewport().set_input_as_handled()
		if _page == PAGE_MENU:
			close()
		else:
			_show(PAGE_MENU)


func _process(delta: float) -> void:
	if _capture_action == &"":
		return
	_capture_time += delta
	if _capture_time > 6.0:
		_end_capture("Nothing pressed. Left as it was.")


# --- Rebinding ---------------------------------------------------------------------------

func _start_capture(action: StringName, slot: StringName) -> void:
	_capture_action = action
	_capture_slot = slot
	_capture_time = 0.0
	var button: Button = _bind_buttons[[action, slot]]
	button.text = "Press a key or mouse button" if slot == Inputs.DEVICE_KEYS else "Press a button or move a stick"
	# A controller has no key that means "never mind": any of its buttons may be the one
	# wanted, so the way out there is to press nothing.
	var way_out: String = "Escape leaves it as it was"
	if Inputs.device == Inputs.DEVICE_PAD:
		way_out = "Escape, or press nothing for six seconds, and it is left as it was"
	_note.text = "Changing: %s. %s." % [Inputs.label_of(action), way_out]


func _capture(event: InputEvent) -> void:
	# Nothing else on screen should react while a key is being chosen.
	if event is InputEventKey or event is InputEventJoypadButton or event is InputEventMouseButton or event is InputEventJoypadMotion:
		get_viewport().set_input_as_handled()
	if event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		_end_capture("Left as it was.")
		return
	# Every event is looked at, so that where an axis rests is known from the first of them.
	var binding: Dictionary = Inputs.binding_from_event(event, _capture_slot)
	# Ignore the press that started this, and a stick still coming back to rest.
	if _capture_time < 0.3 or binding.is_empty():
		return
	var action: StringName = _capture_action
	var displaced: StringName = Inputs.rebind(action, _capture_slot, binding)
	var message: String = "%s is now %s." % [Inputs.label_of(action), Inputs.binding_text(action, _capture_slot)]
	if displaced != &"":
		message += " %s used that and now has nothing: set it again if you need it." % Inputs.label_of(displaced)
	_end_capture(message)


func _end_capture(message: String) -> void:
	_capture_action = &""
	_note.text = message
	_refresh_bindings()


func _refresh_bindings() -> void:
	for key: Array in _bind_buttons.keys():
		var button: Button = _bind_buttons[key]
		if is_instance_valid(button) and not (key[0] == _capture_action and key[1] == _capture_slot):
			button.text = Inputs.binding_text(key[0], key[1])
	if _pad_line != null and is_instance_valid(_pad_line):
		_pad_line.text = Inputs.pad_line()
	if _layout_pick != null and is_instance_valid(_layout_pick):
		for i: int in Inputs.LAYOUTS.size():
			if Inputs.LAYOUTS[i][0] == Inputs.layout:
				_layout_pick.selected = i


## A different device is in the player's hands, or a controller came or went. The names
## on the page change, and the page itself if the new controller goes by the other set.
func _on_device_changed() -> void:
	if visible and _page == PAGE_CONTROLS and Inputs.pad_slot() != _pad_slot:
		_show(PAGE_CONTROLS)
	else:
		_refresh_bindings()
		if visible and _page == PAGE_MENU:
			_note.text = _menu_note()


# --- Pages -------------------------------------------------------------------------------

func _show(page: String) -> void:
	_page = page
	_capture_action = &""
	_bind_buttons.clear()
	for child: Node in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	_note.text = ""
	var first: Control = null
	match page:
		PAGE_MENU:
			_title.text = "Paused"
			first = _menu_page()
		PAGE_CONTROLS:
			_title.text = "Controls"
			first = _controls_page()
		PAGE_SETTINGS:
			_title.text = "Settings"
			first = _settings_page()
		PAGE_CREDITS:
			_title.text = "Credits"
			first = _credits_page()
		PAGE_PLACES:
			_title.text = "Go to a place"
			first = _places_page()
	if first != null:
		_focus.call_deferred(first)


## Gives the keyboard and the controller a place to start from on a page, once it is laid
## out. The page may have been replaced again by then.
func _focus(control: Control) -> void:
	if is_instance_valid(control) and control.is_inside_tree() and visible:
		control.grab_focus()


func _menu_page() -> Control:
	var resume: Button = _wide_button("Carry on", close)
	_wide_button("Controls", _show.bind(PAGE_CONTROLS))
	_wide_button("Settings", _show.bind(PAGE_SETTINGS))
	_wide_button("Show the controls on screen again", func() -> void:
		close()
		hints_requested.emit())
	_wide_button("Back to the start", func() -> void:
		close()
		restart_requested.emit())
	if not places.is_empty():
		_wide_button("Go to a place", _show.bind(PAGE_PLACES))
	_wide_button("Measure the frame rate (takes a minute)", func() -> void:
		close()
		benchmark_requested.emit())
	_wide_button("Credits and licences", _show.bind(PAGE_CREDITS))
	_wide_button("Quit to desktop", func() -> void: get_tree().quit())
	_note.text = _menu_note()
	return resume


## The line under the menu: which release this is and, with a controller in the player's
## hands, which of its buttons choose and go back.
func _menu_note() -> String:
	var by_pad: String = ""
	if Inputs.device == Inputs.DEVICE_PAD and Inputs.pad_known:
		by_pad = "%s chooses, %s goes back.  " % [Inputs.menu_prompt(&"ui_accept"), Inputs.menu_prompt(&"ui_cancel")]
	return "Version %s.  %sHandling panel: %s while driving." % [str(ProjectSettings.get_setting("application/config/version", "")), by_pad, Inputs.prompt(&"debug_panel")]


func _controls_page() -> Control:
	var back: Button = _wide_button("Back", _show.bind(PAGE_MENU))
	_pad_slot = Inputs.pad_slot()
	_pad_line = Kit.label(Inputs.pad_line(), Kit.SIZE_SMALL, Kit.TEXT_DIM)
	_pad_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pad_line.custom_minimum_size = Vector2(PANEL_WIDTH - 60.0, 0.0)
	_body.add_child(_pad_line)
	if _pad_slot == Inputs.DEVICE_PAD:
		# A layout is a whole set of controller bindings, for a controller with a layout.
		var names: Array = []
		var current: int = 0
		for i: int in Inputs.LAYOUTS.size():
			names.append(Inputs.LAYOUTS[i][1])
			if Inputs.LAYOUTS[i][0] == Inputs.layout:
				current = i
		_layout_pick = _choice("Controller layout", names, current, func(index: int) -> void:
			Inputs.use_layout(Inputs.LAYOUTS[index][0])
			_note.text = LAYOUT_NOTES[index])
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0.0, 500.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	_body.add_child(scroll)
	var list: VBoxContainer = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override(&"separation", 4)
	scroll.add_child(list)
	for group: String in Inputs.groups():
		var head: HBoxContainer = HBoxContainer.new()
		var group_label: Label = Kit.label(group, Kit.SIZE_BODY, Kit.ACCENT.lightened(0.25))
		group_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(group_label)
		for column: String in ["Keyboard and mouse", "Controller"]:
			var column_label: Label = Kit.label(column, Kit.SIZE_SMALL, Kit.TEXT_DIM)
			column_label.custom_minimum_size = Vector2(250.0, 0.0)
			column_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			head.add_child(column_label)
		var gap: Control = Control.new()
		gap.custom_minimum_size = Vector2(0.0, 8.0)
		list.add_child(gap)
		list.add_child(head)
		for action: Dictionary in Inputs.actions_in(group):
			var row: HBoxContainer = HBoxContainer.new()
			var name_label: Label = Kit.label(str(action["label"]), Kit.SIZE_BODY)
			name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(name_label)
			var id: StringName = action["id"]
			for slot: StringName in [Inputs.DEVICE_KEYS, _pad_slot]:
				var button: Button = Kit.button(Inputs.binding_text(id, slot))
				button.custom_minimum_size = Vector2(250.0, 0.0)
				button.clip_text = true
				# Looking around with the mouse is not a key and cannot be given one here.
				if slot == Inputs.DEVICE_KEYS and Inputs.is_mouse_look(id):
					button.disabled = true
					button.focus_mode = Control.FOCUS_NONE
				else:
					button.pressed.connect(_start_capture.bind(id, slot))
				_bind_buttons[[id, slot]] = button
				row.add_child(button)
			list.add_child(row)
	_wide_button("Put every control back to how it started", func() -> void:
		Inputs.reset_to_defaults()
		_note.text = "All controls are back to how they started.")
	return back


func _settings_page() -> Control:
	var back: Button = _wide_button("Back", _show.bind(PAGE_MENU))
	_toggle("Fullscreen", "fullscreen")
	_toggle("Match the screen's refresh (V-sync)", "vsync")
	_choice("Detail", ["Low", "Medium", "High"], int(Game.settings["detail"]), func(index: int) -> void: Game.set_setting("detail", index))
	var scale_names: Array = []
	var scale_index: int = 0
	for i: int in SCALES.size():
		scale_names.append(SCALES[i][1])
		if is_equal_approx(float(SCALES[i][0]), float(Game.settings["render_scale"])):
			scale_index = i
	_choice("Sharpness of the 3D view", scale_names, scale_index, func(index: int) -> void: Game.set_setting("render_scale", float(SCALES[index][0])))
	_slider("Volume", 0.0, 1.0, 0.05, float(Game.settings["volume"]), func(value: float) -> void: Game.set_setting("volume", value))
	_slider("Mouse look speed", 0.3, 3.0, 0.1, float(Game.settings["mouse_sensitivity"]), func(value: float) -> void: Game.set_setting("mouse_sensitivity", value))
	_toggle("Flip looking up and down", "invert_look")
	_toggle("Show speed", "show_speed")
	_toggle("Show frames per second", "show_fps")
	var rain: Button = _check("Rain", Game.raining)
	rain.toggled.connect(func(on: bool) -> void: Game.raining = on)
	_note.text = "Lower the detail or the sharpness if the game does not run smoothly."
	return back


func _credits_page() -> Control:
	var back: Button = _wide_button("Back", _show.bind(PAGE_MENU))
	var text: RichTextLabel = RichTextLabel.new()
	text.custom_minimum_size = Vector2(0.0, 600.0)
	text.bbcode_enabled = false
	text.focus_mode = Control.FOCUS_ALL
	text.add_theme_font_size_override(&"normal_font_size", Kit.SIZE_SMALL)
	text.add_theme_color_override(&"default_color", Kit.TEXT)
	text.text = Credits.full_text()
	_body.add_child(text)
	return back


## A button for each named place of the map. Choosing one shuts the menu and asks the game
## to go there.
func _places_page() -> Control:
	var back: Button = _wide_button("Back", _show.bind(PAGE_MENU))
	var grid: GridContainer = GridContainer.new()
	grid.columns = PLACE_COLUMNS
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.add_theme_constant_override(&"v_separation", 8)
	_body.add_child(grid)
	for place: Dictionary in places:
		var button: Button = Kit.button(str(place["title"]))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.clip_text = true
		button.pressed.connect(func() -> void:
			close()
			place_requested.emit(str(place["key"])))
		grid.add_child(button)
	# Where the D-pad goes from each is said outright. Left to itself the engine picks
	# whatever it thinks nearest, and from the first row that is the wide button above.
	var count: int = grid.get_child_count()
	for i: int in count:
		var button: Control = grid.get_child(i)
		var column: int = i % PLACE_COLUMNS
		var left: Control = grid.get_child(i - 1) if column > 0 else button
		var right: Control = grid.get_child(i + 1) if column < PLACE_COLUMNS - 1 and i + 1 < count else button
		var above: Control = grid.get_child(i - PLACE_COLUMNS) if i >= PLACE_COLUMNS else back
		var below: Control = grid.get_child(i + PLACE_COLUMNS) if i + PLACE_COLUMNS < count else button
		button.focus_neighbor_left = button.get_path_to(left)
		button.focus_neighbor_right = button.get_path_to(right)
		button.focus_neighbor_top = button.get_path_to(above)
		button.focus_neighbor_bottom = button.get_path_to(below)
	if count > 0:
		back.focus_neighbor_bottom = back.get_path_to(grid.get_child(0))
	_note.text = "You are put down there in the car, wherever you were."
	return back


# --- Parts -------------------------------------------------------------------------------

func _wide_button(text: String, action: Callable) -> Button:
	var button: Button = Kit.button(text)
	button.pressed.connect(action)
	_body.add_child(button)
	return button


func _row(text: String) -> HBoxContainer:
	var row: HBoxContainer = HBoxContainer.new()
	var label: Label = Kit.label(text, Kit.SIZE_BODY)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	_body.add_child(row)
	return row


## An on/off switch that says which it is, and works with a controller.
func _check(text: String, on: bool) -> Button:
	var row: HBoxContainer = _row(text)
	var check: Button = Kit.button("On" if on else "Off")
	check.toggle_mode = true
	check.button_pressed = on
	check.custom_minimum_size = Vector2(120.0, 0.0)
	check.toggled.connect(func(now_on: bool) -> void: check.text = "On" if now_on else "Off")
	row.add_child(check)
	return check


func _toggle(text: String, key: String) -> void:
	var check: Button = _check(text, bool(Game.settings[key]))
	check.toggled.connect(func(on: bool) -> void: Game.set_setting(key, on))


func _choice(text: String, names: Array, selected: int, on_pick: Callable) -> OptionButton:
	var row: HBoxContainer = _row(text)
	var option: OptionButton = OptionButton.new()
	for item: String in names:
		option.add_item(item)
	option.selected = selected
	option.custom_minimum_size = Vector2(320.0, 0.0)
	option.item_selected.connect(on_pick)
	row.add_child(option)
	return option


func _slider(text: String, lo: float, hi: float, step: float, value: float, on_change: Callable) -> void:
	var row: HBoxContainer = _row(text)
	var slider: HSlider = HSlider.new()
	slider.min_value = lo
	slider.max_value = hi
	slider.step = step
	slider.value = value
	slider.custom_minimum_size = Vector2(320.0, 24.0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(on_change)
	row.add_child(slider)


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	var dim: ColorRect = ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)
	var centre: CenterContainer = CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(centre)
	var panel: PanelContainer = PanelContainer.new()
	panel.add_theme_stylebox_override(&"panel", Kit.flat(Kit.SLATE, 8, 26))
	panel.custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	centre.add_child(panel)
	var column: VBoxContainer = VBoxContainer.new()
	column.add_theme_constant_override(&"separation", 12)
	panel.add_child(column)
	var head: HBoxContainer = HBoxContainer.new()
	column.add_child(head)
	var bar: ColorRect = ColorRect.new()
	bar.color = Kit.ACCENT
	bar.custom_minimum_size = Vector2(7.0, 34.0)
	head.add_child(bar)
	var spacer: Control = Control.new()
	spacer.custom_minimum_size = Vector2(8.0, 0.0)
	head.add_child(spacer)
	_title = Kit.label("Paused", Kit.SIZE_PLATE)
	head.add_child(_title)
	_body = VBoxContainer.new()
	_body.add_theme_constant_override(&"separation", 8)
	column.add_child(_body)
	_note = Kit.label("", Kit.SIZE_SMALL, Kit.TEXT_DIM)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(PANEL_WIDTH - 60.0, 0.0)
	column.add_child(_note)
