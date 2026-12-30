extends Node
## The one input layer for every vehicle and for going about on foot.
##
## Each thing a player can do is an action with two bindings: one on the keyboard or
## mouse, one on a controller. Vehicles never read devices; the player node asks this
## layer to fill in a set of controls. Every binding can be changed and is saved to
## user://bindings.json.
##
## Actions are grouped by where they apply, so one button can do different jobs in a car,
## on foot and in the helicopter without clashing.

const Controls := preload("res://src/vehicles/vehicle_controls.gd")
const FootControls := preload("res://src/foot/foot_controls.gd")

signal device_changed(device: StringName, pad_style: StringName)
signal bindings_changed

const BINDINGS_PATH := "user://bindings.json"

const GROUP_ALL := "Any vehicle"
const GROUP_DRIVE := "Car and motorbike"
const GROUP_BIKE := "Motorbike"
const GROUP_HELI := "Helicopter"
const GROUP_FOOT := "On foot"
const GROUP_EVERYWHERE := "Everywhere"

const DEVICE_KEYS := &"keys"
const DEVICE_PAD := &"pad"
const STYLE_PLAYSTATION := &"playstation"
const STYLE_XBOX := &"xbox"

## Every action: id, name on screen, group, default key or mouse binding, default
## controller binding. Bindings are small dictionaries; see `_event_from`.
const ACTIONS: Array = [
	# --- Car and motorbike ---------------------------------------------------------
	{"id": &"accelerate", "label": "Accelerate", "group": GROUP_DRIVE, "keys": {"key": KEY_W}, "pad": {"axis": JOY_AXIS_TRIGGER_RIGHT, "sign": 1}},
	{"id": &"brake", "label": "Brake and reverse", "group": GROUP_DRIVE, "keys": {"key": KEY_S}, "pad": {"axis": JOY_AXIS_TRIGGER_LEFT, "sign": 1}},
	{"id": &"steer_left", "label": "Steer left", "group": GROUP_DRIVE, "keys": {"key": KEY_A}, "pad": {"axis": JOY_AXIS_LEFT_X, "sign": -1}},
	{"id": &"steer_right", "label": "Steer right", "group": GROUP_DRIVE, "keys": {"key": KEY_D}, "pad": {"axis": JOY_AXIS_LEFT_X, "sign": 1}},
	{"id": &"handbrake", "label": "Handbrake", "group": GROUP_DRIVE, "keys": {"key": KEY_SPACE}, "pad": {"button": JOY_BUTTON_A}},
	{"id": &"horn", "label": "Horn", "group": GROUP_DRIVE, "keys": {"key": KEY_E}, "pad": {"button": JOY_BUTTON_LEFT_STICK}},
	{"id": &"headlights", "label": "Headlights", "group": GROUP_DRIVE, "keys": {"key": KEY_H}, "pad": {"button": JOY_BUTTON_B}},
	{"id": &"indicator_left", "label": "Indicate left", "group": GROUP_DRIVE, "keys": {"key": KEY_Z}, "pad": {"button": JOY_BUTTON_DPAD_LEFT}},
	{"id": &"indicator_right", "label": "Indicate right", "group": GROUP_DRIVE, "keys": {"key": KEY_X}, "pad": {"button": JOY_BUTTON_DPAD_RIGHT}},
	# --- Motorbike only ------------------------------------------------------------
	{"id": &"lean_forward", "label": "Shift weight forward", "group": GROUP_BIKE, "keys": {"key": KEY_SHIFT}, "pad": {"axis": JOY_AXIS_LEFT_Y, "sign": -1}},
	{"id": &"lean_back", "label": "Shift weight back (wheelie)", "group": GROUP_BIKE, "keys": {"key": KEY_CTRL}, "pad": {"axis": JOY_AXIS_LEFT_Y, "sign": 1}},
	# --- Helicopter ----------------------------------------------------------------
	{"id": &"heli_climb", "label": "Climb", "group": GROUP_HELI, "keys": {"key": KEY_W}, "pad": {"axis": JOY_AXIS_TRIGGER_RIGHT, "sign": 1}},
	{"id": &"heli_descend", "label": "Descend", "group": GROUP_HELI, "keys": {"key": KEY_S}, "pad": {"axis": JOY_AXIS_TRIGGER_LEFT, "sign": 1}},
	{"id": &"heli_turn_left", "label": "Turn left", "group": GROUP_HELI, "keys": {"key": KEY_A}, "pad": {"button": JOY_BUTTON_X}},
	{"id": &"heli_turn_right", "label": "Turn right", "group": GROUP_HELI, "keys": {"key": KEY_D}, "pad": {"button": JOY_BUTTON_B}},
	{"id": &"heli_tilt_forward", "label": "Tilt forward", "group": GROUP_HELI, "keys": {"key": KEY_UP}, "pad": {"axis": JOY_AXIS_LEFT_Y, "sign": -1}},
	{"id": &"heli_tilt_back", "label": "Tilt back", "group": GROUP_HELI, "keys": {"key": KEY_DOWN}, "pad": {"axis": JOY_AXIS_LEFT_Y, "sign": 1}},
	{"id": &"heli_tilt_left", "label": "Tilt left", "group": GROUP_HELI, "keys": {"key": KEY_LEFT}, "pad": {"axis": JOY_AXIS_LEFT_X, "sign": -1}},
	{"id": &"heli_tilt_right", "label": "Tilt right", "group": GROUP_HELI, "keys": {"key": KEY_RIGHT}, "pad": {"axis": JOY_AXIS_LEFT_X, "sign": 1}},
	# --- Any vehicle ---------------------------------------------------------------
	{"id": &"look_behind", "label": "Look behind", "group": GROUP_ALL, "keys": {"key": KEY_C}, "pad": {"button": JOY_BUTTON_RIGHT_STICK}},
	{"id": &"recover", "label": "Back on the road", "group": GROUP_ALL, "keys": {"key": KEY_R}, "pad": {"button": JOY_BUTTON_DPAD_DOWN}},
	{"id": &"repair", "label": "Repair", "group": GROUP_ALL, "keys": {"key": KEY_T}, "pad": {"button": JOY_BUTTON_DPAD_UP}},
	# --- On foot -------------------------------------------------------------------
	{"id": &"walk_forward", "label": "Forwards", "group": GROUP_FOOT, "keys": {"key": KEY_W}, "pad": {"axis": JOY_AXIS_LEFT_Y, "sign": -1}},
	{"id": &"walk_back", "label": "Backwards", "group": GROUP_FOOT, "keys": {"key": KEY_S}, "pad": {"axis": JOY_AXIS_LEFT_Y, "sign": 1}},
	{"id": &"walk_left", "label": "Left", "group": GROUP_FOOT, "keys": {"key": KEY_A}, "pad": {"axis": JOY_AXIS_LEFT_X, "sign": -1}},
	{"id": &"walk_right", "label": "Right", "group": GROUP_FOOT, "keys": {"key": KEY_D}, "pad": {"axis": JOY_AXIS_LEFT_X, "sign": 1}},
	{"id": &"sprint", "label": "Sprint", "group": GROUP_FOOT, "keys": {"key": KEY_SHIFT}, "pad": {"button": JOY_BUTTON_A}},
	{"id": &"walk_slowly", "label": "Walk", "group": GROUP_FOOT, "keys": {"key": KEY_CTRL}, "pad": {}},
	{"id": &"jump", "label": "Jump", "group": GROUP_FOOT, "keys": {"key": KEY_SPACE}, "pad": {"button": JOY_BUTTON_X}},
	{"id": &"aim", "label": "Aim", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_RIGHT}, "pad": {"axis": JOY_AXIS_TRIGGER_LEFT, "sign": 1}},
	{"id": &"fire", "label": "Fire", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_LEFT}, "pad": {"axis": JOY_AXIS_TRIGGER_RIGHT, "sign": 1}},
	{"id": &"reload", "label": "Reload", "group": GROUP_FOOT, "keys": {"key": KEY_R}, "pad": {"button": JOY_BUTTON_B}},
	{"id": &"next_weapon", "label": "Next weapon", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_WHEEL_DOWN}, "pad": {"button": JOY_BUTTON_DPAD_RIGHT}},
	{"id": &"previous_weapon", "label": "Previous weapon", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_WHEEL_UP}, "pad": {"button": JOY_BUTTON_DPAD_LEFT}},
	{"id": &"weapon_1", "label": "Pistol", "group": GROUP_FOOT, "keys": {"key": KEY_1}, "pad": {}},
	{"id": &"weapon_2", "label": "Rifle", "group": GROUP_FOOT, "keys": {"key": KEY_2}, "pad": {}},
	{"id": &"weapon_3", "label": "Shotgun", "group": GROUP_FOOT, "keys": {"key": KEY_3}, "pad": {}},
	{"id": &"holster", "label": "Put the weapon away", "group": GROUP_FOOT, "keys": {"key": KEY_H}, "pad": {"button": JOY_BUTTON_DPAD_DOWN}},
	# --- Everywhere ----------------------------------------------------------------
	{"id": &"look_left", "label": "Look left", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_X, "sign": -1}},
	{"id": &"look_right", "label": "Look right", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_X, "sign": 1}},
	{"id": &"look_up", "label": "Look up", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_Y, "sign": -1}},
	{"id": &"look_down", "label": "Look down", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_Y, "sign": 1}},
	{"id": &"swap_vehicle", "label": "Get in or out", "group": GROUP_EVERYWHERE, "keys": {"key": KEY_F}, "pad": {"button": JOY_BUTTON_Y}},
	{"id": &"pause", "label": "Pause", "group": GROUP_EVERYWHERE, "keys": {"key": KEY_ESCAPE}, "pad": {"button": JOY_BUTTON_START}},
	{"id": &"debug_panel", "label": "Handling panel", "group": GROUP_EVERYWHERE, "keys": {"key": KEY_F1}, "pad": {"button": JOY_BUTTON_BACK}},
]

