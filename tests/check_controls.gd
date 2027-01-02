extends Node
## The measured tests move the body by setting what it is asked to do. This one presses the
## buttons instead. It starts the game on the proving ground and plays the on-foot part the
## way a person would, with key, mouse and controller events sent through the input layer
## and the player, so a control that reaches nothing is found here and not by the owner.
##
## It presses whatever each control is bound to, starting from the bindings a new copy of
## the game has, kept in a file of its own so the player's are never touched. No controller
## is needed: controllers of each kind are described to the input layer as the system would
## describe them, plugged in and pulled out by the same signal the system sends, and their
## buttons and sticks arrive as the events a real one makes.
##
## The last part needs the map: the game is started again in London and the pause menu's
## page of places is worked with a controller, as far as Tower Bridge.
##
##   godot --headless --path . --fixed-fps 120 res://tests/check_controls.tscn

const MAIN := preload("res://scenes/main.tscn")
const Pads := preload("res://src/core/pads.gd")
const MapData := preload("res://src/world/map_data.gd")

const KEYS := false
const PAD := true
const BINDINGS := "user://check_controls_bindings.json"

## A controller of each family, as the system names and numbers them: name, maker's id,
## model's id, recognised or not, the family it should be taken for, and what is printed
## on its bottom button, its back button, its start button, its left shoulder and its
## left trigger.
const CONTROLLERS: Array = [
	["PS5 Controller", 0x054C, 0x0CE6, true, Pads.PS5, "Cross", "Create", "Options", "L1", "L2"],
	["DualSense Edge Wireless Controller", 0x054C, 0x0DF2, true, Pads.PS5, "Cross", "Create", "Options", "L1", "L2"],
	["PS4 Controller", 0x054C, 0x09CC, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["Wireless Controller", 0x054C, 0x05C4, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["Wireless Controller", 0, 0, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["PS3 Controller", 0x054C, 0x0268, true, Pads.PS3, "Cross", "Select", "Start", "L1", "L2"],
	["Sony PLAYSTATION(R)3 Controller", 0, 0, true, Pads.PS3, "Cross", "Select", "Start", "L1", "L2"],
	["Xbox 360 Controller", 0x045E, 0x028E, true, Pads.XBOX_360, "A", "Back", "Start", "LB", "LT"],
	["Controller", 0x045E, 0x0719, true, Pads.XBOX_360, "A", "Back", "Start", "LB", "LT"],
	["Xbox One S Controller", 0x045E, 0x02EA, true, Pads.XBOX, "A", "View", "Menu", "LB", "LT"],
	["Xbox Series X Controller", 0x045E, 0x0B12, true, Pads.XBOX, "A", "View", "Menu", "LB", "LT"],
	["XInput Gamepad", 0, 0, true, Pads.XBOX, "A", "View", "Menu", "LB", "LT"],
	["Nintendo Switch Pro Controller", 0x057E, 0x2009, true, Pads.SWITCH, "B", "Minus", "Plus", "L", "ZL"],
	["8BitDo Pro 2", 0x2DC8, 0x6006, true, Pads.GENERIC, "A", "Back", "Start", "LB", "LT"],
	["Logitech Gamepad F310", 0x046D, 0xC21D, true, Pads.XBOX_360, "A", "Back", "Start", "LB", "LT"],
	["Twin USB Joystick", 0x0810, 0x0001, false, Pads.UNKNOWN, "Button 0", "Button 4", "Button 6", "Button 9", "Axis 4 +"],
	# Built by other makers for a console, and known only by their numbers.
	["HORIPAD 4 FPS Plus", 0x0F0D, 0x0066, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["Razer Raiju", 0x1532, 0x1000, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["Firestorm Dual Analog 3", 0x044F, 0xB315, true, Pads.PS3, "Cross", "Select", "Start", "L1", "L2"],
	["HORIPAD", 0x0F0D, 0x00C1, true, Pads.SWITCH, "B", "Minus", "Plus", "L", "ZL"],
	["PowerA Controller", 0x24C6, 0x543A, true, Pads.XBOX, "A", "View", "Menu", "LB", "LT"],
	# A pad from the first two PlayStations on an adaptor that says what it is for.
	["PS2 Controller Adapter", 0x0E8F, 0x0003, true, Pads.PS3, "Cross", "Select", "Start", "L1", "L2"],
	# The same numbers with no layout found for them are still not recognised.
	["HORIPAD 4 FPS Plus", 0x0F0D, 0x0066, false, Pads.UNKNOWN, "Button 0", "Button 4", "Button 6", "Button 9", "Axis 4 +"],
	# The DualSense and the DualShock 4 under each name a system gives them: the controller
	# library's own driver, Apple's, Linux's, and the bare name with the numbers to go by.
	["DualSense Wireless Controller", 0x054C, 0x0CE6, true, Pads.PS5, "Cross", "Create", "Options", "L1", "L2"],
	["DualSense Wireless Controller", 0, 0, true, Pads.PS5, "Cross", "Create", "Options", "L1", "L2"],
	["Sony Interactive Entertainment DualSense Wireless Controller", 0x054C, 0x0CE6, true, Pads.PS5, "Cross", "Create", "Options", "L1", "L2"],
	["Wireless Controller", 0x054C, 0x0CE6, true, Pads.PS5, "Cross", "Create", "Options", "L1", "L2"],
	["PS4 Controller", 0, 0, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["DUALSHOCK 4 Wireless Controller", 0, 0, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["Sony Interactive Entertainment Wireless Controller", 0x054C, 0x09CC, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
	["DUALSHOCK 4 USB Wireless Adaptor", 0x054C, 0x0BA0, true, Pads.PS4, "Cross", "Share", "Options", "L1", "L2"],
]

## What some of them are called on the controls page: name, maker's id, model's id, title.
const TITLES: Array = [
	["PS5 Controller", 0x054C, 0x0CE6, "DualSense (PlayStation 5)"],
	["DualSense Edge Wireless Controller", 0x054C, 0x0DF2, "DualSense Edge (PlayStation 5)"],
	["Wireless Controller", 0, 0, "DualShock 4 (PlayStation 4)"],
	["PS3 Controller", 0x054C, 0x0268, "DualShock 3 (PlayStation 3)"],
	["Controller", 0x045E, 0x0719, "Xbox 360 controller"],
	["Xbox Series X Controller", 0x045E, 0x0B12, "Xbox controller"],
	["Nintendo Switch Pro Controller", 0x057E, 0x2009, "Nintendo Switch Pro Controller (Nintendo layout)"],
	["HORIPAD 4 FPS Plus", 0x0F0D, 0x0066, "HORIPAD 4 FPS Plus (PlayStation 4 layout)"],
	["Logitech Gamepad F310", 0x046D, 0xC21D, "Logitech Gamepad F310 (Xbox 360 layout)"],
	["", 0x0F0D, 0x00C1, "Nintendo-layout controller"],
	["8BitDo Pro 2", 0x2DC8, 0x6006, "8BitDo Pro 2"],
	["", 0x1234, 0x5678, "Controller"],
	["PS2 Controller Adapter", 0x0E8F, 0x0003, "PS2 Controller Adapter (PlayStation 3 layout)"],
	["DualSense Wireless Controller", 0x054C, 0x0CE6, "DualSense (PlayStation 5)"],
	["PS4 Controller", 0x054C, 0x09CC, "DualShock 4 (PlayStation 4)"],
	["DUALSHOCK 4 Wireless Controller", 0, 0, "DualShock 4 (PlayStation 4)"],
]

## The two controllers played from start to finish: what each is taken for, what it is
## called, and the one button the two name differently.
const DUALSENSE: Dictionary = {"what": "a DualSense", "family": Pads.PS5, "title": "DualSense (PlayStation 5)", "back": "Create"}
const DUALSHOCK_4: Dictionary = {"what": "a DualShock 4", "family": Pads.PS4, "title": "DualShock 4 (PlayStation 4)", "back": "Share"}

var main: Node = null
var player: Node = null
var walker: CharacterBody3D = null
var arsenal: Node = null
var car: RigidBody3D = null
var selector: Node = null
var menu: Node = null
var failures: int = 0
## The controller the presses come from.
var pad_id: int = 0
## Every short message the game has put on the screen.
var said: Array[String] = []


func _ready() -> void:
	_fresh_bindings()
	Game.start_on_proving_ground = true
	Game.notice.connect(func(text: String) -> void: said.append(text))
	main = MAIN.instantiate()
	add_child(main)
	await _wait(150)
	player = main.get(&"player")
	walker = main.get(&"walker")
	arsenal = main.get(&"arsenal")
	car = main.get(&"car")
	selector = main.get(&"selector")
	menu = main.get(&"pause_menu")
	_families()
	await _keys_and_mouse()
	# Each of the two is driven and then walked, one after the other on the same game.
	await _driving(CONTROLLERS[2], DUALSHOCK_4)
	await _controller(DUALSHOCK_4)
	await _one_for_the_other(DUALSHOCK_4)
	await _driving(CONTROLLERS[0], DUALSENSE)
	await _controller(DUALSENSE)
	await _choosing_a_weapon()
	await _coming_and_going()
	await _unrecognised()
	await _layouts()
	await _going_to_a_place()
	_old_bindings()
	print("CONTROLS OK" if failures == 0 else "%d CONTROL(S) FAILED" % failures)
	_fresh_bindings()
	# The game is put away before leaving, so the sound lets go of what was playing.
	main.queue_free()
	await _wait(6)
	get_tree().quit(0 if failures == 0 else 1)


## Starts from the bindings of a new copy of the game, in a file that is not the player's.
func _fresh_bindings() -> void:
	if FileAccess.file_exists(BINDINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(BINDINGS))
	Inputs.load_from(BINDINGS)


## What each kind of controller is taken for, and what its buttons are called.
func _families() -> void:
	print("-- which controller is which --")
	for row: Array in CONTROLLERS:
		var family: StringName = Pads.family(row[0], row[0], row[1], row[2], row[3])
		var names: Array[String] = [
			Pads.button_name(family, JOY_BUTTON_A), Pads.button_name(family, JOY_BUTTON_BACK), Pads.button_name(family, JOY_BUTTON_START),
			Pads.button_name(family, JOY_BUTTON_LEFT_SHOULDER), Pads.axis_name(family, JOY_AXIS_TRIGGER_LEFT, 1),
		]
		var id: String = "%04x:%04x" % [row[1], row[2]] if int(row[1]) != 0 else "no ids"
		_check("%s (%s)" % [row[0], id], family == row[4] and names == row.slice(5), "%s: %s" % [family, ", ".join(names)])
	var titles: Array[String] = []
	for row: Array in TITLES:
		var title: String = Pads.title(Pads.family(row[0], row[0], row[1], row[2], true), row[0], row[1])
		if title != row[3]:
			titles.append("%s, not %s" % [title, row[3]])
	_check("each is called by its own name on the controls page", titles.is_empty(), "; ".join(titles))
	# A Nintendo pad has the letters the other way round: by where a button is, not its letter.
	_check("Nintendo's four buttons by place", [0, 1, 2, 3].map(func(button: int) -> String: return Pads.button_name(Pads.SWITCH, button)) == ["B", "A", "Y", "X"])
	_check("PlayStation's four buttons by place", [0, 1, 2, 3].map(func(button: int) -> String: return Pads.button_name(Pads.PS5, button)) == ["Cross", "Circle", "Square", "Triangle"])


func _keys_and_mouse() -> void:
	print("-- keyboard and mouse --")
	_check("starts in the car", not _on_foot())
	await _tap(&"swap_vehicle", KEYS)
	await _wait(20)
	_check("getting out", _on_foot())
	var from: Vector3 = walker.global_position
	_hold(&"walk_forward", KEYS)
	await _wait(360)
	_check("forwards is a jog", absf(walker.speed - _pace("jog_speed")) < 0.2, "%.2f m/s, %.1f m gone" % [walker.speed, walker.global_position.distance_to(from)])
	_hold(&"sprint", KEYS)
	await _wait(300)
	_check("sprint", absf(walker.speed - _pace("sprint_speed")) < 0.3, "%.2f m/s" % walker.speed)
	_let_go(&"sprint", KEYS)
	_hold(&"walk_slowly", KEYS)
	await _wait(300)
	_check("walk", absf(walker.speed - _pace("walk_speed")) < 0.15, "%.2f m/s" % walker.speed)
	_let_go(&"walk_slowly", KEYS)
	_let_go(&"walk_forward", KEYS)
	await _wait(120)
	_check("letting go stops", walker.speed < 0.05, "%.2f m/s" % walker.speed)

	# With nothing aimed the body turns to face the way it is sent, measured against the view.
	var yaw: float = walker.look_yaw
	var view_right: Vector3 = Vector3(cos(yaw), 0.0, sin(yaw))
	var view_ahead: Vector3 = Vector3(sin(yaw), 0.0, -cos(yaw))
	for way: Array in [[&"walk_left", "left", -1.0, 0.0], [&"walk_right", "right", 1.0, 0.0], [&"walk_back", "back", 0.0, -1.0]]:
		from = walker.global_position
		_hold(way[0], KEYS)
		await _wait(240)
		_let_go(way[0], KEYS)
		var went: Vector3 = walker.global_position - from
		var right: float = went.dot(view_right)
		var ahead: float = went.dot(view_ahead)
		_check("%s goes that way on the screen" % way[1], right * float(way[2]) + ahead * float(way[3]) > 5.0 and absf(right * float(way[3])) + absf(ahead * float(way[2])) < 1.0, "%.1f m right, %.1f m ahead" % [right, ahead])
		await _wait(60)

	var ground: float = walker.global_position.y
	_hold(&"jump", KEYS)
	await _wait(6)
	_let_go(&"jump", KEYS)
	var top: float = await _highest(90)
	_check("jump", top - ground > 0.3, "%.2f m up" % (top - ground))
	await _wait(60)

	for index: int in 3:
		await _tap(StringName("weapon_%d" % (index + 1)), KEYS)
		await _wait(150)
		_check("weapon %d" % (index + 1), _weapon() == ["pistol", "rifle", "shotgun"][index], _weapon())
	await _tap(&"next_weapon", KEYS)
	await _wait(150)
	_check("next weapon", _weapon() == "pistol", _weapon())
	await _tap(&"previous_weapon", KEYS)
	await _wait(150)
	_check("previous weapon", _weapon() == "shotgun", _weapon())

	# With a weapon aimed the body keeps facing where it aims and steps sideways.
	await _tap(&"weapon_2", KEYS)
	await _wait(150)
	var weapon: RefCounted = arsenal.get(&"current")
	_hold(&"aim", KEYS)
	await _wait(90)
	_check("aim brings it up", float(arsenal.get(&"raised")) > 0.95, "raised %.2f" % float(arsenal.get(&"raised")))
	_hold(&"walk_left", KEYS)
	await _wait(240)
	var local: Vector2 = walker.move_local
	var off: float = absf(wrapf(walker.facing - yaw, -PI, PI))
	_let_go(&"walk_left", KEYS)
	_check("aiming, left is a side-step and the body keeps facing the target", local.x < -1.0 and absf(local.y) < 0.2 and off < 0.1, "going %s in its own frame, facing %.2f rad off" % [str(local.snappedf(0.01)), off])
	_hold(&"walk_back", KEYS)
	await _wait(240)
	local = walker.move_local
	_let_go(&"walk_back", KEYS)
	_check("aiming, back is backing away", local.y < -1.0 and absf(local.x) < 0.2, "going %s in its own frame" % str(local.snappedf(0.01)))
	await _wait(60)
	var before: int = int(weapon.call(&"ready_rounds"))
	_hold(&"fire", KEYS)
	await _wait(60)
	_let_go(&"fire", KEYS)
	await _wait(30)
	var fired: int = before - int(weapon.call(&"ready_rounds"))
	_check("fire, held, goes on firing the rifle", fired >= 4 and fired <= 6, "%d rounds in half a second" % fired)
	_let_go(&"aim", KEYS)
	await _wait(60)
	_check("it stays up for a moment after firing", float(arsenal.get(&"raised")) > 0.9, "raised %.2f half a second on" % float(arsenal.get(&"raised")))
	await _wait(220)
	_check("then it comes down", float(arsenal.get(&"raised")) < 0.05, "raised %.2f" % float(arsenal.get(&"raised")))
	await _tap(&"reload", KEYS)
	await _wait(30)
	_check("reload starts", bool(weapon.get(&"reloading")))
	await _wait(480)
	_check("and finishes full", int(weapon.call(&"ready_rounds")) == int(weapon.call(&"capacity")) and not bool(weapon.get(&"reloading")), "%d of %d" % [int(weapon.call(&"ready_rounds")), int(weapon.call(&"capacity"))])

	await _tap(&"weapon_1", KEYS)
	await _wait(120)
	weapon = arsenal.get(&"current")
	before = int(weapon.call(&"ready_rounds"))
	_hold(&"fire", KEYS)
	await _wait(60)
	_let_go(&"fire", KEYS)
	await _wait(30)
	_check("fire, held, fires the pistol once", before - int(weapon.call(&"ready_rounds")) == 1, "%d round(s)" % (before - int(weapon.call(&"ready_rounds"))))
	await _tap(&"holster", KEYS)
	await _wait(120)
	_check("putting it away", _weapon() == "none", _weapon())
	_hold(&"fire", KEYS)
	await _wait(20)
	_let_go(&"fire", KEYS)
	await _wait(20)
	_check("nothing fires from empty hands", int(weapon.call(&"ready_rounds")) == before - 1)

	# The weapons key: a tap brings the last one back out and puts it away again.
	await _tap(&"weapon_select", KEYS)
	await _wait(150)
	_check("a tap on the weapons key brings the last one out", _weapon() == "pistol" and not _selecting(), _weapon())
	await _tap(&"weapon_select", KEYS)
	await _wait(150)
	_check("and another puts it away", _weapon() == "none", _weapon())
	# Held, it brings up the selector, and the mouse points.
	_hold(&"weapon_select", KEYS)
	await _wait(10)
	_check("held for a moment, nothing yet", not _selecting())
	await _wait(40)
	_check("held on, the selector comes up", _selecting())
	_mouse(Vector2(0.0, -160.0))
	await _wait(10)
	_check("the mouse moved up points at the rifle", _picked() == "rifle", _picked())
	_mouse(Vector2(-260.0, 160.0))
	await _wait(10)
	_check("moved left, at the pistol", _picked() == "pistol", _picked())
	_let_go(&"weapon_select", KEYS)
	await _wait(150)
	_check("letting go takes it", _weapon() == "pistol" and not _selecting(), _weapon())
	await _tap(&"weapon_select", KEYS)
	await _wait(120)

	var away: float = walker.global_position.distance_to(car.global_position)
	await _tap(&"swap_vehicle", KEYS)
	await _wait(10)
	_check("no getting in from far off", _on_foot(), "%.1f m from the car" % away)
	# Walked back to the door is the foot suite's business; here they are put back in.
	player.call(&"get_in", true)
	await _wait(30)
	_hold(&"accelerate", KEYS)
	await _wait(240)
	_let_go(&"accelerate", KEYS)
	_check("back in the car, the same keys drive it", not _on_foot() and car.linear_velocity.length() > 3.0, "%.1f m/s" % car.linear_velocity.length())
	await _tap(&"swap_vehicle", KEYS)
	await _wait(10)
	_check("no getting out on the move", not _on_foot())
	_hold(&"brake", KEYS)
	for i: int in 1200:
		await get_tree().physics_frame
		if car.linear_velocity.length() < 0.3:
			break
	_let_go(&"brake", KEYS)
	_hold(&"handbrake", KEYS)
	await _wait(240)
	_let_go(&"handbrake", KEYS)


## A controller plugged in with the player in the car, and the car driven with it: every
## control a driver has, then the menus.
func _driving(row: Array, pad: Dictionary) -> void:
	print("-- controller: %s, in the car --" % pad["what"])
	_plug_in(0, row)
	pad_id = 0
	_check("it is taken for what it is before a button is touched", Inputs.pad_family == pad["family"] and Inputs.pad_title == pad["title"], "%s, %s" % [Inputs.pad_family, Inputs.pad_title])
	_check("and the game says it has arrived", said.has("%s connected" % pad["title"]), str(said.slice(-1)))
	var controls: RefCounted = car.get(&"controls")
	_hold(&"horn", PAD)
	await _wait(6)
	_check("the horn sounds while the left stick is clicked", not _on_foot() and bool(controls.get(&"horn")))
	_let_go(&"horn", PAD)
	await _wait(6)
	_check("and stops when it comes up", not bool(controls.get(&"horn")))
	var driving: Array = [&"accelerate", &"brake", &"handbrake", &"horn", &"headlights", &"look_behind", &"recover", &"repair", &"swap_vehicle", &"pause", &"debug_panel"]
	_check("the names on screen are its own", _prompts(driving) == ["R2", "L2", "Cross", "L3", "Circle", "R3", "D-pad down", "D-pad up", "Triangle", "Options", pad["back"]], str(_prompts(driving)))

	# The triggers are read by how far they are pulled, from the first of their travel.
	_hold(&"accelerate", PAD, 0.03)
	await _wait(6)
	_check("a trigger barely touched does nothing", is_zero_approx(float(controls.get(&"throttle"))), "accelerator %.2f" % float(controls.get(&"throttle")))
	_hold(&"accelerate", PAD, 0.5)
	await _wait(6)
	var half: float = float(controls.get(&"throttle"))
	_check("half the right trigger is about half the accelerator", half > 0.4 and half < 0.55, "accelerator %.2f" % half)
	_hold(&"accelerate", PAD)
	await _wait(300)
	_check("all of it is all of it, and the car goes", is_equal_approx(float(controls.get(&"throttle")), 1.0) and car.linear_velocity.length() > 5.0, "%.1f m/s" % car.linear_velocity.length())
	_hold(&"accelerate", PAD, 0.3)
	var heading: float = _heading()
	_hold(&"steer_right", PAD, 0.6)
	await _wait(90)
	var steer: float = float(controls.get(&"steer"))
	var turned: float = wrapf(_heading() - heading, -PI, PI)
	_check("the left stick part of the way right steers part of the way right", turned > 0.05 and steer > 0.3 and steer < 0.7 and not bool(controls.get(&"steer_is_digital")), "%.2f rad, steering %.2f" % [turned, steer])
	heading = _heading()
	_hold(&"steer_left", PAD)
	await _wait(90)
	steer = float(controls.get(&"steer"))
	turned = wrapf(_heading() - heading, -PI, PI)
	_check("and right over to the left, hard left", turned < -0.05 and is_equal_approx(steer, -1.0), "%.2f rad, steering %.2f" % [turned, steer])
	_let_go(&"steer_left", PAD)
	await _wait(60)

	var camera: Camera3D = main.get(&"camera")
	_hold(&"look_behind", PAD)
	await _wait(60)
	var in_front: float = (camera.global_position - car.global_position).dot(-car.global_transform.basis.z)
	_check("the right stick clicked looks behind", in_front > 1.0, "camera %.1f m ahead of the car" % in_front)
	_let_go(&"look_behind", PAD)
	await _wait(90)
	in_front = (camera.global_position - car.global_position).dot(-car.global_transform.basis.z)
	_check("and let go, ahead again", in_front < -1.0, "camera %.1f m ahead of the car" % in_front)

	_let_go(&"accelerate", PAD)
	_hold(&"brake", PAD)
	await _wait(6)
	_check("the left trigger is the brake", is_equal_approx(float(controls.get(&"brake")), 1.0), "brake %.2f" % float(controls.get(&"brake")))
	var stopped: bool = false
	for i: int in 1200:
		await get_tree().physics_frame
		if car.linear_velocity.length() < 0.3:
			stopped = true
			break
	_let_go(&"brake", PAD)
	_check("and brings the car to a stop", stopped, "%.1f m/s" % car.linear_velocity.length())
	_hold(&"handbrake", PAD)
	await _wait(120)
	_check("the bottom button is the handbrake", is_equal_approx(float(controls.get(&"handbrake")), 1.0) and car.linear_velocity.length() < 0.3, "handbrake %.2f, %.1f m/s" % [float(controls.get(&"handbrake")), car.linear_velocity.length()])
	_let_go(&"handbrake", PAD)
	await _wait(6)

	var lights: bool = bool(car.get(&"headlights_on"))
	await _tap(&"headlights", PAD)
	_check("the right button switches the headlights", bool(car.get(&"headlights_on")) != lights)
	await _tap(&"headlights", PAD)
	_check("and switches them back", bool(car.get(&"headlights_on")) == lights)
	await _tap(&"indicator_left", PAD)
	_check("the D-pad indicates left", int(car.get(&"indicator")) == -1, str(car.get(&"indicator")))
	await _tap(&"indicator_right", PAD)
	_check("and right", int(car.get(&"indicator")) == 1, str(car.get(&"indicator")))
	await _tap(&"indicator_right", PAD)
	_check("and the same again cancels it", int(car.get(&"indicator")) == 0, str(car.get(&"indicator")))
	var count: int = said.count("Repaired")
	await _tap(&"repair", PAD)
	_check("D-pad up repairs", said.count("Repaired") == count + 1)
	count = said.count("Back on the road")
	await _tap(&"recover", PAD)
	await _wait(120)
	_check("D-pad down puts the car back on the road", said.count("Back on the road") == count + 1 and car.linear_velocity.length() < 0.5, "%.1f m/s" % car.linear_velocity.length())

	# The menus are worked with the same controller.
	await _tap(&"pause", PAD)
	await _wait(6)
	_check("Options pauses", get_tree().paused and bool(menu.call(&"is_open")))
	_check("the menu says which buttons work it", (menu.get(&"_note") as Label).text.contains("Cross chooses, Circle goes back"), (menu.get(&"_note") as Label).text)
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	_check("the D-pad moves down the menu", _focused() == "Controls", _focused())
	await _tap_button(JOY_BUTTON_A)
	await _wait(6)
	_check("the bottom button chooses", _menu_title() == "Controls", _menu_title())
	_check("the controls page names this controller", (menu.get(&"_pad_line") as Label).text.contains(str(pad["title"])), (menu.get(&"_pad_line") as Label).text)
	# A control is changed from the controller alone: chosen with the bottom button, then pressed.
	var bind: Button = (menu.get(&"_bind_buttons") as Dictionary)[[&"horn", Inputs.DEVICE_PAD]]
	bind.grab_focus()
	await _tap_button(JOY_BUTTON_A)
	_check("the bottom button on a control asks for a press", menu.get(&"_capture_action") == &"horn", bind.text)
	await _wait(50)
	await _tap_button(JOY_BUTTON_RIGHT_SHOULDER)
	_check("and the next button pressed is taken", Inputs.binding_of(&"horn", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_RIGHT_SHOULDER} and bind.text == "R1", bind.text)
	_check("the page says what the control is now", (menu.get(&"_note") as Label).text.contains("Horn is now R1"), (menu.get(&"_note") as Label).text)
	# The button that chooses can itself be given to a control, and letting it go afterwards
	# does not ask for another press.
	await _tap_button(JOY_BUTTON_A)
	_check("with a controller, the page says to wait to leave it as it was", (menu.get(&"_note") as Label).text.contains("press nothing"), (menu.get(&"_note") as Label).text)
	await _wait(50)
	await _tap_button(JOY_BUTTON_A)
	await _wait(10)
	_check("the bottom button itself can be given to a control", Inputs.binding_of(&"horn", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_A} and menu.get(&"_capture_action") == &"" and bind.text == "Cross", "%s, asking for %s" % [bind.text, menu.get(&"_capture_action")])
	Inputs.rebind(&"horn", Inputs.DEVICE_PAD, {"button": JOY_BUTTON_LEFT_STICK})
	Inputs.rebind(&"handbrake", Inputs.DEVICE_PAD, {"button": JOY_BUTTON_A})
	_check("and both controls go back where they were", Inputs.binding_of(&"horn", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_LEFT_STICK} and Inputs.binding_of(&"handbrake", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_A})
	# The layout is a drop-down list: opened, moved through and chosen from the controller.
	var pick: OptionButton = menu.get(&"_layout_pick")
	pick.grab_focus()
	await _tap_button(JOY_BUTTON_A)
	await _wait(6)
	_check("the bottom button opens the list of layouts", pick.get_popup().visible)
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	await _tap_button(JOY_BUTTON_A)
	await _wait(6)
	pick = menu.get(&"_layout_pick")
	_check("and chooses the next one down", Inputs.layout == Inputs.LAYOUT_CLASSIC and not pick.get_popup().visible and _menu_title() == "Controls", "%s, %s" % [Inputs.layout, _menu_title()])
	pick.grab_focus()
	await _tap_button(JOY_BUTTON_A)
	await _wait(6)
	var was_open: bool = pick.get_popup().visible
	await _tap_button(JOY_BUTTON_B)
	await _wait(6)
	_check("the right button shuts the list and stays on the page", was_open and not pick.get_popup().visible and _menu_title() == "Controls" and Inputs.layout == Inputs.LAYOUT_CLASSIC, "open %s, %s, %s" % [was_open, _menu_title(), Inputs.layout])
	Inputs.use_layout(Inputs.LAYOUT_STANDARD)
	await _wait(4)
	await _tap_button(JOY_BUTTON_B)
	await _wait(6)
	_check("the right button goes back", _menu_title() == "Paused" and bool(menu.call(&"is_open")), _menu_title())
	_hold(&"walk_back", PAD)
	await _wait(4)
	_let_go(&"walk_back", PAD)
	await _wait(4)
	_check("the left stick moves down the menu too", _focused() == "Controls", _focused())
	await _tap_button(JOY_BUTTON_B)
	await _wait(6)
	_check("and again carries on", not get_tree().paused and not bool(menu.call(&"is_open")))
	_check("leaving the menu did not switch the headlights", bool(car.get(&"headlights_on")) == lights)
	var panel: CanvasLayer = main.get(&"debug_panel")
	await _tap(&"debug_panel", PAD)
	_check("%s opens the handling panel" % pad["back"], panel.visible)
	await _tap(&"debug_panel", PAD)
	_check("and closes it", not panel.visible)
	await _wait(30)
	_check("the car is left standing", car.linear_velocity.length() < 0.3, "%.1f m/s" % car.linear_velocity.length())


## On foot with the controller that `_driving` plugged in: everything a person on foot can do.
func _controller(pad: Dictionary) -> void:
	print("-- controller: %s, on foot --" % pad["what"])
	await _tap(&"swap_vehicle", PAD)
	await _wait(20)
	_check("getting out", _on_foot(), "car at %.2f m/s" % car.linear_velocity.length())
	_check("the names on screen are its own", _prompts([&"jump", &"sprint", &"weapon_select", &"aim", &"fire", &"reload", &"swap_vehicle", &"pause", &"debug_panel"]) == ["Cross", "L3", "L1", "L2", "R2", "Circle", "Triangle", "Options", pad["back"]], str(_prompts([&"jump", &"sprint", &"weapon_select", &"aim", &"fire", &"reload", &"swap_vehicle", &"pause", &"debug_panel"])))
	var hints: Array[String] = _hints()
	_check("and so is the list of controls", hints.has("click L3") and hints.has("hold L1") and hints.has("tap L1") and hints.has("Cross"), str(hints))

	# The right stick turns the view, each way and back again.
	var yaw: float = walker.look_yaw
	var pitch: float = walker.look_pitch
	_hold(&"look_right", PAD)
	await _wait(30)
	_let_go(&"look_right", PAD)
	await _wait(6)
	var turned: float = wrapf(walker.look_yaw - yaw, -PI, PI)
	_check("the right stick turns the view right", turned > 0.2, "%.2f rad" % turned)
	_hold(&"look_left", PAD)
	await _wait(30)
	_let_go(&"look_left", PAD)
	await _wait(6)
	_check("and left by as much", absf(wrapf(walker.look_yaw - yaw, -PI, PI)) < turned * 0.25, "%.2f rad from where it began" % wrapf(walker.look_yaw - yaw, -PI, PI))
	_hold(&"look_up", PAD)
	await _wait(30)
	_let_go(&"look_up", PAD)
	await _wait(6)
	var raised: float = walker.look_pitch - pitch
	_check("up looks up", raised > 0.1, "%.2f rad" % raised)
	_hold(&"look_down", PAD)
	await _wait(30)
	_let_go(&"look_down", PAD)
	await _wait(6)
	_check("and down, down", absf(walker.look_pitch - pitch) < raised * 0.25, "%.2f rad from where it began" % (walker.look_pitch - pitch))

	_hold(&"walk_forward", PAD)
	await _wait(300)
	_check("stick forwards is a jog", absf(walker.speed - _pace("jog_speed")) < 0.2, "%.2f m/s" % walker.speed)

	# Sprint is a click of the stick: one click and it carries on.
	await _tap(&"sprint", PAD)
	await _wait(300)
	_check("one click of the stick and it sprints on", absf(walker.speed - _pace("sprint_speed")) < 0.3 and _asked("sprint"), "%.2f m/s" % walker.speed)
	_hold(&"walk_forward", PAD, 0.4)
	await _wait(60)
	_check("easing the stick off ends the sprint", not _asked("sprint"))
	await _wait(240)
	_check("part of the stick is part of the pace", walker.speed > 0.5 and walker.speed < 3.0, "%.2f m/s" % walker.speed)
	_hold(&"walk_forward", PAD)
	await _wait(300)
	_check("pushed again it is a jog, not a sprint", absf(walker.speed - _pace("jog_speed")) < 0.2, "%.2f m/s" % walker.speed)
	_hold(&"sprint", PAD)
	await _wait(300)
	_check("the stick held down sprints while it is down", absf(walker.speed - _pace("sprint_speed")) < 0.3, "%.2f m/s" % walker.speed)
	_let_go(&"sprint", PAD)
	await _wait(300)
	_check("and stops when it comes up", absf(walker.speed - _pace("jog_speed")) < 0.2 and not _asked("sprint"), "%.2f m/s" % walker.speed)
	await _tap(&"sprint", PAD)
	await _wait(200)
	_check("a click sprints", _asked("sprint") and walker.speed > _pace("jog_speed") + 0.5, "%.2f m/s" % walker.speed)
	await _tap(&"sprint", PAD)
	await _wait(300)
	_check("a second click stops it", not _asked("sprint") and absf(walker.speed - _pace("jog_speed")) < 0.2, "%.2f m/s" % walker.speed)
	await _tap(&"sprint", PAD)
	await _wait(60)
	_hold(&"aim", PAD)
	await _wait(30)
	_check("bringing a weapon up ends a sprint", not _asked("sprint"))
	_let_go(&"aim", PAD)
	_let_go(&"walk_forward", PAD)
	await _wait(120)

	var ground: float = walker.global_position.y
	_hold(&"jump", PAD)
	await _wait(6)
	_let_go(&"jump", PAD)
	var top: float = await _highest(90)
	_check("jump", top - ground > 0.3, "%.2f m up" % (top - ground))
	await _tap(&"next_weapon", PAD)
	await _wait(150)
	var first: String = _weapon()
	_check("next weapon draws one", first != "none", first)
	await _tap(&"next_weapon", PAD)
	await _wait(150)
	_check("and moves on", _weapon() != first and _weapon() != "none", _weapon())
	await _tap(&"previous_weapon", PAD)
	await _wait(150)
	_check("previous weapon goes back", _weapon() == first, _weapon())
	var weapon: RefCounted = arsenal.get(&"current")
	var before: int = int(weapon.call(&"ready_rounds"))
	# A finger resting on a trigger is not a pull of it.
	_hold(&"aim", PAD, 0.1)
	_hold(&"fire", PAD, 0.1)
	await _wait(30)
	_check("fingers resting on the triggers neither aim nor fire", not _asked("aim") and not _asked("fire") and int(weapon.call(&"ready_rounds")) == before and float(arsenal.get(&"raised")) < 0.05, "raised %.2f, %d round(s) gone" % [float(arsenal.get(&"raised")), before - int(weapon.call(&"ready_rounds"))])
	_let_go(&"fire", PAD)
	_hold(&"aim", PAD, 0.3)
	await _wait(6)
	_check("pulled a third of the way, the left one aims", _asked("aim"))
	_hold(&"aim", PAD)
	await _wait(90)
	_check("aim brings it up", float(arsenal.get(&"raised")) > 0.95, "raised %.2f" % float(arsenal.get(&"raised")))
	_hold(&"fire", PAD)
	await _wait(30)
	_let_go(&"fire", PAD)
	await _wait(30)
	_check("fire", int(weapon.call(&"ready_rounds")) < before, "%d round(s)" % (before - int(weapon.call(&"ready_rounds"))))
	_let_go(&"aim", PAD)
	await _wait(60)
	await _tap(&"reload", PAD)
	await _wait(20)
	_check("reload starts", bool(weapon.get(&"reloading")))
	await _wait(480)
	_check("and finishes full", int(weapon.call(&"ready_rounds")) == int(weapon.call(&"capacity")), "%d of %d" % [int(weapon.call(&"ready_rounds")), int(weapon.call(&"capacity"))])


## The controller in use is pulled out with the player back in the car, ready for the next.
func _one_for_the_other(pad: Dictionary) -> void:
	player.call(&"get_in", true)
	await _wait(30)
	_unplug(0)
	await _wait(6)
	_check("pulled out in the car, the game stops and says so", get_tree().paused and bool(menu.call(&"is_open")) and said.has("%s disconnected" % pad["title"]), str(said.slice(-1)))
	menu.call(&"close")
	await _wait(30)


## The weapons button on the controller: a tap, a hold, and the card it brings up.
func _choosing_a_weapon() -> void:
	print("-- choosing a weapon --")
	var held: String = _weapon()
	await _tap(&"weapon_select", PAD)
	await _wait(150)
	_check("a tap puts the weapon away", _weapon() == "none" and not _selecting(), _weapon())
	await _tap(&"weapon_select", PAD)
	await _wait(150)
	_check("and a tap brings it back", _weapon() == held, _weapon())

	_hold(&"weapon_select", PAD)
	await _wait(10)
	_check("held for a moment, nothing yet", not _selecting())
	await _wait(40)
	_check("held on, the selector comes up", _selecting())
	_check("with the needle on what is in hand", _picked() == held, _picked())
	await _wait(60)
	_check("the world runs slowly, and does not stop", absf(Engine.time_scale - 0.3) < 0.02, "at %.2f of its speed" % Engine.time_scale)
	var yaw: float = walker.look_yaw
	var want: Array = [[&"look_up", "rifle"], [&"look_right", "shotgun"], [&"look_down", "none"], [&"look_left", "pistol"]]
	var found: Array[String] = []
	for way: Array in want:
		_hold(way[0], PAD)
		await _wait(12)
		found.append(_picked())
		_let_go(way[0], PAD)
		await _wait(4)
	_check("the stick points: up, right, down, left", found == ["rifle", "shotgun", "none", "pistol"], str(found))
	_check("and the view does not turn while it does", absf(wrapf(walker.look_yaw - yaw, -PI, PI)) < 0.0005, "%.4f rad" % wrapf(walker.look_yaw - yaw, -PI, PI))
	var weapon: RefCounted = arsenal.get(&"current")
	var before: int = int(weapon.call(&"ready_rounds"))
	_hold(&"fire", PAD)
	await _wait(40)
	_let_go(&"fire", PAD)
	_check("the trigger does not fire while choosing", int(weapon.call(&"ready_rounds")) == before, "%d round(s) gone" % (before - int(weapon.call(&"ready_rounds"))))
	_hold(&"look_right", PAD)
	await _wait(12)
	_let_go(&"weapon_select", PAD)
	await _wait(40)
	_check("letting go puts the card away", not _selecting())
	_check("and the world comes back up to speed", is_equal_approx(Engine.time_scale, 1.0), "at %.2f" % Engine.time_scale)
	await _wait(60)
	_check("the view stays put until the stick is let go", absf(wrapf(walker.look_yaw - yaw, -PI, PI)) < 0.0005, "%.4f rad" % wrapf(walker.look_yaw - yaw, -PI, PI))
	_let_go(&"look_right", PAD)
	await _wait(60)
	_check("what the needle was on is in hand", _weapon() == "shotgun", _weapon())
	_hold(&"look_right", PAD)
	await _wait(40)
	_let_go(&"look_right", PAD)
	_check("and then the stick turns the view again", absf(wrapf(walker.look_yaw - yaw, -PI, PI)) > 0.2, "%.2f rad" % wrapf(walker.look_yaw - yaw, -PI, PI))
	await _wait(20)

	# Held and let go without pointing: nothing changes, and it does not count as a tap.
	_hold(&"weapon_select", PAD)
	await _wait(50)
	_let_go(&"weapon_select", PAD)
	await _wait(150)
	_check("let go without pointing, nothing changes", _weapon() == "shotgun", _weapon())
	# Empty hands are on the card too.
	_hold(&"weapon_select", PAD)
	await _wait(50)
	_hold(&"look_down", PAD)
	await _wait(12)
	_let_go(&"weapon_select", PAD)
	_let_go(&"look_down", PAD)
	await _wait(150)
	_check("down is empty hands", _weapon() == "none", _weapon())
	await _tap(&"weapon_select", PAD)
	await _wait(150)

	# A pause takes the card away without taking anything from it, and leaves nothing slow.
	_hold(&"weapon_select", PAD)
	await _wait(50)
	_hold(&"look_left", PAD)
	await _wait(12)
	_check("the card is up with the needle on the pistol", _selecting() and _picked() == "pistol", _picked())
	menu.call(&"open")
	await _wait(6)
	_check("a pause takes the card away", not _selecting() and is_equal_approx(Engine.time_scale, 1.0), "world at %.2f" % Engine.time_scale)
	_let_go(&"weapon_select", PAD)
	_let_go(&"look_left", PAD)
	await _wait(6)
	menu.call(&"close")
	await _wait(150)
	_check("and nothing was taken from it", _weapon() == "shotgun", _weapon())
	_check("the game is running again", not get_tree().paused)


## Several controllers, plugged in and pulled out as the game runs.
func _coming_and_going() -> void:
	print("-- controllers coming and going --")
	_plug_in(1, CONTROLLERS[10])
	_plug_in(2, CONTROLLERS[12])
	_check("a second one arriving does not take over", Inputs.pad_family == Pads.PS5, str(Inputs.pad_family))
	_check("the controls page says which is in use, and that there are more", Inputs.pad_line().contains("DualSense") and Inputs.pad_line().contains("2 more"), Inputs.pad_line())
	pad_id = 1
	await _tap(&"walk_slowly", KEYS)
	_check("a key pressed and the names are the keyboard's", Inputs.prompt(&"jump") == "Space", Inputs.prompt(&"jump"))
	var ground: float = walker.global_position.y
	_hold(&"jump", PAD)
	await _wait(6)
	_let_go(&"jump", PAD)
	var top: float = await _highest(90)
	_check("the Xbox pad's bottom button jumps", top - ground > 0.3, "%.2f m up" % (top - ground))
	_check("and now the names are the Xbox pad's", _prompts([&"jump", &"sprint", &"weapon_select", &"aim", &"reload", &"swap_vehicle", &"pause", &"debug_panel"]) == ["A", "LS click", "LB", "LT", "B", "Y", "Menu", "View"], str(_prompts([&"jump", &"sprint", &"weapon_select", &"aim", &"reload", &"swap_vehicle", &"pause", &"debug_panel"])))
	_check("on the list of controls as well", _hints().has("click LS click") and _hints().has("hold LB"), str(_hints()))
	pad_id = 2
	_hold(&"walk_forward", PAD)
	await _wait(120)
	_let_go(&"walk_forward", PAD)
	_check("the Nintendo pad's stick walks", walker.speed > 1.0, "%.2f m/s" % walker.speed)
	_check("and the names are the Nintendo pad's", _prompts([&"jump", &"reload", &"weapon_select", &"aim", &"fire", &"pause", &"debug_panel"]) == ["B", "A", "L", "ZL", "ZR", "Plus", "Minus"], str(_prompts([&"jump", &"reload", &"weapon_select", &"aim", &"fire", &"pause", &"debug_panel"])))
	_check("in the menus its bottom button chooses, whatever letter is on it", Inputs.menu_prompt(&"ui_accept") == "B" and Inputs.menu_prompt(&"ui_cancel") == "A", "%s, %s" % [Inputs.menu_prompt(&"ui_accept"), Inputs.menu_prompt(&"ui_cancel")])
	await _wait(120)
	pad_id = 0
	await _tap(&"reload", PAD)
	_check("back on the DualSense, they are its again", Inputs.prompt(&"jump") == "Cross" and Inputs.prompt(&"reload") == "Circle", "%s, %s" % [Inputs.prompt(&"jump"), Inputs.prompt(&"reload")])
	await _wait(480)

	_unplug(1)
	await _wait(6)
	_check("pulling out one that is not in use stops nothing", not get_tree().paused and said.has("Xbox controller disconnected"), str(said.slice(-1)))
	_hold(&"walk_forward", PAD)
	await _wait(120)
	_unplug(0)
	# The system lets go of whatever a controller was holding as it goes.
	_let_go(&"walk_forward", PAD)
	await _wait(6)
	_check("pulling out the one in use stops the game", get_tree().paused and bool(menu.call(&"is_open")), "paused: %s" % get_tree().paused)
	_check("and says so", said.has("DualSense (PlayStation 5) disconnected"), str(said.slice(-1)))
	_check("the one that is left becomes the one shown", Inputs.pad_family == Pads.SWITCH, str(Inputs.pad_family))
	menu.call(&"close")
	await _wait(60)
	_check("the game carries on standing still", not get_tree().paused and walker.speed < 0.5, "%.2f m/s" % walker.speed)
	_unplug(2)
	await _wait(6)
	_check("with none left the controls page says so", Inputs.pad_id == -1 and Inputs.pad_line().begins_with("No controller"), Inputs.pad_line())
	menu.call(&"close")
	_plug_in(0, CONTROLLERS[0])
	pad_id = 0
	await _wait(20)


## Something with buttons and axes that the system has no layout for.
func _unrecognised() -> void:
	print("-- a controller the system does not recognise --")
	_plug_in(7, CONTROLLERS[15])
	_check("the game says it needs setting up", said.has("Twin USB Joystick connected. Set it up under Controls in the pause menu."), str(said.slice(-1)))
	_check("it does not take over from a recognised one", Inputs.pad_family == Pads.PS5 and Inputs.pad_known)
	var yaw: float = walker.look_yaw
	var at: Vector3 = walker.global_position
	# An axis that rests at one end, as a trigger or a pedal does, and a lever left part way.
	_push(7, JOY_AXIS_RIGHT_X, -1.0)
	_push(7, JOY_AXIS_LEFT_Y, 0.0)
	_push(7, JOY_AXIS_LEFT_Y, 0.7)
	_press(7, JOY_BUTTON_A, true)
	await _wait(60)
	_press(7, JOY_BUTTON_A, false)
	_check("its resting axes and its buttons do nothing by themselves", absf(wrapf(walker.look_yaw - yaw, -PI, PI)) < 0.0005 and walker.global_position.distance_to(at) < 0.02 and Input.get_action_strength(&"look_left") == 0.0, "turned %.4f rad, moved %.3f m" % [wrapf(walker.look_yaw - yaw, -PI, PI), walker.global_position.distance_to(at)])
	_check("a button pressed on it and the page is for it", not Inputs.pad_known and Inputs.pad_slot() == Inputs.DEVICE_RAW and Inputs.pad_line().contains("no layout"), Inputs.pad_line())
	_check("with nothing set from it yet", Inputs.prompt(&"jump") == "-" and Inputs.prompt(&"fire") == "-")
	var ground: float = walker.global_position.y
	_hold(&"jump", PAD)
	await _wait(6)
	_let_go(&"jump", PAD)
	var top: float = await _highest(90)
	_check("the recognised one still works beside it", top - ground > 0.3 and Inputs.pad_known, "%.2f m up" % (top - ground))

	# Setting controls from it on the controls page, by pressing.
	_press(7, 9, true)
	_press(7, 9, false)
	await _wait(4)
	menu.call(&"open")
	await _wait(6)
	# In the menus it is as inert as in the game: nothing of its is taken for a choice.
	_press(7, JOY_BUTTON_A, true)
	_press(7, JOY_BUTTON_DPAD_DOWN, true)
	_push(7, JOY_AXIS_LEFT_Y, 1.0)
	await _wait(4)
	_press(7, JOY_BUTTON_A, false)
	_press(7, JOY_BUTTON_DPAD_DOWN, false)
	_push(7, JOY_AXIS_LEFT_Y, 0.7)
	await _wait(6)
	_check("its buttons and axes choose nothing in the menus", bool(menu.call(&"is_open")) and _menu_title() == "Paused" and _focused() == "Carry on", "%s, on %s" % [_menu_title(), _focused()])
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	_check("while the recognised one still works them", _focused() == "Controls", _focused())
	# Back in the hands, so the page that opens is the one for setting it up.
	_press(7, 9, true)
	_press(7, 9, false)
	await _wait(4)
	menu.call(&"_show", "controls")
	await _wait(6)
	menu.call(&"_start_capture", &"fire", Inputs.DEVICE_RAW)
	await _wait(50)
	_push(7, 5, -1.0)
	await _wait(6)
	_check("a trigger resting at the end of its travel does not set itself", menu.get(&"_capture_action") == &"fire" and Inputs.binding_of(&"fire", Inputs.DEVICE_RAW).is_empty())
	_push(7, 5, 0.3)
	await _wait(6)
	_check("pulled, it is set, as a whole axis", Inputs.binding_of(&"fire", Inputs.DEVICE_RAW) == {"axis": 5, "sign": 1, "rest": -1} and Inputs.binding_text(&"fire", Inputs.DEVICE_RAW) == "Axis 5", str(Inputs.binding_of(&"fire", Inputs.DEVICE_RAW)))
	_push(7, 5, -1.0)
	menu.call(&"_start_capture", &"jump", Inputs.DEVICE_RAW)
	await _wait(50)
	_press(7, 2, true)
	await _wait(6)
	_press(7, 2, false)
	_check("a button is set by pressing it", Inputs.binding_of(&"jump", Inputs.DEVICE_RAW) == {"button": 2} and Inputs.binding_text(&"jump", Inputs.DEVICE_RAW) == "Button 2", str(Inputs.binding_of(&"jump", Inputs.DEVICE_RAW)))
	menu.call(&"_start_capture", &"walk_forward", Inputs.DEVICE_RAW)
	await _wait(50)
	_push(7, 3, 0.0)
	_push(7, 3, -0.9)
	await _wait(6)
	_push(7, 3, 0.0)
	_check("and a stick by pushing it", Inputs.binding_of(&"walk_forward", Inputs.DEVICE_RAW) == {"axis": 3, "sign": -1} and Inputs.binding_text(&"walk_forward", Inputs.DEVICE_RAW) == "Axis 3 -", str(Inputs.binding_of(&"walk_forward", Inputs.DEVICE_RAW)))
	_check("the recognised controller's own bindings are untouched", Inputs.binding_of(&"fire", Inputs.DEVICE_PAD) == {"axis": JOY_AXIS_TRIGGER_RIGHT, "sign": 1} and Inputs.layout_is_untouched())
	menu.call(&"close")
	await _wait(20)

	# And then using what was set.
	arsenal.call(&"select", 1)
	await _wait(150)
	var weapon: RefCounted = arsenal.get(&"current")
	var pulls: Array[float] = []
	for value: float in [-1.0, -0.5, 0.0, 1.0]:
		_push(7, 5, value)
		await _wait(3)
		pulls.append(snappedf(Input.get_action_strength(&"fire"), 0.01))
	var before: int = int(weapon.call(&"ready_rounds"))
	await _wait(40)
	_push(7, 5, -1.0)
	await _wait(10)
	_check("the trigger is read over the whole of its travel", pulls == [0.0, 0.25, 0.5, 1.0] and not Input.is_action_pressed(&"fire"), str(pulls))
	_check("and fires", before - int(weapon.call(&"ready_rounds")) >= 2, "%d round(s)" % (before - int(weapon.call(&"ready_rounds"))))
	ground = walker.global_position.y
	_press(7, 2, true)
	await _wait(6)
	_press(7, 2, false)
	top = await _highest(90)
	_check("its button jumps", top - ground > 0.3, "%.2f m up" % (top - ground))
	_push(7, 3, -1.0)
	await _wait(200)
	_check("its stick walks", walker.speed > 2.0, "%.2f m/s" % walker.speed)
	_unplug(7)
	await _wait(6)
	_check("pulled out while in use, the game stops", get_tree().paused and bool(menu.call(&"is_open")))
	menu.call(&"close")
	await _wait(120)
	_check("and what it was holding is let go", walker.speed < 0.2 and not Input.is_action_pressed(&"walk_forward"), "%.2f m/s" % walker.speed)
	pad_id = 0
	await _tap(&"weapon_select", PAD)
	await _wait(150)
	_check("and the recognised one carries on as before", _weapon() == "none" and Inputs.pad_known and Inputs.prompt(&"jump") == "Cross", _weapon())


## The other two controller layouts.
func _layouts() -> void:
	print("-- controller layouts --")
	Inputs.use_layout(Inputs.LAYOUT_CLASSIC)
	_check("classic: sprint and jump move to the face buttons", _prompts([&"sprint", &"jump", &"reload", &"weapon_select"]) == ["Cross", "Square", "Circle", "L1"] and not Inputs.sprint_is_a_click(), str(_prompts([&"sprint", &"jump", &"reload", &"weapon_select"])))
	_hold(&"walk_forward", PAD)
	_hold(&"sprint", PAD)
	await _wait(300)
	_check("classic: the button held sprints", absf(walker.speed - _pace("sprint_speed")) < 0.3, "%.2f m/s" % walker.speed)
	_let_go(&"sprint", PAD)
	await _wait(300)
	_check("classic: and let go it does not carry on", absf(walker.speed - _pace("jog_speed")) < 0.2, "%.2f m/s" % walker.speed)
	_let_go(&"walk_forward", PAD)
	await _wait(120)
	var ground: float = walker.global_position.y
	_hold(&"jump", PAD)
	await _wait(6)
	_let_go(&"jump", PAD)
	var top: float = await _highest(90)
	_check("classic: jump", top - ground > 0.3, "%.2f m up" % (top - ground))

	Inputs.use_layout(Inputs.LAYOUT_LEFT_HANDED)
	_check("left-handed: triggers, shoulders and stick clicks change sides", _prompts([&"aim", &"fire", &"weapon_select", &"sprint", &"accelerate", &"brake", &"look_behind"]) == ["R2", "L2", "R1", "R3", "L2", "R2", "L3"], str(_prompts([&"aim", &"fire", &"weapon_select", &"sprint", &"accelerate", &"brake", &"look_behind"])))
	_check("left-handed: and so do the sticks", int(Inputs.binding_of(&"walk_forward", Inputs.DEVICE_PAD)["axis"]) == JOY_AXIS_RIGHT_Y and int(Inputs.binding_of(&"look_right", Inputs.DEVICE_PAD)["axis"]) == JOY_AXIS_LEFT_X and int(Inputs.binding_of(&"steer_left", Inputs.DEVICE_PAD)["axis"]) == JOY_AXIS_RIGHT_X)
	_hold(&"walk_forward", PAD)
	await _tap(&"sprint", PAD)
	await _wait(300)
	_check("left-handed: a click of the other stick sprints on", absf(walker.speed - _pace("sprint_speed")) < 0.3, "%.2f m/s" % walker.speed)
	_let_go(&"walk_forward", PAD)
	await _wait(120)
	_hold(&"weapon_select", PAD)
	await _wait(50)
	_hold(&"look_up", PAD)
	await _wait(12)
	_check("left-handed: the other stick points at a weapon", _selecting() and _picked() == "rifle", _picked())
	_let_go(&"weapon_select", PAD)
	_let_go(&"look_up", PAD)
	await _wait(150)
	_check("left-handed: and it is taken", _weapon() == "rifle", _weapon())
	await _tap(&"weapon_select", PAD)
	await _wait(120)
	Inputs.use_layout(Inputs.LAYOUT_STANDARD)
	_check("back to standard, nothing is left changed", Inputs.layout_is_untouched() and _prompts([&"sprint", &"jump", &"aim"]) == ["L3", "Cross", "L2"], str(_prompts([&"sprint", &"jump", &"aim"])))


## The map is too big to drive across for a look at the far side of it, so the pause menu
## can put the player down at any of its named places. That needs the map: the game is
## started again in London and the page is worked with the controller.
func _going_to_a_place() -> void:
	print("-- going to a place, in London --")
	if not MapData.has_map():
		_check("the map is built", false)
		return
	main.queue_free()
	await _wait(6)
	Game.start_on_proving_ground = false
	main = MAIN.instantiate()
	add_child(main)
	await _wait(150)
	player = main.get(&"player")
	walker = main.get(&"walker")
	arsenal = main.get(&"arsenal")
	car = main.get(&"car")
	selector = main.get(&"selector")
	menu = main.get(&"pause_menu")
	var world: Node3D = main.get(&"world")
	var known: Dictionary = (world.get(&"map") as RefCounted).get(&"places")
	_plug_in(0, CONTROLLERS[0])
	pad_id = 0
	var start: Vector3 = car.global_position
	await _tap(&"swap_vehicle", PAD)
	await _wait(120)
	_check("out of the car first, in Oxford Street", _on_foot(), "car at %.2f m/s" % car.linear_velocity.length())
	await _tap(&"pause", PAD)
	await _wait(6)
	var presses: int = 0
	while _focused() != "Go to a place" and presses < 12:
		await _tap_button(JOY_BUTTON_DPAD_DOWN)
		presses += 1
	_check("the menu offers to go to a place", _focused() == "Go to a place", _focused())
	await _tap_button(JOY_BUTTON_A)
	await _wait(6)
	var places: Array = menu.get(&"places")
	_check("its page lists every named place of the map", _menu_title() == "Go to a place" and places.size() == known.size() and places.size() > 30, "%s, %d of %d" % [_menu_title(), places.size(), known.size()])
	_check("and starts on the way back", _focused() == "Back", _focused())
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	_check("the D-pad moves down to the first of them", _focused() == str(places[0]["title"]), _focused())
	await _tap_button(JOY_BUTTON_DPAD_RIGHT)
	_check("and across to the next", _focused() == str(places[1]["title"]), _focused())
	await _tap_button(JOY_BUTTON_DPAD_UP)
	_check("up from the top row is the way back", _focused() == "Back", _focused())
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	for i: int in 20:
		await _tap_button(JOY_BUTTON_DPAD_DOWN)
	_check("and down stops at the last row", _focused() == str(places[places.size() - 1 - (places.size() - 1) % 3]["title"]), _focused())
	await _tap_button(JOY_BUTTON_B)
	await _wait(6)
	_check("the right button goes back, and nobody has moved", _menu_title() == "Paused" and _on_foot() and car.global_position.distance_to(start) < 1.0, _menu_title())
	# The far side of the map, and on a bridge: Tower Bridge.
	var index: int = -1
	for i: int in places.size():
		if str(places[i]["key"]) == "tower_bridge":
			index = i
	_check("Tower Bridge is one of them", index >= 0)
	if index < 0:
		return
	presses = 0
	while _focused() != "Go to a place" and presses < 12:
		await _tap_button(JOY_BUTTON_DPAD_DOWN)
		presses += 1
	await _tap_button(JOY_BUTTON_A)
	await _wait(6)
	var columns: int = ((menu.get(&"_body") as Node).get_child(1) as GridContainer).columns
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	for i: int in index / columns:
		await _tap_button(JOY_BUTTON_DPAD_DOWN)
	for i: int in index % columns:
		await _tap_button(JOY_BUTTON_DPAD_RIGHT)
	_check("the D-pad reaches it", _focused() == "Tower Bridge", _focused())
	await _tap_button(JOY_BUTTON_A)
	await _wait(6)
	var spot: Dictionary = known["tower_bridge"]
	var there: Vector3 = Vector3(float(spot["x"]), float(spot["y"]), float(spot["z"]))
	_check("the bottom button goes there: the menu shuts and the game says where", not get_tree().paused and not bool(menu.call(&"is_open")) and said.has("Tower Bridge"), str(said.slice(-1)))
	_check("in the car, not left behind in Oxford Street", not _on_foot())
	_check("the car is put down on the bridge", Vector2(car.global_position.x - there.x, car.global_position.z - there.z).length() < 2.0, "%.1f m from it, %.1f km from the start" % [Vector2(car.global_position.x - there.x, car.global_position.z - there.z).length(), car.global_position.distance_to(start) / 1000.0])
	await _wait(360)
	_check("and stands on its deck, over the river", car.linear_velocity.length() < 0.3 and absf(car.global_position.y - there.y) < 1.0 and there.y > 8.0, "%.2f m/s, %.2f m above the road, the road %.1f m up" % [car.linear_velocity.length(), car.global_position.y - there.y, there.y])
	_check("the corner of the screen says which street", str((world.get(&"map") as RefCounted).call(&"street_at", car.global_position).get("name", "")) == "Tower Bridge", str((world.get(&"map") as RefCounted).call(&"street_at", car.global_position).get("name", "")))
	_hold(&"accelerate", PAD)
	await _wait(240)
	_let_go(&"accelerate", PAD)
	_check("it drives off along the bridge", float(car.get(&"forward_speed")) > 4.0 and absf(car.global_position.y - there.y) < 2.5, "%.1f m/s, %.2f m above where it was put" % [float(car.get(&"forward_speed")), car.global_position.y - there.y])
	_hold(&"brake", PAD)
	await _wait(240)
	_let_go(&"brake", PAD)
	await _in_the_river(there, deg_to_rad(float(spot["heading_deg"])))


## Nobody can swim yet, so nobody is left in the river: the car is dropped into the Thames
## beside the bridge it stands on, and then the player on foot is.
func _in_the_river(bridge: Vector3, heading: float) -> void:
	print("-- in the river --")
	# Downstream of the middle of the bridge, clear of its piers.
	var across: Vector3 = Vector3(cos(heading), 0.0, sin(heading))
	var water: Vector3 = Vector3(bridge.x, 4.0, bridge.z) + across * 45.0
	var count: int = said.count("Pulled out of the water")
	# Moved there as it is, not put down there: putting a car down is a fresh start, and
	# this one has to remember the road it came off.
	car.global_transform = Transform3D(car.global_transform.basis, water)
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	var lowest: float = water.y
	for i: int in 1200:
		await get_tree().physics_frame
		lowest = minf(lowest, car.global_position.y)
		if said.count("Pulled out of the water") > count:
			break
	_check("the car sinks to the bed of the river and is pulled out", said.count("Pulled out of the water") == count + 1 and lowest < 0.5, "as low as %.1f m" % lowest)
	await _wait(360)
	var back: float = Vector2(car.global_position.x - bridge.x, car.global_position.z - bridge.z).length()
	_check("and stands on the bridge again", back < 80.0 and absf(car.global_position.y - bridge.y) < 2.5 and car.linear_velocity.length() < 0.5, "%.0f m from where it was put down, %.2f m above that, %.2f m/s" % [back, car.global_position.y - bridge.y, car.linear_velocity.length()])
	# And on its roof, where no wheel touches anything.
	count = said.count("Pulled out of the water")
	car.global_transform = Transform3D(Basis(Vector3.FORWARD, PI) * car.global_transform.basis, water)
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	var rolled: float = 1.0
	for i: int in 1800:
		await get_tree().physics_frame
		rolled = minf(rolled, car.global_basis.y.y)
		if said.count("Pulled out of the water") > count:
			break
	await _wait(360)
	back = Vector2(car.global_position.x - bridge.x, car.global_position.z - bridge.z).length()
	_check("dropped in upside down, it is pulled out as well", said.count("Pulled out of the water") == count + 1 and back < 80.0 and car.global_basis.y.y > 0.9 and absf(car.global_position.y - bridge.y) < 2.5, "leaning as far as %.2f on the way, %.0f m from where it was put down, now upright by %.2f" % [rolled, back, car.global_basis.y.y])
	await _tap(&"swap_vehicle", PAD)
	await _wait(180)
	_check("getting out on the bridge", _on_foot())
	var dry: Vector3 = walker.global_position
	count = said.count("Pulled out of the water")
	walker.call(&"place", Transform3D(walker.global_transform.basis, water))
	lowest = water.y
	for i: int in 1200:
		await get_tree().physics_frame
		lowest = minf(lowest, walker.global_position.y)
		if said.count("Pulled out of the water") > count:
			break
	await _wait(60)
	_check("on foot in the river, they are put back where they last stood dry", said.count("Pulled out of the water") == count + 1 and lowest < 0.5 and walker.global_position.distance_to(dry) < 1.5, "as low as %.1f m, now %.1f m from there" % [lowest, walker.global_position.distance_to(dry)])


## Bindings saved by the first releases, read by this one.
func _old_bindings() -> void:
	print("-- bindings saved by an earlier release --")
	var old: Dictionary = {}
	for action: Dictionary in Inputs.ACTIONS:
		old[String(action["id"])] = {"keys": action["keys"], "pad": action["pad"]}
	# What those releases started with, where it differs from now...
	old.erase("weapon_select")
	old["sprint"]["pad"] = {"button": JOY_BUTTON_A}
	old["jump"]["pad"] = {"button": JOY_BUTTON_X}
	old["holster"]["pad"] = {"button": JOY_BUTTON_DPAD_DOWN}
	# ...and two things their owner had changed: reload on the left shoulder, and on Tab.
	old["reload"]["pad"] = {"button": JOY_BUTTON_LEFT_SHOULDER}
	old["reload"]["keys"] = {"key": KEY_TAB}
	_write(old)
	Inputs.load_from(BINDINGS)
	_check("what was never changed moves to today's layout", Inputs.binding_of(&"sprint", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_LEFT_STICK} and Inputs.binding_of(&"jump", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_A} and Inputs.binding_of(&"holster", Inputs.DEVICE_PAD).is_empty(), "%s, %s, %s" % [Inputs.binding_text(&"sprint", Inputs.DEVICE_PAD), Inputs.binding_text(&"jump", Inputs.DEVICE_PAD), Inputs.binding_text(&"holster", Inputs.DEVICE_PAD)])
	_check("what its owner changed is kept", Inputs.binding_of(&"reload", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_LEFT_SHOULDER} and Inputs.binding_of(&"reload", Inputs.DEVICE_KEYS) == {"key": KEY_TAB}, "%s, %s" % [Inputs.binding_text(&"reload", Inputs.DEVICE_PAD), Inputs.binding_text(&"reload", Inputs.DEVICE_KEYS)])
	_check("and a new control does not land on top of it", Inputs.binding_of(&"weapon_select", Inputs.DEVICE_PAD).is_empty() and Inputs.binding_of(&"weapon_select", Inputs.DEVICE_KEYS).is_empty(), "%s, %s" % [Inputs.binding_text(&"weapon_select", Inputs.DEVICE_PAD), Inputs.binding_text(&"weapon_select", Inputs.DEVICE_KEYS)])
	# Sprint moved by its owner stays where they put it.
	old["sprint"]["pad"] = {"button": JOY_BUTTON_RIGHT_SHOULDER}
	_write(old)
	Inputs.load_from(BINDINGS)
	_check("a control its owner had moved stays moved", Inputs.binding_of(&"sprint", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_RIGHT_SHOULDER}, Inputs.binding_text(&"sprint", Inputs.DEVICE_PAD))
	# What this release saves, it reads back the same.
	_fresh_bindings()
	Inputs.use_layout(Inputs.LAYOUT_CLASSIC)
	Inputs.rebind(&"reload", Inputs.DEVICE_PAD, {"button": JOY_BUTTON_RIGHT_SHOULDER})
	Inputs.load_from(BINDINGS)
	_check("a layout and a change saved now are read back", Inputs.layout == Inputs.LAYOUT_CLASSIC and Inputs.binding_of(&"sprint", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_A} and Inputs.binding_of(&"reload", Inputs.DEVICE_PAD) == {"button": JOY_BUTTON_RIGHT_SHOULDER} and not Inputs.layout_is_untouched(), "%s, sprint %s, reload %s" % [Inputs.layout, Inputs.binding_text(&"sprint", Inputs.DEVICE_PAD), Inputs.binding_text(&"reload", Inputs.DEVICE_PAD)])


func _write(bindings: Dictionary) -> void:
	var file: FileAccess = FileAccess.open(BINDINGS, FileAccess.WRITE)
	file.store_string(JSON.stringify(bindings, "\t") + "\n")
	file.close()


# --- Pressing things ---------------------------------------------------------------------------

## Presses whatever `action` is bound to on the keyboard and mouse, or on the controller
## in hand. `amount` is how far a stick or trigger is pushed; 0 lets go.
func _hold(action: StringName, pad: bool, amount: float = 1.0) -> void:
	var bound: Dictionary = Inputs.binding_of(action, Inputs.DEVICE_PAD if pad else Inputs.DEVICE_KEYS)
	if bound.has("key"):
		var key: InputEventKey = InputEventKey.new()
		key.physical_keycode = int(bound["key"]) as Key
		key.pressed = amount > 0.0
		Input.parse_input_event(key)
	elif bound.has("mouse"):
		var button: InputEventMouseButton = InputEventMouseButton.new()
		button.button_index = int(bound["mouse"]) as MouseButton
		button.pressed = amount > 0.0
		Input.parse_input_event(button)
	elif bound.has("button"):
		_press(pad_id, int(bound["button"]), amount > 0.0)
	elif bound.has("axis"):
		_push(pad_id, int(bound["axis"]), float(int(bound.get("sign", 1))) * amount)
	else:
		_check("%s is bound on the %s" % [action, "controller" if pad else "keyboard and mouse"], false)


## A button of one controller going down or coming up.
func _press(pad: int, button: int, down: bool) -> void:
	var event: InputEventJoypadButton = InputEventJoypadButton.new()
	event.device = pad
	event.button_index = button as JoyButton
	event.pressed = down
	event.pressure = 1.0 if down else 0.0
	Input.parse_input_event(event)


## One button of the controller in hand, pressed and let go.
func _tap_button(button: int) -> void:
	_press(pad_id, button, true)
	await _wait(4)
	_press(pad_id, button, false)
	await _wait(4)


## An axis of one controller moving to `value`.
func _push(pad: int, axis: int, value: float) -> void:
	var event: InputEventJoypadMotion = InputEventJoypadMotion.new()
	event.device = pad
	event.axis = axis as JoyAxis
	event.axis_value = value
	Input.parse_input_event(event)


## The mouse moving by this much.
func _mouse(by: Vector2) -> void:
	var event: InputEventMouseMotion = InputEventMouseMotion.new()
	event.relative = by
	event.screen_relative = by
	Input.parse_input_event(event)


## Describes a controller as the system would, and plugs it in.
func _plug_in(pad: int, row: Array) -> void:
	Inputs.pretend_pad(pad, row[0], row[1], row[2], row[3])
	Input.joy_connection_changed.emit(pad, true)


func _unplug(pad: int) -> void:
	Input.joy_connection_changed.emit(pad, false)


func _let_go(action: StringName, pad: bool) -> void:
	_hold(action, pad, 0.0)


func _tap(action: StringName, pad: bool) -> void:
	_hold(action, pad)
	await _wait(4)
	_let_go(action, pad)
	await _wait(4)


func _wait(ticks: int) -> void:
	for i: int in ticks:
		await get_tree().physics_frame


## The highest the body gets over the next `ticks`.
func _highest(ticks: int) -> float:
	var top: float = walker.global_position.y
	for i: int in ticks:
		await get_tree().physics_frame
		top = maxf(top, walker.global_position.y)
	return top


# --- Reading what happened ---------------------------------------------------------------------

func _on_foot() -> bool:
	return bool(player.get(&"on_foot"))


func _weapon() -> String:
	var weapon: RefCounted = arsenal.get(&"current")
	return str(weapon.get(&"key")) if weapon != null else "none"


func _selecting() -> bool:
	return bool(selector.call(&"is_open"))


## What the selector's needle is on.
func _picked() -> String:
	var weapon: RefCounted = selector.call(&"picked")
	return str(weapon.get(&"key")) if weapon != null else "none"


## What the body is being asked to do, as the input layer filled it in.
func _asked(what: String) -> bool:
	return bool((walker.get(&"controls") as RefCounted).get(what))


## The names shown for some controls on the device in hand.
func _prompts(actions: Array) -> Array:
	return actions.map(func(action: StringName) -> String: return Inputs.prompt(action))


## Every piece of text in the list of controls on the screen.
func _hints() -> Array[String]:
	var out: Array[String] = []
	for label: Node in (main.get(&"hud").get(&"_hint_grid") as Node).get_children():
		if label is Label and not label.is_queued_for_deletion():
			out.append((label as Label).text)
	return out


## The way the car points, in radians clockwise from north.
func _heading() -> float:
	var ahead: Vector3 = -car.global_transform.basis.z
	return atan2(ahead.x, -ahead.z)


## The title of the page the pause menu is showing.
func _menu_title() -> String:
	return (menu.get(&"_title") as Label).text


## What is written on the button the menus have picked out.
func _focused() -> String:
	var owner_of: Control = get_viewport().gui_get_focus_owner()
	return (owner_of as Button).text if owner_of is Button else str(owner_of)


func _pace(name_of: String) -> float:
	return float((walker.params as Dictionary)[name_of])


func _check(what: String, ok: bool, detail: String = "") -> void:
	if not ok:
		failures += 1
	print("  %s  %-62s %s" % ["ok  " if ok else "FAIL", what, detail])
