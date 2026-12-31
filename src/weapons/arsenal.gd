extends Node
## What someone on foot is carrying, and the handling of whichever weapon is in their hands:
## bringing it up, firing it, the kick, reloading it and swapping it for another.
##
## It sits under a walker and reads the same controls. Shots are handed to `ballistics`,
## which flies them. Where the weapon is held is worked out here from the body and the
## view, so a shot leaves from where the muzzle really is and the figure can put its hands
## on the weapon wherever this says it is.

const Weapon := preload("res://src/weapons/weapon.gd")
const Schema := preload("res://src/weapons/weapon_schema.gd")
const WeaponModel := preload("res://src/weapons/weapon_model.gd")
const Ballistics := preload("res://src/weapons/ballistics.gd")

## The weapon in hand changed. `weapon` is null when the hands are empty.
signal switched(weapon: RefCounted)
## A round went off: where the muzzle was and which way the barrel pointed.
signal shot(weapon: RefCounted, muzzle: Vector3, direction: Vector3)
signal dry_fired(weapon: RefCounted)
## A stage of a reload: see `Weapon.reload_event`.
signal reload_stage(weapon: RefCounted, stage: StringName)

## How each weapon is held, in the body's own space (x right, y up, -z forward, origin at
## the feet). `turn` is degrees: x tips the muzzle up, y swings it to the left, z rolls the
## top of the weapon to the left.
const HOLDS: Dictionary = {
	"pistol": {
		"long": false,
		"carry_at": Vector3(0.265, 0.815, -0.05), "carry_turn": Vector3(-68.0, 0.0, 0.0),
		"aim_from_shoulders": Vector3(0.035, 0.13, -0.585),
		"reload_at": Vector3(0.11, 1.27, -0.31), "reload_turn": Vector3(26.0, 18.0, 32.0),
		"away_at": Vector3(0.24, 0.93, 0.03), "away_turn": Vector3(-88.0, 0.0, 0.0),
	},
	"rifle": {
		"long": true,
		"carry_at": Vector3(0.17, 1.08, -0.22), "carry_turn": Vector3(-28.0, 42.0, 14.0),
		"reload_at": Vector3(0.19, 1.13, -0.24), "reload_turn": Vector3(-8.0, 30.0, 34.0),
		"away_at": Vector3(0.16, 1.05, -0.12), "away_turn": Vector3(-62.0, 26.0, 10.0),
	},
	"shotgun": {
		"long": true,
		"carry_at": Vector3(0.17, 1.08, -0.22), "carry_turn": Vector3(-28.0, 42.0, 14.0),
		"reload_at": Vector3(0.18, 1.10, -0.24), "reload_turn": Vector3(-14.0, 28.0, -24.0),
		"away_at": Vector3(0.16, 1.05, -0.12), "away_turn": Vector3(-62.0, 26.0, 10.0),
	},
}
## Where the hollow of the right shoulder and the point midway between the shoulder
## joints are on a body standing straight.
const SHOULDER := Vector3(0.135, 1.455, -0.04)
const BETWEEN_SHOULDERS := Vector3(0.0, 1.44, 0.0)
## The body bends at the waist to look up and down: this share of the pitch, about this point.
const WAIST := Vector3(0.0, 1.05, 0.0)
const LEAN_SHARE := 0.34
const LEAN_MOST := 0.38
## Once fired or aimed, the weapon stays up this long before it is lowered again.
const STAY_UP := 1.3
const LOWER_TIME := 0.16
const AIM_REACH := 600.0