const STICK_DEADZONE := 0.18
const TRIGGER_DEADZONE := 0.04

## The device the player touched last, and which button names suit their controller.
var device: StringName = DEVICE_KEYS
var pad_style: StringName = STYLE_XBOX
## Mouse movement since the camera last took it, in pixels.
var mouse_look: Vector2 = Vector2.ZERO
## Mouse pixels per full helicopter tilt.
var mouse_tilt_range: float = 220.0
var mouse_tilt: Vector2 = Vector2.ZERO

var _bindings: Dictionary = {}
var _index: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for action: Dictionary in ACTIONS:
		_index[action["id"]] = action
	reset_to_defaults(false)
	_load()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_detect_pad_style()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) > 0.5):
		_set_device(DEVICE_PAD)
	elif event is InputEventKey or event is InputEventMouseButton:
		_set_device(DEVICE_KEYS)
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var motion: InputEventMouseMotion = event
		mouse_look += motion.screen_relative
		mouse_tilt = (mouse_tilt + motion.screen_relative / mouse_tilt_range).limit_length(1.0)


# --- Reading controls ----------------------------------------------------------------

## Fills in what the driver of a car or motorbike is asking for.
func read_driving(controls: Controls) -> void:
	controls.throttle = Input.get_action_strength(&"accelerate")
	controls.brake = Input.get_action_strength(&"brake")
	controls.steer = Input.get_action_strength(&"steer_right") - Input.get_action_strength(&"steer_left")
	controls.steer_is_digital = device == DEVICE_KEYS
	controls.handbrake = Input.get_action_strength(&"handbrake")
	controls.horn = Input.is_action_pressed(&"horn")
	controls.lean = Input.get_action_strength(&"lean_forward") - Input.get_action_strength(&"lean_back")


