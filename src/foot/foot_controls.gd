extends RefCounted
## What someone on foot is asking for this tick.
##
## The player's input layer fills one of these every physics tick; tests fill it directly.
## The walker reads it and never looks at the keyboard, mouse or controller itself.

## Where to go, relative to where they are looking: x is right, y is forward. Length 0 to 1;
## a gentle push on a stick is a walk, a full one a jog.
var move: Vector2 = Vector2.ZERO
## Held to sprint.
var sprint: bool = false
## Held to walk slowly however hard the keys are pressed.
var walk: bool = false
## Pressed to jump.
var jump: bool = false
## Held to bring the weapon up and look over the shoulder.
var aim: bool = false
## Trigger held.
var fire: bool = false
## Change to where they are looking since the last tick, in radians: x turns right, y looks up.
var look: Vector2 = Vector2.ZERO


func clear() -> void:
	move = Vector2.ZERO
	sprint = false
	walk = false
	jump = false
	aim = false
	fire = false
	look = Vector2.ZERO