var walker: CharacterBody3D = null
var ballistics: Node3D = null
var weapons: Array[RefCounted] = []
## The weapon in hand, or null.
var current: RefCounted = null
## 0 carried, 1 up and on aim.
var raised: float = 0.0
## 0 to 1 while it is being reloaded, for the pose.
var reload_pose: float = 0.0
## 1 in hand, down to 0 while one weapon is put away and the next brought out.
var drawn: float = 1.0
## The point in the world the view is on, and the way the view points.
var aim_point: Vector3 = Vector3.ZERO
var view_direction: Vector3 = Vector3.FORWARD
## Gives the player's view as [origin, direction]. Without one, the eyes are used.
var view: Callable = Callable()
var rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _stay_up: float = 0.0
var _pulled: bool = false
var _owed: bool = false
var _kick: Vector2 = Vector2.ZERO
var _next: RefCounted = null
var _changing: bool = false
var _last: RefCounted = null
var _ray: PhysicsRayQueryParameters3D = null


func _ready() -> void:
	rng.seed = 0x50_48_4f
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.hit_back_faces = false


## Gives them the three test weapons, fully loaded, with nothing in hand.
func stock(owner_body: CharacterBody3D, range_of_fire: Node3D) -> void:
	walker = owner_body
	ballistics = range_of_fire
	for key: String in Schema.KEYS:
		var weapon: Weapon = Weapon.new()
		weapon.setup(key)
		weapon.dry.connect(func() -> void: dry_fired.emit(weapon))
		weapon.reload_event.connect(func(stage: StringName) -> void: reload_stage.emit(weapon, stage))
		weapons.append(weapon)
	if ballistics != null:
		ballistics.connect(&"struck", _on_struck)


func weapon_by_key(key: String) -> RefCounted:
	for weapon: Weapon in weapons:
		if weapon.key == key:
			return weapon
	return null


## Puts `weapon` in hand (null for empty hands), taking the time it takes to draw.
func take(weapon: RefCounted, at_once: bool = false) -> void:
	if weapon == current and not _changing:
		return
	if current != null:
		(current as Weapon).cancel_reload()
	_next = weapon
	_changing = true
	if at_once or current == null:
		_swap()
		if at_once:
			drawn = 1.0
			_changing = false


func select(index: int) -> void:
	if index >= 0 and index < weapons.size():
		take(weapons[index])


## What is in hand, or on its way there: a weapon, or null for empty hands.
func held() -> RefCounted:
	return _next if _changing else current


## The next weapon round (+1) or the one before (-1).
func cycle(step: int) -> void:
	if weapons.is_empty():
		return
	var index: int = weapons.find(held())
	if index < 0:
		# Empty hands: the last one used comes back out, or the first of them.
		take(_last if _last != null else weapons[0 if step > 0 else weapons.size() - 1])
		return
	take(weapons[posmod(index + step, weapons.size())])


## Puts the weapon away, or brings the last one out again.
func holster() -> void:
	if held() != null:
		take(null)
	elif _last != null:
		take(_last)
	elif not weapons.is_empty():
		take(weapons[0])


func reload() -> void:
	if current != null and not _changing:
		(current as Weapon).start_reload()


## The width of the cone a shot fired now would fall in, degrees.
func spread_now() -> float:
	if current == null:
		return 0.0
	return (current as Weapon).spread(_aimed(), _moving())


## How far the upper body leans to follow the view up or down, radians.
func torso_pitch() -> float:
	if walker == null:
		return 0.0
	return clampf(walker.look_pitch * LEAN_SHARE, -LEAN_MOST, LEAN_MOST) * maxf(raised, 0.0)