## Fills in what the pilot of the helicopter is asking for.
func read_flying(controls: Controls) -> void:
	controls.collective = Input.get_action_strength(&"heli_climb") - Input.get_action_strength(&"heli_descend")
	controls.yaw = Input.get_action_strength(&"heli_turn_right") - Input.get_action_strength(&"heli_turn_left")
	var tilt: Vector2 = Vector2(
		Input.get_action_strength(&"heli_tilt_right") - Input.get_action_strength(&"heli_tilt_left"),
		Input.get_action_strength(&"heli_tilt_forward") - Input.get_action_strength(&"heli_tilt_back"))
	if device == DEVICE_KEYS and tilt.is_zero_approx():
		# The mouse holds a tilt like a stick: move it to lean, and it stays there.
		tilt = Vector2(mouse_tilt.x, -mouse_tilt.y)
	controls.tilt = tilt.limit_length(1.0)


## Fills in what someone on foot is asking for. `mouse_buttons` false leaves out anything
## bound to the mouse, for while the pointer is free and a click belongs to a panel.
func read_walking(controls: FootControls, mouse_buttons: bool = true) -> void:
	controls.move = Vector2(
		Input.get_action_strength(&"walk_right") - Input.get_action_strength(&"walk_left"),
		Input.get_action_strength(&"walk_forward") - Input.get_action_strength(&"walk_back")).limit_length(1.0)
	controls.sprint = _held(&"sprint", mouse_buttons)
	controls.walk = _held(&"walk_slowly", mouse_buttons)
	controls.jump = _held(&"jump", mouse_buttons)
	controls.aim = _held(&"aim", mouse_buttons)
	controls.fire = _held(&"fire", mouse_buttons)


