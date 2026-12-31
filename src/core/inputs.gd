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
##
## Any controller the system recognises works with the same bindings, because they are by
## where a button is and not by what is printed on it (see `pads.gd`). Several can be
## plugged in at once: all of them are listened to, and the names on screen are those of
## the one touched last.
##
## Anything else with buttons and axes (an old pad, a wheel, a flight stick) has numbers
## where a recognised controller has a layout, so nothing it does is guessed at: it does
## nothing until a control is set from it by pressing, on the controls page. Those bindings
## are a third set of their own, read here and not by the engine, and an axis that rests
## at one end of its travel, as a trigger or a pedal does, is read from that end.

const Controls := preload("res://src/vehicles/vehicle_controls.gd")
const FootControls := preload("res://src/foot/foot_controls.gd")
const Pads := preload("res://src/core/pads.gd")

## The player went from keys to a controller or back, or picked up a different controller.
signal device_changed(device: StringName, pad_family: StringName)
signal bindings_changed
## A controller was plugged in (true) or taken away (false). `in_use` says it was the one
## being played with, which matters when it goes; `known` that the system has a layout for it.
signal pad_changed(title: String, connected: bool, in_use: bool, known: bool)

const BINDINGS_PATH := "user://bindings.json"

const GROUP_ALL := "Any vehicle"
const GROUP_DRIVE := "Car and motorbike"
const GROUP_BIKE := "Motorbike"
const GROUP_HELI := "Helicopter"
const GROUP_FOOT := "On foot"
const GROUP_EVERYWHERE := "Everywhere"

const DEVICE_KEYS := &"keys"
const DEVICE_PAD := &"pad"
## The set of bindings for a controller the system does not recognise. `device` is never
## this: it says keys or controller, and `pad_slot` says which set a controller uses.
const DEVICE_RAW := &"raw"

## The controller layouts on offer. Standard is what a new copy of the game starts with.
const LAYOUT_STANDARD := &"standard"
const LAYOUT_CLASSIC := &"classic"
const LAYOUT_LEFT_HANDED := &"left_handed"
const LAYOUTS: Array = [[LAYOUT_STANDARD, "Standard"], [LAYOUT_CLASSIC, "Classic"], [LAYOUT_LEFT_HANDED, "Left-handed"]]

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
	{"id": &"sprint", "label": "Sprint", "group": GROUP_FOOT, "keys": {"key": KEY_SHIFT}, "pad": {"button": JOY_BUTTON_LEFT_STICK}},
	{"id": &"walk_slowly", "label": "Walk", "group": GROUP_FOOT, "keys": {"key": KEY_CTRL}, "pad": {}},
	{"id": &"jump", "label": "Jump", "group": GROUP_FOOT, "keys": {"key": KEY_SPACE}, "pad": {"button": JOY_BUTTON_A}},
	{"id": &"aim", "label": "Aim", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_RIGHT}, "pad": {"axis": JOY_AXIS_TRIGGER_LEFT, "sign": 1}},
	{"id": &"fire", "label": "Fire", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_LEFT}, "pad": {"axis": JOY_AXIS_TRIGGER_RIGHT, "sign": 1}},
	{"id": &"reload", "label": "Reload", "group": GROUP_FOOT, "keys": {"key": KEY_R}, "pad": {"button": JOY_BUTTON_B}},
	{"id": &"weapon_select", "label": "Weapons: hold to choose, tap to put away", "group": GROUP_FOOT, "keys": {"key": KEY_TAB}, "pad": {"button": JOY_BUTTON_LEFT_SHOULDER}},
	{"id": &"next_weapon", "label": "Next weapon", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_WHEEL_DOWN}, "pad": {"button": JOY_BUTTON_DPAD_RIGHT}},
	{"id": &"previous_weapon", "label": "Previous weapon", "group": GROUP_FOOT, "keys": {"mouse": MOUSE_BUTTON_WHEEL_UP}, "pad": {"button": JOY_BUTTON_DPAD_LEFT}},
	{"id": &"weapon_1", "label": "Pistol", "group": GROUP_FOOT, "keys": {"key": KEY_1}, "pad": {}},
	{"id": &"weapon_2", "label": "Rifle", "group": GROUP_FOOT, "keys": {"key": KEY_2}, "pad": {}},
	{"id": &"weapon_3", "label": "Shotgun", "group": GROUP_FOOT, "keys": {"key": KEY_3}, "pad": {}},
	{"id": &"holster", "label": "Put the weapon away", "group": GROUP_FOOT, "keys": {"key": KEY_H}, "pad": {}},
	# --- Everywhere ----------------------------------------------------------------
	{"id": &"look_left", "label": "Look left", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_X, "sign": -1}},
	{"id": &"look_right", "label": "Look right", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_X, "sign": 1}},
	{"id": &"look_up", "label": "Look up", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_Y, "sign": -1}},
	{"id": &"look_down", "label": "Look down", "group": GROUP_EVERYWHERE, "keys": {}, "pad": {"axis": JOY_AXIS_RIGHT_Y, "sign": 1}},
	{"id": &"swap_vehicle", "label": "Get in or out", "group": GROUP_EVERYWHERE, "keys": {"key": KEY_F}, "pad": {"button": JOY_BUTTON_Y}},
	{"id": &"pause", "label": "Pause", "group": GROUP_EVERYWHERE, "keys": {"key": KEY_ESCAPE}, "pad": {"button": JOY_BUTTON_START}},
	{"id": &"debug_panel", "label": "Handling panel", "group": GROUP_EVERYWHERE, "keys": {"key": KEY_F1}, "pad": {"button": JOY_BUTTON_BACK}},
]