## Where the weapon in hand is, given where the body is. The figure passes the body's
## smoothed position; firing passes the one the physics has.
func weapon_transform(body: Transform3D) -> Transform3D:
	if current == null:
		return body
	var weapon: Weapon = current
	var hold: Dictionary = HOLDS.get(weapon.key, HOLDS["pistol"])
	var out: Transform3D = body * _local(hold["carry_at"], hold["carry_turn"])
	if raised > 0.001:
		out = out.interpolate_with(_aim_pose(body, weapon, hold), _ease(raised))
	if reload_pose > 0.001:
		out = out.interpolate_with(body * _local(hold["reload_at"], hold["reload_turn"]), _ease(reload_pose))
	if drawn < 0.999:
		out = (body * _local(hold["away_at"], hold["away_turn"])).interpolate_with(out, _ease(drawn))
	# The shove of a shot: back and up, gone in a fraction of a second.
	var punch: float = exp(-weapon.since_shot * 16.0) * raised
	if punch > 0.002:
		var jump: float = float(weapon.params["kick_up"])
		out = out * Transform3D(Basis(Vector3.RIGHT, deg_to_rad(minf(jump * 2.2, 9.0)) * punch), Vector3(0.0, 0.004, 0.03) * punch)
	return out


## Where the muzzle is and which way the barrel points for a shot fired now.
func muzzle_now() -> Array:
	var xf: Transform3D = weapon_transform(_body())
	var at: Vector3 = xf * (WeaponModel.points((current as Weapon).key)["muzzle"] as Vector3)
	return [at, _direction_to_aim(at)]


func _physics_process(dt: float) -> void:
	if walker == null or walker.seated:
		return
	_find_aim_point()
	var controls: RefCounted = walker.controls
	if _changing:
		_run_change(dt)
	if current == null:
		raised = move_toward(raised, 0.0, dt / LOWER_TIME)
		reload_pose = 0.0
		walker.squared_up = false
		_settle_kick(dt)
		return
	var weapon: Weapon = current
	var wants_up: bool = bool(controls.aim) or bool(controls.fire)
	var flat_out: bool = bool(controls.sprint) and (controls.move as Vector2).length() > 0.6 and not wants_up
	if wants_up:
		_stay_up = STAY_UP
	elif flat_out:
		# Sprinting brings it down at once.
		_stay_up = 0.0
	else:
		_stay_up = maxf(_stay_up - dt, 0.0)
	var up: bool = _stay_up > 0.0 and not weapon.reloading and not _changing
	var raise_time: float = maxf(float(weapon.params["raise_time"]), 0.02)
	raised = move_toward(raised, 1.0 if up else 0.0, dt / (raise_time if up else raise_time * 1.5))
	reload_pose = move_toward(reload_pose, 1.0 if weapon.reloading else 0.0, dt / 0.2)
	walker.squared_up = raised > 0.2 or wants_up

	# A pull made while it is still coming up is kept, so a quick tap from the carry still fires.
	var pulling: bool = bool(controls.fire)
	if pulling and not _pulled and not _changing:
		_owed = true
	_pulled = pulling
	var on_aim: bool = raised >= 0.92 and not _changing
	var trigger: bool = on_aim and (pulling or _owed)
	# A pull on an empty weapon, or to break off loading, does not have to wait for it to come up.
	if pulling and not _changing and (weapon.reloading or not weapon.chambered):
		trigger = true
	if trigger:
		_owed = false
		_stay_up = STAY_UP
	elif _owed:
		_stay_up = STAY_UP
	if weapon.update(dt, trigger):
		_fire(weapon)
	_settle_kick(dt)


# --- Firing --------------------------------------------------------------------------------

