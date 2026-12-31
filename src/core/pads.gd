extends RefCounted
## What kind of controller is plugged in, and what is printed on its buttons.
##
## Godot reads controllers through SDL, which lays every one it recognises out the same way
## by position: button 0 is the bottom face button whatever is printed on it. So one set of
## bindings fits a DualSense, an Xbox pad and a Switch pad alike, and only the names differ.
## This works the names out from what the controller says it is. Nothing here touches a
## device: it is given the name and the USB ids, so it can be checked with no controller.

const PadIds := preload("res://src/core/pad_ids.gd")

## PlayStation 3: DualShock 3 and Sixaxis.
const PS3 := &"ps3"
## PlayStation 4: DualShock 4.
const PS4 := &"ps4"
## PlayStation 5: DualSense and DualSense Edge.
const PS5 := &"ps5"
const XBOX_360 := &"xbox360"
## Xbox One and Xbox Series.
const XBOX := &"xbox"
## Nintendo's Switch controllers and the ones laid out like them.
const SWITCH := &"switch"
## Recognised, but none of the above: named the way a plain PC pad is.
const GENERIC := &"generic"
## Not recognised: its buttons are numbered, and the player sets them by pressing them.
const UNKNOWN := &"unknown"

const VENDOR_SONY := 0x054C
const VENDOR_MICROSOFT := 0x045E
const VENDOR_NINTENDO := 0x057E

## Who makes each console's own controllers, what one of theirs is called, and what
## another maker's controller built for that console is said to be laid out like.
const MAKER: Dictionary = {
	PS3: VENDOR_SONY, PS4: VENDOR_SONY, PS5: VENDOR_SONY,
	XBOX_360: VENDOR_MICROSOFT, XBOX: VENDOR_MICROSOFT, SWITCH: VENDOR_NINTENDO,
}
const OWN_TITLE: Dictionary = {
	PS3: "DualShock 3 (PlayStation 3)", PS4: "DualShock 4 (PlayStation 4)", PS5: "DualSense (PlayStation 5)",
	XBOX_360: "Xbox 360 controller", XBOX: "Xbox controller",
}
const LAYOUT_TITLE: Dictionary = {
	PS3: "PlayStation 3", PS4: "PlayStation 4", PS5: "PlayStation 5",
	XBOX_360: "Xbox 360", XBOX: "Xbox", SWITCH: "Nintendo",
}

## What a name gives away, most telling first. It is gone by when the USB ids are not in
## the table (`pad_ids.gd`), and on a system that does not pass ids on.
const NAME_HINTS: Array = [
	["dualsense", PS5], ["ps5", PS5], ["playstation 5", PS5],
	["dualshock 4", PS4], ["dualshock4", PS4], ["ps4", PS4], ["playstation 4", PS4],
	["dualshock 3", PS3], ["dualshock3", PS3], ["ps3", PS3], ["playstation(r)3", PS3], ["playstation 3", PS3], ["sixaxis", PS3],
	# The first two PlayStations' pads reach a computer through an adaptor. Their buttons
	# carry the same names as the DualShock 3's, less the PS button.
	["dualshock 2", PS3], ["dualshock2", PS3], ["ps2", PS3], ["playstation 2", PS3], ["psx", PS3], ["ps1", PS3],
	["xbox 360", XBOX_360], ["xbox360", XBOX_360], ["x-box 360", XBOX_360], ["x360", XBOX_360],
	["xbox", XBOX], ["x-box", XBOX], ["xinput", XBOX],
	["joy-con", SWITCH], ["joycon", SWITCH], ["switch", SWITCH], ["nintendo", SWITCH], ["pro controller", SWITCH],
	["playstation", PS4], ["sony", PS4],
]
## All a DualShock 4 calls itself when the system does not rename it.
const BARE_DUALSHOCK_4 := "wireless controller"

const FACE: Dictionary = {
	PS3: ["Cross", "Circle", "Square", "Triangle"],
	XBOX: ["A", "B", "X", "Y"],
	# Laid out the other way round: the bottom button is B and the left one is Y.
	SWITCH: ["B", "A", "Y", "X"],
}

## Names of the buttons that differ between families: back, guide, start, the stick
## clicks, the shoulders, the extra button and the two triggers.
const NAMES: Dictionary = {
	PS3: ["Select", "PS", "Start", "L3", "R3", "L1", "R1", "", "L2", "R2"],
	PS4: ["Share", "PS", "Options", "L3", "R3", "L1", "R1", "", "L2", "R2"],
	PS5: ["Create", "PS", "Options", "L3", "R3", "L1", "R1", "Mute", "L2", "R2"],
	XBOX_360: ["Back", "Guide", "Start", "LS click", "RS click", "LB", "RB", "", "LT", "RT"],
	XBOX: ["View", "Xbox", "Menu", "LS click", "RS click", "LB", "RB", "Share", "LT", "RT"],
	SWITCH: ["Minus", "Home", "Plus", "Left stick click", "Right stick click", "L", "R", "Capture", "ZL", "ZR"],
	GENERIC: ["Back", "Guide", "Start", "LS click", "RS click", "LB", "RB", "", "LT", "RT"],
}