## What the classic layout does differently: on foot, running is held on the bottom face
## button and jumping is on the left one.
const CLASSIC_PAD: Dictionary = {
	&"sprint": {"button": JOY_BUTTON_A},
	&"jump": {"button": JOY_BUTTON_X},
}
## What the left-handed layout swaps: the two sticks, the two triggers, the two shoulder
## buttons and the two stick clicks.
const SWAPPED_AXES: Dictionary = {
	JOY_AXIS_LEFT_X: JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_X: JOY_AXIS_LEFT_X,
	JOY_AXIS_LEFT_Y: JOY_AXIS_RIGHT_Y, JOY_AXIS_RIGHT_Y: JOY_AXIS_LEFT_Y,
	JOY_AXIS_TRIGGER_LEFT: JOY_AXIS_TRIGGER_RIGHT, JOY_AXIS_TRIGGER_RIGHT: JOY_AXIS_TRIGGER_LEFT,
}
const SWAPPED_BUTTONS: Dictionary = {
	JOY_BUTTON_LEFT_SHOULDER: JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER: JOY_BUTTON_LEFT_SHOULDER,
	JOY_BUTTON_LEFT_STICK: JOY_BUTTON_RIGHT_STICK, JOY_BUTTON_RIGHT_STICK: JOY_BUTTON_LEFT_STICK,
}
## The controller bindings the first releases started with, where they differ from today's.
## A bindings file saved then holds every binding, changed or not; knowing these, only what
## its owner changed is kept and the rest moves to the layout of today.
const FIRST_PAD: Dictionary = {
	&"sprint": {"button": JOY_BUTTON_A},
	&"jump": {"button": JOY_BUTTON_X},
	&"holster": {"button": JOY_BUTTON_DPAD_DOWN},
}
const BINDINGS_VERSION := 2

## What works the menus on a controller. Moving about them with the D-pad and the left
## stick is how the engine's menus come; choosing with the bottom button and going back
## with the right one is not, and without it a menu could be moved through but never used.
const MENU_INPUTS: Dictionary = {
	&"ui_accept": [{"button": JOY_BUTTON_A}],
	&"ui_cancel": [{"button": JOY_BUTTON_B}],
	&"ui_up": [{"button": JOY_BUTTON_DPAD_UP}, {"axis": JOY_AXIS_LEFT_Y, "sign": -1}],
	&"ui_down": [{"button": JOY_BUTTON_DPAD_DOWN}, {"axis": JOY_AXIS_LEFT_Y, "sign": 1}],
	&"ui_left": [{"button": JOY_BUTTON_DPAD_LEFT}, {"axis": JOY_AXIS_LEFT_X, "sign": -1}],
	&"ui_right": [{"button": JOY_BUTTON_DPAD_RIGHT}, {"axis": JOY_AXIS_LEFT_X, "sign": 1}],
}

const STICK_DEADZONE := 0.18
const TRIGGER_DEADZONE := 0.04
## Controls that are read by how far they are pushed, from the first of their travel. Every
## other control is either down or up.
const BY_HOW_FAR: Array[StringName] = [
	&"accelerate", &"brake", &"steer_left", &"steer_right", &"handbrake", &"lean_forward", &"lean_back",
	&"heli_climb", &"heli_descend", &"heli_turn_left", &"heli_turn_right",
	&"heli_tilt_forward", &"heli_tilt_back", &"heli_tilt_left", &"heli_tilt_right",
	&"walk_forward", &"walk_back", &"walk_left", &"walk_right",
	&"look_left", &"look_right", &"look_up", &"look_down",
]
## How far a trigger or a stick has to go before a control that is only down or up counts as
## down. A finger resting on a trigger must not bring the weapon up or fire it, and a stick
## nudged in passing must not set off what was put on it.
const TRIGGER_PRESS := 0.15
const STICK_PRESS := 0.5
## A stick click that is let go within this many ticks starts a sprint that carries on by
## itself; held longer, it is a sprint for as long as it is held.
const SPRINT_HOLD_TICKS := 42
## A sprint started by a click ends when the stick has been eased off for this many ticks,
## or this many if it was clicked standing still and nothing has been pushed since.
const SPRINT_STOP_TICKS := 18
const SPRINT_WAIT_TICKS := 120
## How far the mouse moves, in pixels, to point as far as a stick pushed right over.
const POINT_MOUSE_RANGE := 110.0
## The least push or mouse movement that counts as pointing at something.
const POINT_AT_LEAST := 0.4
## On a controller the system does not recognise, an axis first seen this near one end of
## its travel is taken to rest there.
const RESTS_AT_AN_END := 0.85
const AXIS_SLOTS := 64