func _fire(weapon: Weapon) -> void:
	var body: Transform3D = _body()
	var xf: Transform3D = weapon_transform(body)
	var muzzle: Vector3 = xf * (WeaponModel.points(weapon.key)["muzzle"] as Vector3)
	var direction: Vector3 = _direction_to_aim(muzzle)
	# With the barrel through a wall or a car, the shot starts on the shooter's side of it.
	var chest: Vector3 = body * Vector3(0.0, 1.35, 0.0)
	_ray.collision_mask = Ballistics.MASK & ~Ballistics.LAYER_PEOPLE
	_ray.exclude = [walker.get_rid()]
	_ray.from = chest
	_ray.to = muzzle
	var blocked: Dictionary = walker.get_world_3d().direct_space_state.intersect_ray(_ray)
	var from: Vector3 = muzzle
	if not blocked.is_empty():
		from = (blocked["position"] as Vector3) - (muzzle - chest).normalized() * 0.04

	var p: Dictionary = weapon.params
	var speed: float = float(p["muzzle_velocity"])
	var kept: float = float(p["speed_kept"])
	# The sights are set so the shot lands on the mark at the zero range: the barrel is
	# tipped up by the drop over that distance.
	var zero: float = maxf(float(p["zero_range"]), 1.0)
	var lift: float = atan2(Ballistics.flight_to(zero, speed, kept)[1], zero)
	var side: Vector3 = direction.cross(Vector3.UP)
	side = side.normalized() if side.length_squared() > 1.0e-6 else Vector3.RIGHT
	var line: Vector3 = _within_cone(direction.rotated(side, lift), weapon.spread(_aimed(), _moving()), false)
	var pellets: int = maxi(int(float(p["pellets"])), 1)
	var streak: float = 0.16 if pellets > 1 else clampf(speed / 1600.0, 0.2, 0.5)
	for i: int in pellets:
		var each: Vector3 = line if pellets == 1 else _within_cone(line, float(p["pellet_spread"]), true)
		if ballistics != null:
			ballistics.call(&"launch", from, each, speed * rng.randf_range(0.99, 1.01), float(p["bullet_mass"]) / 1000.0,
				kept, float(p["reach"]), weapon, walker.get_rid(), streak)

	# The kick throws the view up and a little to one side; most of it settles back.
	var up: float = float(p["kick_up"]) * rng.randf_range(0.85, 1.15)
	var across: float = float(p["kick_side"]) * rng.randf_range(-1.0, 1.0)
	walker.turn_view(deg_to_rad(across), deg_to_rad(up))
	_kick += Vector2(across, up) * float(p["kick_settles"])
	_stay_up = STAY_UP
	shot.emit(weapon, muzzle, direction)


func _settle_kick(dt: float) -> void:
	if _kick.length_squared() < 1.0e-8:
		return
	var weapon: Weapon = current
	if weapon != null and weapon.since_shot < 0.09:
		return
	var rate: float = float(weapon.params["kick_recovery"]) if weapon != null else 12.0
	var step: Vector2 = _kick.limit_length(rate * dt)
	walker.turn_view(-deg_to_rad(step.x), -deg_to_rad(step.y))
	_kick -= step


## A direction somewhere inside a cone `width` degrees across round `direction`. Shots
## crowd towards the middle; `even` spreads them level, as shot pellets do.
func _within_cone(direction: Vector3, width: float, even: bool) -> Vector3:
	if width <= 0.0:
		return direction
	var half: float = deg_to_rad(width) * 0.5
	var out: float = half * (sqrt(rng.randf()) if even else rng.randf())
	var round_about: float = rng.randf() * TAU
	var side: Vector3 = direction.cross(Vector3.UP)
	side = side.normalized() if side.length_squared() > 1.0e-6 else Vector3.RIGHT
	var up: Vector3 = side.cross(direction)
	return (direction + (side * cos(round_about) + up * sin(round_about)) * tan(out)).normalized()


func _aimed() -> float:
	return raised if walker != null and bool(walker.controls.aim) else 0.0


func _moving() -> float:
	if walker == null:
		return 0.0
	return clampf(walker.speed / maxf(float(walker.params["jog_speed"]), 0.1), 0.0, 1.0)


# --- Where it points -----------------------------------------------------------------------

