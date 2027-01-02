extends Node
## Drives a car along a line of points by working its controls, as a careful driver would:
## it looks ahead, slows for bends and backs out if it gets stuck.
##
## It exists to test and measure the game (the route test and the benchmark), not to race.
## It only ever touches the same controls the player has.

signal arrived
signal stuck_changed(count: int)

const MPH := 2.23694
## How many points of the line before and after a parked vehicle a sidestep is held for.
const HOLD := 3
## The most it does while still turning hard to face along the line, in metres a second.
const TURNING_SPEED := 3.5
## How hard it steers back towards the line for each metre it is beside it.
const PULL := 0.45

var car: RigidBody3D = null
var line: PackedVector3Array = PackedVector3Array()
## Fastest it will go, metres per second.
var top_speed: float = 13.4
## Sideways acceleration it allows itself in bends, m/s².
var bend_grip: float = 3.2
var finished: bool = false
## How far along the line it has got, in metres, and the line's whole length.
var progress: float = 0.0
var length: float = 0.0
var stuck_count: int = 0

var _at: int = 0
var _along: PackedFloat32Array = PackedFloat32Array()
var _still: float = 0.0
var _reversing: float = 0.0
var _reverse_steer: float = 0.0


func drive(vehicle: RigidBody3D, points: PackedVector3Array) -> void:
	car = vehicle
	line = points
	_at = 0
	finished = points.size() < 2
	_along.resize(points.size())
	var total: float = 0.0
	for i: int in points.size():
		if i > 0:
			total += points[i - 1].distance_to(points[i])
		_along[i] = total
	length = total


## The point of the line the vehicle is nearest to now.
func nearest_point() -> Vector3:
	return line[_at] if _at < line.size() else Vector3.ZERO


## How far to the right of the line `here` is, in metres, where the line runs straight;
## 0 at a corner, where beside the line means nothing.
func _beside(here: Vector3) -> float:
	if _at < 1 or _at > line.size() - 3:
		return 0.0
	var before: Vector2 = Vector2(line[_at].x - line[_at - 1].x, line[_at].z - line[_at - 1].z)
	var on: Vector2 = Vector2(line[_at + 1].x - line[_at].x, line[_at + 1].z - line[_at].z)
	var after: Vector2 = Vector2(line[_at + 2].x - line[_at + 1].x, line[_at + 2].z - line[_at + 1].z)
	if on.length() < 0.05 or before.length() < 0.05 or after.length() < 0.05:
		return 0.0
	if absf(before.angle_to(on)) > 0.3 or absf(on.angle_to(after)) > 0.3:
		return 0.0
	var along: Vector2 = on.normalized()
	var off: Vector2 = Vector2(here.x - line[_at].x, here.z - line[_at].z)
	return clampf(off.dot(Vector2(-along.y, along.x)), -1.2, 1.2)


func _physics_process(dt: float) -> void:
	if car == null or finished or line.size() < 2:
		return
	var controls: RefCounted = car.get(&"controls")
	var here: Vector3 = car.global_position
	var speed: float = float(car.get(&"forward_speed"))

	# The nearest point of the line, searching a little way on from last time.
	var best: int = _at
	var best_distance: float = INF
	for i: int in range(_at, mini(_at + 30, line.size())):
		var d: float = Vector2(line[i].x - here.x, line[i].z - here.z).length_squared()
		if d < best_distance:
			best_distance = d
			best = i
	_at = best
	progress = _along[_at]
	if _at >= line.size() - 2 or length - progress < 6.0:
		finished = true
		controls.call(&"clear")
		controls.set(&"brake", 1.0)
		arrived.emit()
		return

	# Backing out after getting stuck.
	if _reversing > 0.0:
		_reversing -= dt
		controls.set(&"throttle", 0.0)
		controls.set(&"brake", 0.7)
		controls.set(&"steer", _reverse_steer)
		controls.set(&"handbrake", 0.0)
		return

	# Aim at a point further along: further the faster it is going.
	var reach: float = clampf(2.0 + absf(speed) * 0.95, 3.2, 24.0)
	var aim: int = _at
	while aim < line.size() - 1 and _along[aim] - _along[_at] < reach:
		aim += 1
	var to_aim: Vector3 = car.global_transform.basis.inverse() * (line[aim] - here)
	var angle: float = atan2(to_aim.x, -to_aim.z)
	# Aiming ahead alone leaves the car running beside the line for a long way after a
	# corner, so on a straight stretch it is also steered back onto the line it is beside.
	var steer: float = clampf(angle * 2.4 - _beside(here) * PULL * clampf(6.0 / maxf(absf(speed), 1.0), 0.3, 1.0), -1.0, 1.0)

	# Speed for the tightest bend within stopping distance.
	var allowed: float = top_speed
	var look: int = _at
	var look_distance: float = 8.0 + speed * speed / 7.0
	while look < line.size() - 2 and _along[look] - _along[_at] < look_distance:
		var a: Vector3 = line[look]
		var b: Vector3 = line[look + 1]
		var c: Vector3 = line[look + 2]
		var turn: float = absf(Vector2(b.x - a.x, b.z - a.z).angle_to(Vector2(c.x - b.x, c.z - b.z)))
		var span: float = maxf(a.distance_to(c) * 0.5, 0.5)
		if turn > 0.02:
			var radius: float = span / (2.0 * sin(minf(turn, 1.5) * 0.5))
			var bend_speed: float = sqrt(bend_grip * maxf(radius, 2.5))
			# Slow down in time: allow for the distance still to go.
			var gap: float = _along[look] - _along[_at]
			allowed = minf(allowed, sqrt(bend_speed * bend_speed + 2.0 * 3.0 * gap))
		look += 1
	allowed = minf(allowed, sqrt(2.0 * 2.5 * maxf(length - progress - 4.0, 0.5)))
	# No putting the power down until the car points where it is going: with the wheel
	# hard over and the throttle open it pushes wide out of a tight corner, into whatever
	# is parked just round it.
	allowed = minf(allowed, lerpf(top_speed, TURNING_SPEED, clampf((absf(angle) - 0.2) / 0.3, 0.0, 1.0)))

	var throttle: float = clampf((allowed - speed) * 0.5, 0.0, 0.8)
	var brake: float = clampf((speed - allowed - 0.5) * 0.4, 0.0, 1.0)
	if speed < -0.3:
		brake = 0.0
		throttle = 0.6
	controls.set(&"throttle", throttle)
	controls.set(&"brake", brake)
	controls.set(&"steer", steer)
	controls.set(&"handbrake", 0.0)

	# Not moving although trying to: back up with the wheel the other way, then go again.
	if absf(speed) < 0.4 and throttle > 0.2:
		_still += dt
		if _still > 2.5:
			_still = 0.0
			_reversing = 1.8
			_reverse_steer = -signf(steer) if absf(steer) > 0.1 else 0.0
			stuck_count += 1
			stuck_changed.emit(stuck_count)
	else:
		_still = 0.0