## The device the player touched last.
var device: StringName = DEVICE_KEYS
## The controller touched last, or the one plugged in if none has been touched: its id
## (-1 with none), which family it is and what to call it. The family stays as it was when
## the last controller is unplugged, so the names on the controls page do not jump about.
var pad_id: int = -1
var pad_family: StringName = Pads.XBOX
var pad_title: String = ""
## False when the controller in use is one the system does not recognise.
var pad_known: bool = true
## Which controller layout the bindings started from.
var layout: StringName = LAYOUT_STANDARD
## Where bindings are kept. A check points this somewhere else so as not to touch the player's.
var bindings_path: String = BINDINGS_PATH
## True while something else has the look stick and the mouse: the weapon selector.
var pointing: bool = false: set = set_pointing
## Mouse movement since the camera last took it, in pixels.
var mouse_look: Vector2 = Vector2.ZERO
## Mouse pixels per full helicopter tilt.
var mouse_tilt_range: float = 220.0
var mouse_tilt: Vector2 = Vector2.ZERO

var _bindings: Dictionary = {}
var _index: Dictionary = {}
## Every controller plugged in, by id: what it is called, its ids, its family.
var _pads: Dictionary = {}
## Controllers described by a check instead of read from the system.
var _made_up: Dictionary = {}
## Where each axis of each unrecognised controller rests, by `device * AXIS_SLOTS + axis`.
var _rest: Dictionary = {}
## What is set from unrecognised controllers: actions by button, and [action, sign, rest] by axis.
var _raw_buttons: Dictionary = {}
var _raw_axes: Dictionary = {}
## What unrecognised controllers are holding down: [action, device, input, how far] each,
## by the three together as text.
var _fed: Dictionary = {}
## True while the engine's own bindings name each recognised controller instead of all of them.
var _by_pad: bool = false
var _point_mouse: Vector2 = Vector2.ZERO
## True from when pointing ends with the look stick still pushed over until it comes home.
var _look_waits: bool = false
var _sprint_latched: bool = false
var _sprint_click_down: bool = false
var _sprint_click_ticks: int = 0
var _sprint_idle_ticks: int = 0
var _sprint_has_moved: bool = false
var _sprint_seen_tick: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for action: Dictionary in ACTIONS:
		_index[action["id"]] = action
	reset_to_defaults(false)
	_load()
	_apply_menus()
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	for id: int in Input.get_connected_joypads():
		_pads[id] = _describe(id)
	if not _pads.is_empty():
		_follow(_first_pad())
		_reapply_if_needed()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		var button: InputEventJoypadButton = event
		if _is_unrecognised(button.device):
			_raw_button(button)
		else:
			if button.pressed:
				_touched_pad(button.device)
			_sprint_click(button)
	elif event is InputEventJoypadMotion:
		var motion: InputEventJoypadMotion = event
		if _is_unrecognised(motion.device):
			_raw_axis(motion)
		elif absf(motion.axis_value) > 0.5:
			_touched_pad(motion.device)
	elif event is InputEventKey or event is InputEventMouseButton:
		_set_device(DEVICE_KEYS)
	if event is InputEventMouseMotion:
		var motion: InputEventMouseMotion = event
		if pointing:
			_point_mouse = (_point_mouse + motion.screen_relative / POINT_MOUSE_RANGE).limit_length(1.0)
		elif Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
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
	controls.walk = _held(&"walk_slowly", mouse_buttons)
	controls.jump = _held(&"jump", mouse_buttons)
	# While the weapon selector is up, the triggers are not for the weapon in hand.
	controls.aim = _held(&"aim", mouse_buttons) and not pointing
	controls.fire = _held(&"fire", mouse_buttons) and not pointing
	var carried: bool = _sprint_carries_on(controls)
	controls.sprint = _held(&"sprint", mouse_buttons) or carried


