extends Node
## The measured tests move the body by setting what it is asked to do. This one presses the
## buttons instead. It starts the game on the proving ground and plays the on-foot part the
## way a person would, with key, mouse and controller events sent through the input layer
## and the player, so a control that reaches nothing is found here and not by the owner.
##
## It presses whatever each control is bound to at the time, so it holds after a rebind.
##
##   godot --headless --path . --fixed-fps 120 res://tests/check_controls.tscn

const MAIN := preload("res://scenes/main.tscn")

const KEYS := false
const PAD := true

var main: Node = null
var player: Node = null
var walker: CharacterBody3D = null
var arsenal: Node = null
var car: RigidBody3D = null
var failures: int = 0


func _ready() -> void:
	Game.start_on_proving_ground = true
	main = MAIN.instantiate()
	add_child(main)
	await _wait(150)
	player = main.get(&"player")
	walker = main.get(&"walker")
	arsenal = main.get(&"arsenal")
	car = main.get(&"car")
	await _keys_and_mouse()
	await _controller()
	print("CONTROLS OK" if failures == 0 else "%d CONTROL(S) FAILED" % failures)
	# The game is put away before leaving, so the sound lets go of what was playing.
	main.queue_free()
	await _wait(6)
	get_tree().quit(0 if failures == 0 else 1)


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


func _controller() -> void:
	print("-- controller --")
	await _tap(&"swap_vehicle", PAD)
	await _wait(20)
	_check("getting out", _on_foot(), "car at %.2f m/s" % car.linear_velocity.length())
	_hold(&"walk_forward", PAD)
	await _wait(300)
	_check("stick forwards is a jog", absf(walker.speed - _pace("jog_speed")) < 0.2, "%.2f m/s" % walker.speed)
	_hold(&"sprint", PAD)
	await _wait(300)
	_check("sprint", absf(walker.speed - _pace("sprint_speed")) < 0.3, "%.2f m/s" % walker.speed)
	_let_go(&"sprint", PAD)
	_hold(&"walk_forward", PAD, 0.4)
	await _wait(300)
	_check("part of the stick is part of the pace", walker.speed > 0.5 and walker.speed < 3.0, "%.2f m/s" % walker.speed)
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
	_hold(&"aim", PAD)
	await _wait(90)
	_check("aim brings it up", float(arsenal.get(&"raised")) > 0.95, "raised %.2f" % float(arsenal.get(&"raised")))
	var before: int = int(weapon.call(&"ready_rounds"))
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
	await _tap(&"holster", PAD)
	await _wait(120)
	_check("putting it away", _weapon() == "none", _weapon())


# --- Pressing things ---------------------------------------------------------------------------

## Presses whatever `action` is bound to on the keyboard and mouse, or on the controller.
## `amount` is how far a stick or trigger is pushed; 0 lets go.
func _hold(action: StringName, pad: bool, amount: float = 1.0) -> void:
	for bound: InputEvent in InputMap.action_get_events(action):
		var event: InputEvent = null
		if not pad and bound is InputEventKey:
			var key: InputEventKey = InputEventKey.new()
			key.physical_keycode = (bound as InputEventKey).physical_keycode
			key.pressed = amount > 0.0
			event = key
		elif not pad and bound is InputEventMouseButton:
			var button: InputEventMouseButton = InputEventMouseButton.new()
			button.button_index = (bound as InputEventMouseButton).button_index
			button.pressed = amount > 0.0
			event = button
		elif pad and bound is InputEventJoypadButton:
			var pressed: InputEventJoypadButton = InputEventJoypadButton.new()
			pressed.button_index = (bound as InputEventJoypadButton).button_index
			pressed.pressed = amount > 0.0
			pressed.pressure = amount
			event = pressed
		elif pad and bound is InputEventJoypadMotion:
			var pushed: InputEventJoypadMotion = InputEventJoypadMotion.new()
			pushed.axis = (bound as InputEventJoypadMotion).axis
			pushed.axis_value = (bound as InputEventJoypadMotion).axis_value * amount
			event = pushed
		if event != null:
			Input.parse_input_event(event)
			return
	_check("%s is bound on the %s" % [action, "controller" if pad else "keyboard and mouse"], false)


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


func _pace(name_of: String) -> float:
	return float((walker.params as Dictionary)[name_of])


func _check(what: String, ok: bool, detail: String = "") -> void:
	if not ok:
		failures += 1
	print("  %s  %-62s %s" % ["ok  " if ok else "FAIL", what, detail])