## True while `action` is held. With `mouse_buttons` false, a mouse button does not count.
func _held(action: StringName, mouse_buttons: bool) -> bool:
	if not Input.is_action_pressed(action):
		return false
	if mouse_buttons:
		return true
	var binding: Dictionary = (_bindings.get(action, {}) as Dictionary).get(DEVICE_KEYS, {})
	if not binding.has("mouse"):
		return true
	# Held on the mouse, unless the controller is holding it as well.
	return not Input.is_mouse_button_pressed(int(binding["mouse"]) as MouseButton)


## Camera look from the right stick, -1..1 on each axis (x right, y down).
func look_stick() -> Vector2:
	return Vector2(
		Input.get_action_strength(&"look_right") - Input.get_action_strength(&"look_left"),
		Input.get_action_strength(&"look_down") - Input.get_action_strength(&"look_up"))


## Mouse movement since the last call, in pixels.
func take_mouse_look() -> Vector2:
	var taken: Vector2 = mouse_look
	mouse_look = Vector2.ZERO
	return taken


func centre_mouse_tilt() -> void:
	mouse_tilt = Vector2.ZERO


# --- Showing bindings ------------------------------------------------------------------

## The name of whatever is bound to an action on the device in use, e.g. "W" or "R2".
func prompt(action: StringName) -> String:
	return binding_text(action, device)


func binding_text(action: StringName, slot: StringName) -> String:
	var binding: Dictionary = (_bindings.get(action, {}) as Dictionary).get(slot, {})
	if binding.is_empty():
		return "Mouse" if slot == DEVICE_KEYS and is_mouse_look(action) else "-"
	if binding.has("key"):
		return OS.get_keycode_string(DisplayServer.keyboard_get_label_from_physical(int(binding["key"]))) if not DisplayServer.get_name() == "headless" else OS.get_keycode_string(int(binding["key"]))
	if binding.has("mouse"):
		return _mouse_button_name(int(binding["mouse"]))
	if binding.has("button"):
		return _pad_button_name(int(binding["button"]))
	if binding.has("axis"):
		return _pad_axis_name(int(binding["axis"]), int(binding.get("sign", 1)))
	return "-"


func actions_in(group: String) -> Array:
	var out: Array = []
	for action: Dictionary in ACTIONS:
		if action["group"] == group:
			out.append(action)
	return out


func groups() -> Array:
	return [GROUP_DRIVE, GROUP_FOOT, GROUP_BIKE, GROUP_HELI, GROUP_ALL, GROUP_EVERYWHERE]


## Looking around is done with the mouse itself, which is not a key and cannot be changed.
func is_mouse_look(action: StringName) -> bool:
	return action in [&"look_left", &"look_right", &"look_up", &"look_down"]


# --- Changing bindings -----------------------------------------------------------------

## Turns a raw input event into a binding for `slot`, or {} if it does not suit that slot.
func binding_from_event(event: InputEvent, slot: StringName) -> Dictionary:
	if slot == DEVICE_KEYS:
		if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo:
			return {"key": int((event as InputEventKey).physical_keycode)}
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
			return {"mouse": int((event as InputEventMouseButton).button_index)}
	else:
		if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed:
			return {"button": int((event as InputEventJoypadButton).button_index)}
		if event is InputEventJoypadMotion and absf((event as InputEventJoypadMotion).axis_value) > 0.6:
			var motion: InputEventJoypadMotion = event
			return {"axis": int(motion.axis), "sign": 1 if motion.axis_value > 0.0 else -1}
	return {}