## A sprint started by clicking a stick carries on until the stick is eased off, the weapon
## is brought up or the stick is clicked again. Called once a tick while on foot.
func _sprint_carries_on(controls: FootControls) -> bool:
	# Not asked for a moment means the player was off their feet: in the car, or paused.
	var tick: int = Engine.get_physics_frames()
	if tick - _sprint_seen_tick > 4:
		_sprint_latched = false
	_sprint_seen_tick = tick
	if _sprint_click_down:
		_sprint_click_ticks += 1
	if not _sprint_latched:
		return false
	if controls.aim or device != DEVICE_PAD:
		_sprint_latched = false
		return false
	if controls.move.length() > 0.6:
		_sprint_has_moved = true
		_sprint_idle_ticks = 0
	else:
		_sprint_idle_ticks += 1
		if _sprint_idle_ticks > (SPRINT_STOP_TICKS if _sprint_has_moved else SPRINT_WAIT_TICKS):
			_sprint_latched = false
	return _sprint_latched


## True when the controller in use sprints on a click of a stick: one click and it carries on.
func sprint_is_a_click() -> bool:
	if device != DEVICE_PAD or not pad_known:
		return false
	var binding: Dictionary = (_bindings.get(&"sprint", {}) as Dictionary).get(DEVICE_PAD, {})
	return binding.has("button") and int(binding["button"]) in [JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK]


## A press or a release of whatever sprint is bound to on the controller. Only a stick
## click carries on by itself: a thumb cannot stay pressed down on a stick it is steering with.
func _sprint_click(button: InputEventJoypadButton) -> void:
	var binding: Dictionary = (_bindings.get(&"sprint", {}) as Dictionary).get(DEVICE_PAD, {})
	if not binding.has("button") or int(binding["button"]) != int(button.button_index):
		return
	if not int(button.button_index) in [JOY_BUTTON_LEFT_STICK, JOY_BUTTON_RIGHT_STICK]:
		return
	if button.pressed:
		_sprint_latched = not _sprint_latched
		_sprint_click_down = true
		_sprint_click_ticks = 0
		_sprint_idle_ticks = 0
		_sprint_has_moved = false
	else:
		_sprint_click_down = false
		if _sprint_click_ticks > SPRINT_HOLD_TICKS:
			_sprint_latched = false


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
	if pointing:
		return Vector2.ZERO
	var stick: Vector2 = Vector2(
		Input.get_action_strength(&"look_right") - Input.get_action_strength(&"look_left"),
		Input.get_action_strength(&"look_down") - Input.get_action_strength(&"look_up"))
	if _look_waits:
		# It was pointing at a weapon a moment ago. The view stays put until it is let go.
		if stick.length() > 0.05:
			return Vector2.ZERO
		_look_waits = false
	return stick


## Mouse movement since the last call, in pixels.
func take_mouse_look() -> Vector2:
	var taken: Vector2 = mouse_look
	mouse_look = Vector2.ZERO
	return Vector2.ZERO if pointing else taken


## Hands the look stick and the mouse to whatever is being pointed at, or back to the camera.
func set_pointing(on: bool) -> void:
	if pointing and not on:
		_look_waits = true
	pointing = on
	_point_mouse = Vector2.ZERO
	mouse_look = Vector2.ZERO


## Where the player is pointing while `pointing` is on: the look stick, or else the mouse
## from where it was when pointing began. x is right and y is down; zero when neither is
## pushed far enough to mean anything.
func point() -> Vector2:
	var stick: Vector2 = Vector2(
		Input.get_action_raw_strength(&"look_right") - Input.get_action_raw_strength(&"look_left"),
		Input.get_action_raw_strength(&"look_down") - Input.get_action_raw_strength(&"look_up"))
	if stick.length() >= POINT_AT_LEAST:
		return stick.limit_length(1.0)
	return _point_mouse if _point_mouse.length() >= POINT_AT_LEAST else Vector2.ZERO


func centre_mouse_tilt() -> void:
	mouse_tilt = Vector2.ZERO


# --- Showing bindings ------------------------------------------------------------------

## The name of whatever is bound to an action on the device in use, e.g. "W" or "R2".
func prompt(action: StringName) -> String:
	return binding_text(action, DEVICE_KEYS if device == DEVICE_KEYS else pad_slot())


## Which set of controller bindings the controller in use goes by.
func pad_slot() -> StringName:
	return DEVICE_PAD if pad_known else DEVICE_RAW


## What an action is bound to in one of the three sets: a copy, empty if it has nothing.
func binding_of(action: StringName, slot: StringName) -> Dictionary:
	return ((_bindings.get(action, {}) as Dictionary).get(slot, {}) as Dictionary).duplicate()


