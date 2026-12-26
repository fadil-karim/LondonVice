extends Node
## The player: passes what the input layer reads to whichever vehicle they are in, and
## handles the buttons that are not driving (lights, indicators, recover, repair).

signal vehicle_changed(vehicle: RigidBody3D, kind: StringName)

var vehicle: RigidBody3D = null
var kind: StringName = &"car"
## False while a menu has the controls.
var driving: bool = true
## True while something else is driving (the frame-rate test): the player's inputs are ignored.
var hands_off: bool = false


func take(body: RigidBody3D, vehicle_kind: StringName) -> void:
	vehicle = body
	kind = vehicle_kind
	vehicle_changed.emit(vehicle, kind)


func _physics_process(_dt: float) -> void:
	if vehicle == null or not is_instance_valid(vehicle) or hands_off:
		return
	var controls: RefCounted = vehicle.get(&"controls")
	if not driving:
		controls.call(&"clear")
		return
	Inputs.read_driving(controls)


func _unhandled_input(event: InputEvent) -> void:
	if vehicle == null or not driving or hands_off or event.is_echo():
		return
	if event.is_action_pressed(&"headlights"):
		vehicle.call(&"toggle_headlights")
	elif event.is_action_pressed(&"indicator_left"):
		vehicle.call(&"set_indicator", -1)
	elif event.is_action_pressed(&"indicator_right"):
		vehicle.call(&"set_indicator", 1)
	elif event.is_action_pressed(&"recover"):
		vehicle.call(&"recover")
		Game.say("Back on the road")
	elif event.is_action_pressed(&"repair"):
		vehicle.call(&"repair")
		Game.say("Repaired")
	elif event.is_action_pressed(&"swap_vehicle"):
		Game.say("Only the car is in this build")