## Binds `action` on `slot`. Anything that is in use at the same time and already used
## that input is left unbound; its id is returned so the screen can say so.
func rebind(action: StringName, slot: StringName, binding: Dictionary) -> StringName:
	var displaced: StringName = &""
	var group: String = _index[action]["group"]
	for other: Dictionary in ACTIONS:
		var other_id: StringName = other["id"]
		if other_id == action:
			continue
		if _groups_clash(group, other["group"]) and _same((_bindings[other_id] as Dictionary).get(slot, {}), binding):
			(_bindings[other_id] as Dictionary)[slot] = {}
			_apply(other_id)
			displaced = other_id
	(_bindings[action] as Dictionary)[slot] = binding
	_apply(action)
	_save()
	bindings_changed.emit()
	return displaced


## True when actions in these two groups can be wanted at the same moment.
func _groups_clash(a: String, b: String) -> bool:
	if a == b or a == GROUP_EVERYWHERE or b == GROUP_EVERYWHERE:
		return true
	# On foot shares nothing with any vehicle.
	if a == GROUP_FOOT or b == GROUP_FOOT:
		return false
	if a == GROUP_ALL or b == GROUP_ALL:
		return true
	# The bike shares the car's controls, so those two groups clash with each other too.
	return a in [GROUP_DRIVE, GROUP_BIKE] and b in [GROUP_DRIVE, GROUP_BIKE]


func reset_to_defaults(save: bool = true) -> void:
	for action: Dictionary in ACTIONS:
		_bindings[action["id"]] = {
			DEVICE_KEYS: (action["keys"] as Dictionary).duplicate(),
			DEVICE_PAD: (action["pad"] as Dictionary).duplicate(),
		}
		_apply(action["id"])
	if save:
		if FileAccess.file_exists(BINDINGS_PATH):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(BINDINGS_PATH))
		bindings_changed.emit()


func label_of(action: StringName) -> String:
	return str((_index.get(action, {}) as Dictionary).get("label", String(action)))


# --- Internals ---------------------------------------------------------------------------

func _apply(action: StringName) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, TRIGGER_DEADZONE)
	InputMap.action_erase_events(action)
	var entry: Dictionary = _bindings[action]
	var deadzone: float = TRIGGER_DEADZONE
	for slot: StringName in [DEVICE_KEYS, DEVICE_PAD]:
		var binding: Dictionary = entry.get(slot, {})
		var event: InputEvent = _event_from(binding)
		if event != null:
			InputMap.action_add_event(action, event)
		if binding.has("axis") and int(binding["axis"]) < JOY_AXIS_TRIGGER_LEFT:
			deadzone = STICK_DEADZONE
	InputMap.action_set_deadzone(action, deadzone)


func _event_from(binding: Dictionary) -> InputEvent:
	if binding.has("key"):
		var key: InputEventKey = InputEventKey.new()
		key.physical_keycode = int(binding["key"]) as Key
		return key
	if binding.has("mouse"):
		var mouse: InputEventMouseButton = InputEventMouseButton.new()
		mouse.button_index = int(binding["mouse"]) as MouseButton
		return mouse
	if binding.has("button"):
		var button: InputEventJoypadButton = InputEventJoypadButton.new()
		button.button_index = int(binding["button"]) as JoyButton
		button.device = -1
		return button
	if binding.has("axis"):
		var motion: InputEventJoypadMotion = InputEventJoypadMotion.new()
		motion.axis = int(binding["axis"]) as JoyAxis
		motion.axis_value = float(binding.get("sign", 1))
		motion.device = -1
		return motion
	return null