## Which family a controller belongs to. `joy_name` is the name Godot gives it, `raw_name`
## the one the system gave, the ids are its USB ids (0 if not known) and `known` is whether
## Godot recognised it at all.
static func family(joy_name: String, raw_name: String, vendor: int, product: int, known: bool) -> StringName:
	if not known:
		return UNKNOWN
	# By its numbers first: they do not change with the system or the language.
	var by_ids: Variant = PadIds.FAMILY.get(vendor << 16 | product) if vendor > 0 else null
	if by_ids != null:
		return by_ids
	var text: String = ("%s %s" % [joy_name, raw_name]).to_lower()
	for hint: Array in NAME_HINTS:
		if text.contains(str(hint[0])):
			return hint[1]
	if joy_name.to_lower().strip_edges() == BARE_DUALSHOCK_4 or raw_name.to_lower().strip_edges() == BARE_DUALSHOCK_4:
		return PS4
	match vendor:
		VENDOR_SONY:
			# One of Sony's that came out after this was written: the newest names fit best.
			return PS5
		VENDOR_MICROSOFT:
			return XBOX
		VENDOR_NINTENDO:
			return SWITCH
	return GENERIC


## What to call the controller on the controls page. One made by the console's own maker
## goes by its proper name; another maker's goes by its own name and the layout it follows.
static func title(of_family: StringName, joy_name: String, vendor: int = 0) -> String:
	var named: String = joy_name.strip_edges()
	if not LAYOUT_TITLE.has(of_family):
		return named if not named.is_empty() else "Controller"
	if OWN_TITLE.has(of_family) and (vendor == 0 or vendor == int(MAKER[of_family])):
		if of_family == PS5 and named.to_lower().contains("edge"):
			return "DualSense Edge (PlayStation 5)"
		return OWN_TITLE[of_family]
	if named.is_empty():
		return "%s-layout controller" % LAYOUT_TITLE[of_family]
	return "%s (%s layout)" % [named, LAYOUT_TITLE[of_family]]


## True for the PlayStation families.
static func is_playstation(of_family: StringName) -> bool:
	return of_family in [PS3, PS4, PS5]


static func button_name(of_family: StringName, button: int) -> String:
	if of_family == UNKNOWN:
		return "Button %d" % button
	var names: Array = NAMES.get(of_family, NAMES[GENERIC])
	match button:
		JOY_BUTTON_A, JOY_BUTTON_B, JOY_BUTTON_X, JOY_BUTTON_Y:
			var face: Array = FACE[PS3] if is_playstation(of_family) else FACE.get(of_family, FACE[XBOX])
			return face[button - JOY_BUTTON_A]
		JOY_BUTTON_BACK:
			return names[0]
		JOY_BUTTON_GUIDE:
			return names[1]
		JOY_BUTTON_START:
			return names[2]
		JOY_BUTTON_LEFT_STICK:
			return names[3]
		JOY_BUTTON_RIGHT_STICK:
			return names[4]
		JOY_BUTTON_LEFT_SHOULDER:
			return names[5]
		JOY_BUTTON_RIGHT_SHOULDER:
			return names[6]
		JOY_BUTTON_DPAD_UP:
			return "D-pad up"
		JOY_BUTTON_DPAD_DOWN:
			return "D-pad down"
		JOY_BUTTON_DPAD_LEFT:
			return "D-pad left"
		JOY_BUTTON_DPAD_RIGHT:
			return "D-pad right"
		JOY_BUTTON_MISC1:
			if not str(names[7]).is_empty():
				return names[7]
		JOY_BUTTON_PADDLE1, JOY_BUTTON_PADDLE2, JOY_BUTTON_PADDLE3, JOY_BUTTON_PADDLE4:
			return "Paddle %d" % (button - JOY_BUTTON_PADDLE1 + 1)
		JOY_BUTTON_TOUCHPAD:
			return "Touchpad"
	return "Button %d" % button


## The name of one direction of a stick or of a trigger. `direction` is 1 or -1.
static func axis_name(of_family: StringName, axis: int, direction: int) -> String:
	if of_family == UNKNOWN:
		return "Axis %d %s" % [axis, "+" if direction > 0 else "-"]
	var names: Array = NAMES.get(of_family, NAMES[GENERIC])
	match axis:
		JOY_AXIS_TRIGGER_LEFT:
			return names[8]
		JOY_AXIS_TRIGGER_RIGHT:
			return names[9]
		JOY_AXIS_LEFT_X:
			return "Left stick " + ("right" if direction > 0 else "left")
		JOY_AXIS_LEFT_Y:
			return "Left stick " + ("down" if direction > 0 else "up")
		JOY_AXIS_RIGHT_X:
			return "Right stick " + ("right" if direction > 0 else "left")
		JOY_AXIS_RIGHT_Y:
			return "Right stick " + ("down" if direction > 0 else "up")
	return "Axis %d %s" % [axis, "+" if direction > 0 else "-"]