func binding_text(action: StringName, slot: StringName) -> String:
	var binding: Dictionary = (_bindings.get(action, {}) as Dictionary).get(slot, {})
	if binding.is_empty():
		return "Mouse" if slot == DEVICE_KEYS and is_mouse_look(action) else "-"
	if binding.has("key"):
		return OS.get_keycode_string(DisplayServer.keyboard_get_label_from_physical(int(binding["key"]))) if not DisplayServer.get_name() == "headless" else OS.get_keycode_string(int(binding["key"]))
	if binding.has("mouse"):
		return _mouse_button_name(int(binding["mouse"]))
	# Numbers for a controller with no layout, and the printed names for one with.
	var names: StringName = Pads.UNKNOWN if slot == DEVICE_RAW else (Pads.XBOX if pad_family == Pads.UNKNOWN else pad_family)
	if binding.has("button"):
		return Pads.button_name(names, int(binding["button"]))
	if binding.has("axis"):
		# One that rests at an end is named for the whole axis, not for a direction.
		if int(binding.get("rest", 0)) != 0:
			return "Axis %d" % int(binding["axis"])
		return Pads.axis_name(names, int(binding["axis"]), int(binding.get("sign", 1)))
	return "-"


## What the button that chooses (`ui_accept`) or goes back (`ui_cancel`) in the menus is
## called on the controller in use.
func menu_prompt(action: StringName) -> String:
	var names: StringName = Pads.XBOX if pad_family == Pads.UNKNOWN else pad_family
	return Pads.button_name(names, int(((MENU_INPUTS[action] as Array)[0] as Dictionary)["button"]))


## One line for the controls page saying which controller is in use.
func pad_line() -> String:
	if pad_id < 0:
		return "No controller is plugged in. Plug one in at any time: it is picked up as it arrives."
	if not pad_known:
		return "Controller: %s. The system has no layout for it, so it does nothing until a control is set from it: choose one below and press the button or move the stick for it." % pad_title
	var others: int = _pads.size() - 1
	return "Controller: %s%s" % [pad_title, "" if others <= 0 else " (and %d more: the one touched last is the one shown)" % others]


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
	elif event is InputEventJoypadButton or event is InputEventJoypadMotion:
		# Each set of controller bindings is only set from the kind of controller it is for.
		if _is_unrecognised(event.device) != (slot == DEVICE_RAW):
			return {}
		if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed:
			return {"button": int((event as InputEventJoypadButton).button_index)}
		if event is InputEventJoypadMotion:
			var motion: InputEventJoypadMotion = event
			if slot == DEVICE_PAD:
				if absf(motion.axis_value) > 0.6:
					return {"axis": int(motion.axis), "sign": 1 if motion.axis_value > 0.0 else -1}
				return {}
			# Only a move away from where the axis rests counts: one that rests at an end of
			# its travel would otherwise bind itself the moment the page was opened.
			var rest: float = _rest_seen(motion)
			var moved: float = motion.axis_value - rest
			if rest != 0.0:
				if absf(moved) > 0.8:
					return {"axis": int(motion.axis), "sign": 1 if moved > 0.0 else -1, "rest": int(rest)}
			elif absf(moved) > 0.6:
				return {"axis": int(motion.axis), "sign": 1 if moved > 0.0 else -1}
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
	layout = LAYOUT_STANDARD
	for action: Dictionary in ACTIONS:
		_bindings[action["id"]] = {
			DEVICE_KEYS: (action["keys"] as Dictionary).duplicate(),
			DEVICE_PAD: default_pad(action["id"], layout),
			DEVICE_RAW: {},
		}
		_apply(action["id"])
	if save:
		if FileAccess.file_exists(bindings_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(bindings_path))
		bindings_changed.emit()


## What an action is bound to on a controller in one of the layouts.
func default_pad(action: StringName, in_layout: StringName) -> Dictionary:
	var binding: Dictionary = ((_index[action] as Dictionary)["pad"] as Dictionary).duplicate()
	match in_layout:
		LAYOUT_CLASSIC:
			if CLASSIC_PAD.has(action):
				binding = (CLASSIC_PAD[action] as Dictionary).duplicate()
		LAYOUT_LEFT_HANDED:
			if binding.has("axis") and SWAPPED_AXES.has(int(binding["axis"])):
				binding["axis"] = SWAPPED_AXES[int(binding["axis"])]
			elif binding.has("button") and SWAPPED_BUTTONS.has(int(binding["button"])):
				binding["button"] = SWAPPED_BUTTONS[int(binding["button"])]
	return binding


## Puts every controller binding to one of the layouts. Keys and mouse are left alone.
func use_layout(new_layout: StringName) -> void:
	layout = new_layout
	for action: Dictionary in ACTIONS:
		(_bindings[action["id"]] as Dictionary)[DEVICE_PAD] = default_pad(action["id"], layout)
		_apply(action["id"])
	_save()
	bindings_changed.emit()