## Moves a line sideways where it passes close to things standing at the kerb, the way a
## driver keeps to the middle of what is left of the road. `obstacles` are positions of
## parked vehicles; `clearance` is how far from their middles the line should stay.
static func keep_clear(points: PackedVector3Array, obstacles: Array[Vector3], clearance: float = 2.6, most: float = 1.1) -> PackedVector3Array:
	var push: PackedFloat32Array = PackedFloat32Array()
	push.resize(points.size())
	var sides: Array[Vector3] = []
	for i: int in points.size():
		var ahead: Vector3 = points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]
		ahead.y = 0.0
		ahead = ahead.normalized() if ahead.length() > 0.001 else Vector3.FORWARD
		var right: Vector3 = Vector3(-ahead.z, 0.0, ahead.x)
		sides.append(right)
		for obstacle: Vector3 in obstacles:
			var offset: Vector3 = obstacle - points[i]
			# Start moving over a couple of car lengths before reaching it.
			if absf(offset.dot(ahead)) > 9.0:
				continue
			var across: float = offset.dot(right)
			if absf(across) < clearance + 1.0:
				var want: float = -signf(across) * clampf(clearance - absf(across), 0.0, most)
				if absf(want) > absf(push[i]):
					push[i] = want
	# Begin each sidestep a few points early and hold it a few points late, counted along
	# the line so that it follows the street round a bend. Without this the easing below
	# has the line only part of the way over when the car reaches the first vehicle of a row.
	# It is not carried round a corner: sideways there is another street's sideways, and
	# the car would be set up for the turn on the wrong side of its lane.
	var held: PackedFloat32Array = PackedFloat32Array()
	held.resize(points.size())
	for i: int in points.size():
		for k: int in range(-HOLD, HOLD + 1):
			var j: int = clampi(i + k, 0, points.size() - 1)
			if absf(push[j]) > absf(held[i]) and sides[i].dot(sides[j]) > 0.9:
				held[i] = push[j]
	# Ease in and out of each sidestep over a few car lengths.
	var out: PackedVector3Array = PackedVector3Array()
	out.resize(points.size())
	for i: int in points.size():
		var total: float = 0.0
		var weight: float = 0.0
		for k: int in range(-4, 5):
			var j: int = clampi(i + k, 0, points.size() - 1)
			var w: float = 5.0 - absf(float(k))
			total += held[j] * w
			weight += w
		out[i] = points[i] + sides[i] * (total / weight)
	return out


## Moves the point of each sharp corner outwards, so that a car following the line swings
## wide into the turn instead of cutting across the pavement on the inside.
static func widen_corners(points: PackedVector3Array, amount: float = 1.3) -> PackedVector3Array:
	var out: PackedVector3Array = points.duplicate()
	for i: int in range(1, points.size() - 1):
		var back: Vector3 = points[i - 1] - points[i]
		var on: Vector3 = points[i + 1] - points[i]
		back.y = 0.0
		on.y = 0.0
		if back.length() < 0.05 or on.length() < 0.05:
			continue
		var turn: float = PI - back.normalized().angle_to(on.normalized())
		if turn < 0.5:
			continue
		var inward: Vector3 = back.normalized() + on.normalized()
		if inward.length() < 0.01:
			continue
		out[i] = points[i] - inward.normalized() * amount * clampf(turn / 1.5, 0.0, 1.0)
	return out