func _same(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	for key: String in ["key", "mouse", "button"]:
		if a.has(key) or b.has(key):
			return a.has(key) and b.has(key) and int(a[key]) == int(b[key])
	if a.has("axis") and b.has("axis"):
		return int(a["axis"]) == int(b["axis"]) and int(a.get("sign", 1)) == int(b.get("sign", 1))
	return false


func _save() -> void:
	var out: Dictionary = {}
	for action: StringName in _bindings.keys():
		var entry: Dictionary = _bindings[action]
		out[String(action)] = {"keys": entry[DEVICE_KEYS], "pad": entry[DEVICE_PAD]}
	var file: FileAccess = FileAccess.open(BINDINGS_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(out, "\t") + "\n")
		file.close()


func _load() -> void:
	if not FileAccess.file_exists(BINDINGS_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(BINDINGS_PATH))
	if not parsed is Dictionary:
		return
	for name: String in (parsed as Dictionary).keys():
		var action: StringName = StringName(name)
		if not _bindings.has(action):
			continue
		var saved: Variant = parsed[name]
		if not saved is Dictionary:
			continue
		for pair: Array in [["keys", DEVICE_KEYS], ["pad", DEVICE_PAD]]:
			var raw: Variant = (saved as Dictionary).get(pair[0], null)
			if raw is Dictionary:
				var clean: Dictionary = {}
				for key: String in (raw as Dictionary).keys():
					clean[key] = int((raw as Dictionary)[key])
				(_bindings[action] as Dictionary)[pair[1]] = clean
		_apply(action)


func _set_device(new_device: StringName) -> void:
	if new_device == device:
		return
	device = new_device
	if device == DEVICE_PAD:
		_detect_pad_style()
	device_changed.emit(device, pad_style)


func _on_joy_connection_changed(_device_id: int, _connected: bool) -> void:
	_detect_pad_style()
	device_changed.emit(device, pad_style)


func _detect_pad_style() -> void:
	pad_style = STYLE_XBOX
	for id: int in Input.get_connected_joypads():
		var joy_name: String = Input.get_joy_name(id).to_lower()
		for hint: String in ["dualsense", "dualshock", "ps5", "ps4", "ps3", "playstation", "sony", "wireless controller"]:
			if joy_name.contains(hint):
				pad_style = STYLE_PLAYSTATION
				return


func _pad_button_name(button: int) -> String:
	var playstation: bool = pad_style == STYLE_PLAYSTATION
	match button:
		JOY_BUTTON_A: return "Cross" if playstation else "A"
		JOY_BUTTON_B: return "Circle" if playstation else "B"
		JOY_BUTTON_X: return "Square" if playstation else "X"
		JOY_BUTTON_Y: return "Triangle" if playstation else "Y"
		JOY_BUTTON_BACK: return "Create" if playstation else "View"
		JOY_BUTTON_GUIDE: return "PS" if playstation else "Guide"
		JOY_BUTTON_START: return "Options" if playstation else "Menu"
		JOY_BUTTON_LEFT_STICK: return "L3" if playstation else "LS click"
		JOY_BUTTON_RIGHT_STICK: return "R3" if playstation else "RS click"
		JOY_BUTTON_LEFT_SHOULDER: return "L1" if playstation else "LB"
		JOY_BUTTON_RIGHT_SHOULDER: return "R1" if playstation else "RB"
		JOY_BUTTON_DPAD_UP: return "D-pad up"
		JOY_BUTTON_DPAD_DOWN: return "D-pad down"
		JOY_BUTTON_DPAD_LEFT: return "D-pad left"
		JOY_BUTTON_DPAD_RIGHT: return "D-pad right"
		JOY_BUTTON_TOUCHPAD: return "Touchpad"
	return "Button %d" % button


func _pad_axis_name(axis: int, direction: int) -> String:
	var playstation: bool = pad_style == STYLE_PLAYSTATION
	match axis:
		JOY_AXIS_TRIGGER_LEFT: return "L2" if playstation else "LT"
		JOY_AXIS_TRIGGER_RIGHT: return "R2" if playstation else "RT"
		JOY_AXIS_LEFT_X: return "Left stick " + ("right" if direction > 0 else "left")
		JOY_AXIS_LEFT_Y: return "Left stick " + ("down" if direction > 0 else "up")
		JOY_AXIS_RIGHT_X: return "Right stick " + ("right" if direction > 0 else "left")
		JOY_AXIS_RIGHT_Y: return "Right stick " + ("down" if direction > 0 else "up")
	return "Axis %d" % axis


func _mouse_button_name(button: int) -> String:
	match button:
		MOUSE_BUTTON_LEFT: return "Left click"
		MOUSE_BUTTON_RIGHT: return "Right click"
		MOUSE_BUTTON_MIDDLE: return "Middle click"
		MOUSE_BUTTON_WHEEL_UP: return "Wheel up"
		MOUSE_BUTTON_WHEEL_DOWN: return "Wheel down"
		MOUSE_BUTTON_XBUTTON1: return "Side button 1"
		MOUSE_BUTTON_XBUTTON2: return "Side button 2"
	return "Mouse %d" % button