## True while the controller bindings are exactly those of the layout they started from.
func layout_is_untouched() -> bool:
	for action: Dictionary in ACTIONS:
		var now: Dictionary = (_bindings[action["id"]] as Dictionary)[DEVICE_PAD]
		var start: Dictionary = default_pad(action["id"], layout)
		if now.is_empty() != start.is_empty() or (not now.is_empty() and not _same(now, start)):
			return false
	return true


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
		if event == null:
			continue
		if slot == DEVICE_PAD and _by_pad:
			# Something the system has no layout for is plugged in. A binding for every
			# controller would be answered by its buttons and axes too, so each recognised
			# controller is named instead.
			for id: int in _pads.keys():
				if bool((_pads[id] as Dictionary)["known"]):
					var named: InputEvent = event.duplicate()
					named.device = id
					InputMap.action_add_event(action, named)
		else:
			InputMap.action_add_event(action, event)
		if binding.has("axis"):
			deadzone = _starts_at(action, int(binding["axis"]) < JOY_AXIS_TRIGGER_LEFT)
	InputMap.action_set_deadzone(action, deadzone)
	_forget_raw(action)
	var raw: Dictionary = entry.get(DEVICE_RAW, {})
	if raw.has("button"):
		var button: int = int(raw["button"])
		if not _raw_buttons.has(button):
			_raw_buttons[button] = []
		(_raw_buttons[button] as Array).append(action)
	elif raw.has("axis"):
		var axis: int = int(raw["axis"])
		if not _raw_axes.has(axis):
			_raw_axes[axis] = []
		(_raw_axes[axis] as Array).append([action, int(raw.get("sign", 1)), float(int(raw.get("rest", 0)))])


## How far along an axis a control begins: the first of its travel for one read by how far
## it is pushed, a deliberate press for one that is only down or up. `on_stick` is false
## for a trigger.
func _starts_at(action: StringName, on_stick: bool) -> float:
	if action in BY_HOW_FAR:
		return STICK_DEADZONE if on_stick else TRIGGER_DEADZONE
	return STICK_PRESS if on_stick else TRIGGER_PRESS


func _forget_raw(action: StringName) -> void:
	for table: Dictionary in [_raw_buttons, _raw_axes]:
		for input: int in table.keys():
			var kept: Array = []
			for entry: Variant in table[input]:
				if (entry if entry is StringName else (entry as Array)[0]) != action:
					kept.append(entry)
			if kept.is_empty():
				table.erase(input)
			else:
				table[input] = kept
	_let_go_fed(func(held: Array) -> bool: return held[0] == action)


## The engine's own bindings answer to every controller until something with no layout is
## plugged in, and to each recognised one by name for as long as it stays.
func _reapply_if_needed() -> void:
	var needed: bool = false
	for id: int in _pads.keys():
		if not bool((_pads[id] as Dictionary)["known"]):
			needed = true
	if needed or _by_pad:
		_by_pad = needed
		for action: Dictionary in ACTIONS:
			_apply(action["id"])
		_apply_menus()


## Sets what works the menus on a controller. Like the game's own controls, the menus
## answer to every controller until something with no layout is plugged in, whose buttons
## and axes are only numbers, and to each recognised one by name for as long as it stays.
## What the keyboard does in the menus is left as the engine has it.
func _apply_menus() -> void:
	var ids: Array = [-1]
	if _by_pad:
		ids = _pads.keys().filter(func(id: int) -> bool: return bool((_pads[id] as Dictionary)["known"]))
	for action: StringName in MENU_INPUTS.keys():
		for event: InputEvent in InputMap.action_get_events(action):
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				InputMap.action_erase_event(action, event)
		for binding: Dictionary in MENU_INPUTS[action]:
			for id: int in ids:
				var event: InputEvent = _event_from(binding)
				event.device = id
				InputMap.action_add_event(action, event)


## Presses an action by hand, as far as `strength`, or lets it go at zero. It goes through
## the engine as an event of its own, so a key holding the same action is not disturbed and
## whatever listens for the press hears it.
func _feed(action: StringName, strength: float) -> void:
	var event: InputEventAction = InputEventAction.new()
	event.action = action
	event.pressed = strength > 0.0
	event.strength = maxf(strength, 0.0)
	Input.parse_input_event(event)


## Records how far one input of one unrecognised controller presses an action, and presses
## the action as far as the furthest of them.
func _set_fed(action: StringName, pad: int, input: int, strength: float) -> void:
	var key: String = "%s %d %d" % [action, pad, input]
	var before: float = _fed_strength(action)
	if strength > 0.0:
		_fed[key] = [action, pad, input, strength]
	else:
		_fed.erase(key)
	var after: float = _fed_strength(action)
	if not is_equal_approx(before, after):
		_feed(action, after)


func _fed_strength(action: StringName) -> float:
	var most: float = 0.0
	for held: Array in _fed.values():
		if held[0] == action:
			most = maxf(most, float(held[3]))
	return most


