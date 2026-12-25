extends RefCounted
## What a driver is asking a vehicle to do this tick.
##
## The player's input layer fills one of these every physics tick; tests and traffic fill
## it directly. Vehicles read it and never look at the keyboard or controller themselves.

## Car and motorbike: accelerator, 0 to 1.
var throttle: float = 0.0
## Car and motorbike: brake, 0 to 1. Held at a standstill it selects reverse.
var brake: float = 0.0
## Steering, -1 (full left) to +1 (full right).
var steer: float = 0.0
## True when steering comes from keys, which need more smoothing than a stick.
var steer_is_digital: bool = false
## Handbrake, 0 to 1.
var handbrake: float = 0.0
## Motorbike: rider weight, -1 (back, lifts the front) to +1 (forward).
var lean: float = 0.0
## Horn held.
var horn: bool = false

## Helicopter: climb (+1) or descend (-1).
var collective: float = 0.0
## Helicopter: turn, -1 (left) to +1 (right).
var yaw: float = 0.0
## Helicopter: tilt. x is right (+1) or left (-1), y is forward (+1) or back (-1).
var tilt: Vector2 = Vector2.ZERO


func clear() -> void:
	throttle = 0.0
	brake = 0.0
	steer = 0.0
	steer_is_digital = false
	handbrake = 0.0
	lean = 0.0
	horn = false
	collective = 0.0
	yaw = 0.0
	tilt = Vector2.ZERO