func _find_aim_point() -> void:
	var origin: Vector3 = walker.global_position + Vector3(0.0, 1.62, 0.0)
	var direction: Vector3 = walker.look_direction()
	if view.is_valid():
		var seen: Array = view.call()
		if seen.size() == 2:
			origin = seen[0]
			direction = seen[1]
	view_direction = direction
	# Start level with the body, so something between the camera and the player is not aimed at.
	var chest: Vector3 = walker.global_position + Vector3(0.0, 1.35, 0.0)
	var start: Vector3 = origin + direction * (maxf((chest - origin).dot(direction), 0.0) + 0.3)
	_ray.collision_mask = Ballistics.MASK & ~Ballistics.LAYER_PEOPLE
	_ray.exclude = [walker.get_rid()]
	_ray.from = start
	_ray.to = start + direction * AIM_REACH
	var hit: Dictionary = walker.get_world_3d().direct_space_state.intersect_ray(_ray)
	aim_point = hit["position"] if not hit.is_empty() else _ray.to


## The way the barrel should point from `muzzle` to be on the aiming mark.
func _direction_to_aim(muzzle: Vector3) -> Vector3:
	var to_mark: Vector3 = aim_point - muzzle
	var distance: float = to_mark.length()
	# Very close, or behind the muzzle: point the way the view points instead.
	if distance < 2.5 or (to_mark / distance).dot(view_direction) < 0.85:
		return view_direction
	return to_mark / distance


func _aim_pose(body: Transform3D, weapon: Weapon, hold: Dictionary) -> Transform3D:
	var points: Dictionary = WeaponModel.points(weapon.key)
	var lean: Basis = Basis(Vector3.RIGHT, clampf(walker.look_pitch * LEAN_SHARE, -LEAN_MOST, LEAN_MOST))
	var out: Transform3D = Transform3D.IDENTITY
	var direction: Vector3 = view_direction
	# Twice round: where the muzzle is depends on which way the weapon points, and the
	# other way about.
	for pass_number: int in 2:
		var look: Basis = Basis.looking_at(direction, Vector3.UP)
		var at: Vector3
		if bool(hold["long"]):
			var shoulder: Vector3 = body * (WAIST + lean * (SHOULDER - WAIST))
			at = shoulder - look * (points.get("stock", Vector3(0.0, 0.02, 0.33)) as Vector3)
		else:
			# Held out from the shoulders, so both arms reach it wherever it points, and it
			# stays in front of the eyes as it is raised and lowered.
			var between: Vector3 = body * (WAIST + lean * (BETWEEN_SHOULDERS - WAIST))
			at = between + look * (hold["aim_from_shoulders"] as Vector3)
		out = Transform3D(look, at)
		direction = _direction_to_aim(out * (points["muzzle"] as Vector3))
	return out


func _body() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, -walker.facing), walker.global_position)


static func _local(at: Vector3, turn: Vector3) -> Transform3D:
	var basis: Basis = Basis(Vector3.UP, deg_to_rad(turn.y)) * Basis(Vector3.RIGHT, deg_to_rad(turn.x)) * Basis(Vector3.BACK, deg_to_rad(turn.z))
	return Transform3D(basis, at)


static func _ease(t: float) -> float:
	return smoothstep(0.0, 1.0, t)


# --- Changing weapon -----------------------------------------------------------------------

func _run_change(dt: float) -> void:
	if current != _next:
		drawn = move_toward(drawn, 0.0, dt / LOWER_TIME)
		raised = move_toward(raised, 0.0, dt / LOWER_TIME)
		if drawn <= 0.0:
			_swap()
		return
	var draw_time: float = maxf(float((current as Weapon).params["draw_time"]), 0.02) if current != null else 0.02
	drawn = move_toward(drawn, 1.0, dt / draw_time)
	if drawn >= 1.0:
		_changing = false


func _swap() -> void:
	if current != null:
		_last = current
	current = _next
	drawn = 0.0
	raised = 0.0
	reload_pose = 0.0
	_stay_up = 0.0
	_owed = false
	if current == null:
		drawn = 1.0
		_changing = false
	switched.emit(current)


func _on_struck(hit: Dictionary) -> void:
	var weapon: Object = hit.get("weapon", null)
	if weapon != null and weapons.has(weapon):
		(weapon as Weapon).note_hit(hit)