## Lets go of everything held by the inputs that `which` picks out of [action, device, input, how far].
func _let_go_fed(which: Callable) -> void:
	for held: Array in _fed.values():
		if which.call(held):
			_set_fed(held[0], held[1], held[2], 0.0)


func _raw_button(button: InputEventJoypadButton) -> void:
	if button.pressed:
		# A press is on purpose, which the drift of an idle lever is not.
		_touched_pad(button.device)
	for action: StringName in _raw_buttons.get(int(button.button_index), []):
		_set_fed(action, button.device, int(button.button_index), 1.0 if button.pressed else 0.0)


func _raw_axis(motion: InputEventJoypadMotion) -> void:
	var axis: int = int(motion.axis)
	_rest_seen(motion)
	for entry: Array in _raw_axes.get(axis, []):
		var along: float = float(entry[1])
		var rest: float = float(entry[2])
		var strength: float = 0.0
		# How far it has gone from where it rests, before any of that is set aside.
		var travel: float = 0.0
		if rest != 0.0:
			# From the end it rests at to the other, as a trigger or a pedal goes.
			travel = clampf((motion.axis_value - rest) * along / 2.0, 0.0, 1.0)
			strength = 0.0 if travel < _starts_at(entry[0], false) else travel
		else:
			travel = clampf(motion.axis_value * along, 0.0, 1.0)
			var start: float = _starts_at(entry[0], true)
			strength = 0.0 if travel < start else inverse_lerp(start, 1.0, travel)
		if travel > 0.5:
			_touched_pad(motion.device)
		# Axes are numbered below zero to keep clear of buttons, and each direction of a stick
		# apart from the other.
		_set_fed(entry[0], motion.device, -1 - axis * 2 - (1 if along > 0.0 else 0), strength)


## Where an axis of an unrecognised controller rests: the first place it is seen, which is
## where the system says it was before it moved, taken as an end of its travel or the middle.
func _rest_seen(motion: InputEventJoypadMotion) -> float:
	var slot: int = motion.device * AXIS_SLOTS + int(motion.axis)
	if not _rest.has(slot):
		_rest[slot] = signf(motion.axis_value) if absf(motion.axis_value) >= RESTS_AT_AN_END else 0.0
	return _rest[slot]


func _is_unrecognised(pad: int) -> bool:
	return _pads.has(pad) and not bool((_pads[pad] as Dictionary)["known"])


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
		if int(a["axis"]) != int(b["axis"]):
			return false
		# One read from the end it rests at takes up the axis in both directions.
		return int(a.get("rest", 0)) != 0 or int(b.get("rest", 0)) != 0 or int(a.get("sign", 1)) == int(b.get("sign", 1))
	return false


func _save() -> void:
	var out: Dictionary = {"_version": BINDINGS_VERSION, "_layout": String(layout)}
	for action: StringName in _bindings.keys():
		var entry: Dictionary = _bindings[action]
		out[String(action)] = {"keys": entry[DEVICE_KEYS], "pad": entry[DEVICE_PAD], "raw": entry[DEVICE_RAW]}
	var file: FileAccess = FileAccess.open(bindings_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(out, "\t") + "\n")
		file.close()


## Reads the bindings kept at `path` over a fresh set of defaults. The game does this once
## as it starts; a check does it to try a file of its own.
func load_from(path: String) -> void:
	bindings_path = path
	reset_to_defaults(false)
	_load()
	bindings_changed.emit()


func _load() -> void:
	if not FileAccess.file_exists(bindings_path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(bindings_path))
	if not parsed is Dictionary:
		return
	var file: Dictionary = parsed
	var version: int = int(file["_version"]) if file.get("_version") is float else 1
	var named: String = str(file.get("_layout", LAYOUT_STANDARD))
	for choice: Array in LAYOUTS:
		if String(choice[0]) == named:
			layout = choice[0]
	if layout != LAYOUT_STANDARD:
		for action: Dictionary in ACTIONS:
			(_bindings[action["id"]] as Dictionary)[DEVICE_PAD] = default_pad(action["id"], layout)
	# What the file says, slot by slot. Anything it does not mention keeps today's default.
	var from_file: Dictionary = {}
	for name: String in file.keys():
		var action: StringName = StringName(name)
		if not _bindings.has(action) or not file[name] is Dictionary:
			continue
		for pair: Array in [["keys", DEVICE_KEYS], ["pad", DEVICE_PAD], ["raw", DEVICE_RAW]]:
			var raw: Variant = (file[name] as Dictionary).get(pair[0], null)
			if not raw is Dictionary:
				continue
			var clean: Dictionary = {}
			for key: String in (raw as Dictionary).keys():
				if key in ["key", "mouse", "button", "axis", "sign", "rest"] and (raw as Dictionary)[key] is float:
					clean[key] = int((raw as Dictionary)[key])
			# A file from the first releases lists every binding, changed or not. Where it only
			# repeats what the game started with then, the layout of today is kept.
			if version < 2 and pair[1] == DEVICE_PAD and FIRST_PAD.has(action) and _same(clean, FIRST_PAD[action]):
				continue
			(_bindings[action] as Dictionary)[pair[1]] = clean
			from_file["%s %s" % [action, pair[1]]] = true
	# A default must not land on something the player had already put there.
	for action: Dictionary in ACTIONS:
		var id: StringName = action["id"]
		for slot: StringName in [DEVICE_KEYS, DEVICE_PAD]:
			if from_file.has("%s %s" % [id, slot]):
				continue
			var mine: Dictionary = (_bindings[id] as Dictionary)[slot]
			for other: Dictionary in ACTIONS:
				if other["id"] != id and from_file.has("%s %s" % [other["id"], slot]) and _groups_clash(action["group"], other["group"]) and _same(mine, (_bindings[other["id"]] as Dictionary)[slot]):
					(_bindings[id] as Dictionary)[slot] = {}
	for action: Dictionary in ACTIONS:
		_apply(action["id"])


# --- Which controller ---------------------------------------------------------------------------

func _set_device(new_device: StringName) -> void:
	if new_device == device:
		return
	device = new_device
	device_changed.emit(device, pad_family)


## A button or a stick of this controller was used.
func _touched_pad(id: int) -> void:
	if id != pad_id and _pads.has(id):
		_follow(id)
	_set_device(DEVICE_PAD)


## Takes a controller as the one whose names are shown.
func _follow(id: int) -> void:
	var info: Dictionary = _pads[id]
	pad_id = id
	pad_family = info["family"]
	pad_title = info["title"]
	pad_known = info["known"]
	device_changed.emit(device, pad_family)


## The controller to go by when none has been touched: the first the system recognises,
## or failing that the first of any kind.
func _first_pad() -> int:
	var ids: Array = _pads.keys()
	ids.sort()
	for id: int in ids:
		if bool((_pads[id] as Dictionary)["known"]):
			return id
	return ids[0]


## What a controller says it is. Only its name and its maker's and model's numbers are read:
## the serial number some controllers give is never asked for.
func _describe(id: int) -> Dictionary:
	var info: Dictionary = {}
	if _made_up.has(id):
		info = (_made_up[id] as Dictionary).duplicate()
	else:
		var from_system: Dictionary = Input.get_joy_info(id)
		info = {
			"name": Input.get_joy_name(id),
			"raw_name": str(from_system.get("raw_name", "")),
			"vendor": int(from_system.get("vendor_id", 0)),
			"product": int(from_system.get("product_id", 0)),
			"known": Input.is_joy_known(id),
		}
	info["family"] = Pads.family(info["name"], info["raw_name"], info["vendor"], info["product"], info["known"])
	info["title"] = Pads.title(info["family"], info["name"], info["vendor"])
	return info


func _on_joy_connection_changed(id: int, connected: bool) -> void:
	# Where its axes rest is found afresh each time a controller arrives.
	for axis: int in AXIS_SLOTS:
		_rest.erase(id * AXIS_SLOTS + axis)
	# Whatever it was holding down is let go.
	_let_go_fed(func(held: Array) -> bool: return held[1] == id)
	if connected:
		var arrived: Dictionary = _describe(id)
		_pads[id] = arrived
		_reapply_if_needed()
		# It becomes the one shown if there was none, or only one with no layout that nobody
		# is playing with.
		if pad_id < 0 or pad_id == id or (not pad_known and device != DEVICE_PAD and bool(arrived["known"])):
			_follow(id)
		pad_changed.emit(str(arrived["title"]), true, false, bool(arrived["known"]))
		return
	if not _pads.has(id):
		return
	var title: String = str((_pads[id] as Dictionary)["title"])
	var known: bool = bool((_pads[id] as Dictionary)["known"])
	_pads.erase(id)
	_reapply_if_needed()
	var was_in_use: bool = id == pad_id and device == DEVICE_PAD
	if id == pad_id:
		_sprint_latched = false
		_sprint_click_down = false
		if _pads.is_empty():
			pad_id = -1
			pad_title = ""
			pad_known = true
			device_changed.emit(device, pad_family)
		else:
			_follow(_first_pad())
	pad_changed.emit(title, false, was_in_use, known)


## For checks: describes a controller that is not there, as if the system had. Follow it
## with `Input.joy_connection_changed.emit(id, true)` to plug it in.
func pretend_pad(id: int, joy_name: String, vendor: int, product: int, known: bool = true) -> void:
	_made_up[id] = {"name": joy_name, "raw_name": joy_name, "vendor": vendor, "product": product, "known": known}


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
