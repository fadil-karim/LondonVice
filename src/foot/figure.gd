extends Node3D
## The body that is seen walking about: the pilot model, posed in code every drawn frame.
##
## There are no recorded animations. The walker says how fast it is going, where in its
## stride it is and where it is looking; the arsenal says where the weapon is. From those
## this works out where each foot is, how the hips ride and turn, how the arms swing or
## where the hands close on the weapon, and bends each limb to fit.
##
## A foot on the ground is held at the spot in the world where it came down until the
## stride lifts it again, so it cannot skate. The heel comes up as far as the leg behind
## needs to stay on its toe, the hips come down as far as the leg in front needs to reach,
## and standing still the feet take a short step when the body has turned or stopped too
## far from them. With a weapon up the body keeps facing where it aims, so going sideways
## the hips and feet turn part of the way towards where they are going, and going
## backwards each foot reaches behind and lands toes first.
##
## Everything is worked out in the model's own space, which is the body's: x to the right,
## y up, forward along -z, the origin on the ground between the feet. Angles are radians.
## How the stride looks (steps a minute, lean, bob) comes from res://handling/foot.json.

const WeaponView := preload("res://src/weapons/weapon_view.gd")
const WeaponModel := preload("res://src/weapons/weapon_model.gd")

## The pilot, modelled in Blender by tools/blender/figure.py.
const MODEL := "res://assets/characters/pilot/pilot.glb"

const LEFT := 0
const RIGHT := 1
const SIDE: Array[float] = [-1.0, 1.0]
const FORWARD := Vector3(0.0, 0.0, -1.0)

## The boot, from the ankle: the toe it rolls off, the heel it lands on, and how high the
## ankle is with the sole flat.
const TOE_AHEAD := 0.20
const HEEL_BACK := 0.075
const ANKLE_UP := 0.09
## As far as a heel lifts before the foot has to leave the ground, and as far as the
## toes lift when the foot is left in front of a body walking backwards.
const HEEL_MOST := 1.3
const TOES_MOST := 0.7
## A foot in the air keeps this far above the ground.
const CLEAR := 0.012
## Stepping sideways with a weapon up, the hips and the feet turn this share of the way
## towards the way they are going, so the legs can stride instead of shuffling.
const HIPS_SWING := 0.5
const FEET_SWING := 0.85
## Past this angle off straight ahead they are walking backwards.
const BACKWARDS_FROM := 1.75
## Legs are never drawn quite straight: this share of their length is as far as they reach.
const LEG_REACH := 0.9985
## Feet stand a little wider than the hips, toes turned out.
const STANCE_WIDTH := 1.12
const TOE_OUT := 0.10
## Standing, a foot this far from where it belongs (metres), or turned this far (radians),
## takes a step to put itself right.
const STEP_WHEN_OFF := 0.12
const STEP_WHEN_TURNED := 0.35
## A foot on the ground turns with the body once the body has turned this far past it.
const SWIVEL_MOST := 0.55
## A foot left this far behind a standing body comes up on its toe until it steps in.
const LEFT_BEHIND := 0.22
## As far as the hips sink to let a leg reach its foot.
const HIPS_SINK_MOST := 0.11
## Below this speed the feet shuffle into place instead of striding.
const STRIDE_FROM := 0.3
## A foot on the ground that its leg falls this far short of has been left behind by a
## change of direction; it takes this long to catch up.
const OUT_OF_REACH := 0.035
const CATCH_UP := 0.12

## What a foot is doing.
const DOWN := 0
const SWING := 1
const STEP := 2
const AIR := 3

## How the right hand sits on each grip: how far the grip is raked back (degrees) and
## where the middle of the hand goes, from the weapon's origin.
const GRIPS: Dictionary = {
	"pistol": {"rake": 17.0, "at": Vector3(0.0, -0.004, 0.002)},
	"rifle": {"rake": 15.0, "at": Vector3(0.0, -0.012, 0.004)},
	"shotgun": {"rake": 18.0, "at": Vector3(0.0, -0.012, 0.004)},
}
## How the left hand takes hold: under the fore-end of a long gun (rolled round it by
## `roll` degrees so the arm comes up from below), or wrapped round the other hand.
## `shift` moves it off the point the model marks.
const SUPPORT: Dictionary = {
	"pistol": {"under": false, "turn": Vector3(-14.0, -46.0, -10.0), "shift": Vector3(-0.012, -0.004, -0.016)},
	"rifle": {"under": true, "roll": 32.0, "shift": Vector3(-0.004, -0.008, 0.035)},
	"shotgun": {"under": true, "roll": 32.0, "shift": Vector3(-0.004, -0.012, 0.075)},
}
## How far the chest turns away from the target with a long gun in the shoulder, and with
## a pistol held out in both hands.
const BLADE_LONG := 0.44
const BLADE_SHORT := 0.10
## Where a fresh magazine or shell comes from: a pouch on the left hip.
const POUCH := Vector3(-0.20, 1.02, -0.05)

var walker: CharacterBody3D = null
var arsenal: Node = null
var weapon_view: Node3D = null
var skeleton: Skeleton3D = null
## True when the model was found; without it a plain shape stands in.
var modelled: bool = false

# --- What the last pose worked out, for the checks -------------------------------------------
## Whether each foot is held to the ground, where its toe and heel are in the world, and
## whether it is still on its heel with the toes up (the moment after it lands).
var planted: Array[bool] = [true, true]
var toe_world: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var heel_world: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var on_heel: Array[bool] = [false, false]
## The lowest point of each boot, in the body's space.
var sole_low: Array[float] = [0.0, 0.0]
## How far each palm is from where it should be holding (metres), or -1 if it holds nothing.
var grip_error: Array[float] = [-1.0, -1.0]
## The bend at each knee and elbow, radians (0 is straight): left knee, right knee, left
## elbow, right elbow.
var bends: Array[float] = [0.0, 0.0, 0.0, 0.0]
## Which way each knee points, as a share of straight ahead (1) against sideways (0).
var knee_ahead: Array[float] = [1.0, 1.0]
## How far each leg fell short of where its foot was wanted (metres). A foot held to the
## ground that the leg cannot reach would hang in the air on the end of a straight leg.
var leg_short: Array[float] = [0.0, 0.0]
## Height of the hips above the ground.
var hip_height: float = 0.98

var _index: Dictionary = {}
var _parent: PackedInt32Array = PackedInt32Array()
var _rest: Array[Transform3D] = []
var _local_rest: Array[Transform3D] = []
var _fix: Array[Basis] = []
var _g: Array[Transform3D] = []
var _palm: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY]
var _upper_arm: float = 0.30
var _forearm: float = 0.26
var _thigh: float = 0.43
var _shin: float = 0.41
var _hip_joint: Array[Vector3] = [Vector3(-0.09, -0.05, 0.0), Vector3(0.09, -0.05, 0.0)]

var _speed: float = 0.0
var _travel: Vector3 = FORWARD
var _drift: Vector3 = FORWARD
var _moving: float = 0.0
var _air: float = 0.0
var _dip: float = 0.0
var _dip_speed: float = 0.0
var _push: float = 0.0
var _turning: float = 0.0
var _last_speed: float = 0.0
var _last_facing: float = 0.0
var _hold: Array[float] = [0.0, 0.0]
var _long: float = 0.0
var _time: float = 0.0
var _hip_y: float = -1.0
var _stage: StringName = &""
var _stage_age: float = 10.0
var _stage_from: Vector3 = Vector3.ZERO
var _hand_at: Vector3 = Vector3.ZERO
var _carrying_fresh: bool = false

# Each foot: what it is doing, where it is held in the world, and where it set off from.
var _mode: Array[int] = [DOWN, DOWN]
var _lock: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _lock_yaw: Array[float] = [0.0, 0.0]
var _ankle: Array[Vector3] = [Vector3(-0.1, ANKLE_UP, 0.0), Vector3(0.1, ANKLE_UP, 0.0)]
var _floor: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _pitch: Array[float] = [0.0, 0.0]
var _yaw: Array[float] = [0.0, 0.0]
var _from: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _from_pitch: Array[float] = [0.0, 0.0]
var _from_yaw: Array[float] = [0.0, 0.0]
var _from_part: Array[float] = [0.0, 0.0]
var _part: Array[float] = [0.0, 0.0]
var _step_time: Array[float] = [0.2, 0.2]
var _bearing: Array[bool] = [true, true]
var _rolling: Array[bool] = [false, false]
var _least: Array[float] = [0.0, 0.0]
var _strike: Array[float] = [0.0, 0.0]
var _swing: float = 0.0
var _settle_wait: float = 0.0
var _last_origin: Vector3 = Vector3(INF, INF, INF)


func _ready() -> void:
	_build()


## Follows `body` and holds whatever `carried` (an Arsenal) has in hand.
func setup(body: CharacterBody3D, carried: Node) -> void:
	walker = body
	arsenal = carried
	_last_facing = walker.facing
	walker.connect(&"landed", _on_landed)
	walker.connect(&"jumped", func() -> void: _dip_speed = 0.35)
	weapon_view = WeaponView.new()
	weapon_view.name = "WeaponView"
	add_child(weapon_view)
	weapon_view.call(&"watch", arsenal, walker)
	arsenal.connect(&"reload_stage", _on_reload_stage)
	arsenal.connect(&"switched", func(_weapon: RefCounted) -> void:
		_stage = &""
		_carrying_fresh = false)


## Where the eyes are in the world right now.
func eye_position() -> Vector3:
	if skeleton == null or _g.is_empty():
		return global_transform * Vector3(0.0, 1.68, -0.097)
	return get_global_transform_interpolated() * (_g[_index[&"head"]] * Vector3(0.0, 0.09, -0.097))


## Where a joint is in the body's own space, as last posed.
func joint(bone: StringName) -> Vector3:
	return _g[_index[bone]].origin if _index.has(bone) else Vector3.ZERO


func _process(delta: float) -> void:
	if walker == null or not is_visible_in_tree():
		return
	_time += delta
	var body: Transform3D = get_global_transform_interpolated()
	_follow(delta)
	if skeleton == null:
		if weapon_view != null and arsenal != null:
			weapon_view.global_transform = arsenal.call(&"weapon_transform", body)
		return
	_pose(body, delta)


# =============================================================================================
# What the body is doing, smoothed for the eye
# =============================================================================================

func _follow(delta: float) -> void:
	var quick: float = 1.0 - exp(-14.0 * delta)
	_speed = lerpf(_speed, walker.speed, quick)
	var local: Vector2 = walker.move_local
	if local.length() > 0.2:
		# The way they are going comes round smoothly. Turned straight back on itself it
		# has nothing to come round through, so it is eased without being stretched back
		# to full length each time: that way it passes through nothing and comes out
		# facing the new way, instead of being pulled back to the old one for ever.
		var heading: Vector3 = Vector3(local.x, 0.0, -local.y).normalized()
		_drift = _drift.lerp(heading, 1.0 - exp(-10.0 * delta))
		if _drift.length_squared() > 1.0e-4:
			_travel = _drift.normalized()
	_moving = move_toward(_moving, 1.0 if walker.speed > STRIDE_FROM else 0.0, delta / 0.22)
	_air = move_toward(_air, 0.0 if walker.grounded else 1.0, delta / (0.09 if walker.grounded else 0.14))
	# A landing sinks the hips and they spring back.
	_dip_speed += (-170.0 * _dip - 22.0 * _dip_speed) * delta
	_dip = clampf(_dip + _dip_speed * delta, -0.16, 0.05)
	# Leaning into speeding up, back when stopping, and into a turn.
	if delta > 0.0:
		var gaining: float = clampf((walker.speed - _last_speed) / delta, -30.0, 30.0)
		_push = lerpf(_push, gaining, 1.0 - exp(-6.0 * delta))
		var swing: float = wrapf(walker.facing - _last_facing, -PI, PI) / delta
		_turning = lerpf(_turning, clampf(swing, -8.0, 8.0) * walker.speed, 1.0 - exp(-7.0 * delta))
	_last_speed = walker.speed
	_last_facing = walker.facing
	var weapon: RefCounted = arsenal.get(&"current") if arsenal != null else null
	var drawn: float = float(arsenal.get(&"drawn")) if arsenal != null else 0.0
	_hold[RIGHT] = move_toward(_hold[RIGHT], 1.0 if weapon != null else 0.0, delta / 0.12)
	var two_handed: float = 0.0
	var is_long: bool = false
	if weapon != null:
		is_long = bool((SUPPORT.get(str(weapon.get(&"key")), SUPPORT["pistol"]) as Dictionary)["under"])
		if is_long:
			two_handed = smoothstep(0.25, 0.8, drawn)
		else:
			two_handed = maxf(smoothstep(0.3, 0.85, float(arsenal.get(&"raised"))), smoothstep(0.0, 0.6, float(arsenal.get(&"reload_pose"))))
	_hold[LEFT] = move_toward(_hold[LEFT], two_handed, delta / 0.14)
	_long = move_toward(_long, 1.0 if is_long else 0.0, delta / 0.2)
	_stage_age += delta
	_settle_wait = maxf(_settle_wait - delta, 0.0)
	# Which way the hips and feet are turned to walk: towards where they are going, or,
	# going backwards, away from it.
	var turned: float = 0.0
	if walker.speed > STRIDE_FROM:
		var bearing: float = atan2(_travel.x, -_travel.z)
		turned = bearing if absf(bearing) <= BACKWARDS_FROM else bearing - PI * signf(bearing)
	# It never goes past a quarter turn or so either way, and changes sides through
	# straight ahead, so it is eased as a plain number, not as an angle that wraps.
	_swing = lerpf(_swing, turned, 1.0 - exp(-9.0 * delta))


func _on_landed(drop_speed: float) -> void:
	_dip_speed = -minf(drop_speed * 0.22, 1.5)


func _on_reload_stage(weapon: RefCounted, stage: StringName) -> void:
	if arsenal == null or weapon != arsenal.get(&"current"):
		return
	_stage = stage
	_stage_age = 0.0
	_stage_from = _hand_at
	if stage == &"mag_out":
		_carrying_fresh = true
	elif stage == &"mag_in" or stage == &"done":
		_carrying_fresh = false


# =============================================================================================
# The pose
# =============================================================================================

func _pose(body: Transform3D, delta: float) -> void:
	var p: Dictionary = walker.params
	var walk: float = float(p["walk_speed"])
	var jog: float = float(p["jog_speed"])
	var sprint: float = float(p["sprint_speed"])
	var run: float = smoothstep(walk * 1.12, jog * 0.92, _speed)
	var flat_out: float = smoothstep(jog * 1.05, sprint, _speed)
	var phase: float = walker.gait_phase
	var raised: float = float(arsenal.get(&"raised")) if arsenal != null else 0.0
	var reloading: float = float(arsenal.get(&"reload_pose")) if arsenal != null else 0.0
	var weapon: RefCounted = arsenal.get(&"current") if arsenal != null else null
	var key: String = str(weapon.get(&"key")) if weapon != null else ""
	var steady: float = 1.0 - 0.7 * raised
	var forwardness: float = clampf(-_travel.z, 0.0, 1.0)
	var ready: float = raised * _long

	# --- Hips: where they would be with nothing holding them down -----------------------------
	var hips: int = _index[&"hips"]
	var bob_half: float = float(p["bob"]) / 2000.0 * steady
	# Walking, the legs set the rise and fall themselves; running adds a bounce at each landing.
	var bob: float = -bob_half * cos(TAU * (2.0 * phase - 0.36)) * _moving * run
	var sway: float = -lerpf(0.020, 0.008, run) * sin(TAU * phase) * _moving * steady
	var hip_yaw: float = -deg_to_rad(lerpf(5.0, 9.0, run)) * cos(TAU * phase) * _moving * forwardness * steady
	var hip_roll: float = -deg_to_rad(lerpf(3.0, 2.0, run)) * sin(TAU * phase) * _moving * steady
	var lean: float = deg_to_rad(float(p["lean"])) * pow(clampf(_speed / sprint, 0.0, 1.0), 1.3) * forwardness
	lean += deg_to_rad(clampf(_push * 0.9, -7.0, 9.0)) * forwardness
	lean *= 1.0 - 0.8 * raised
	var bank: float = -deg_to_rad(clampf(_turning * 1.3, -12.0, 12.0)) * (1.0 - 0.7 * raised)
	var breath: float = sin(_time * 1.6) * (1.0 - _moving)
	var aim_pitch: float = float(arsenal.call(&"torso_pitch")) if arsenal != null else 0.0
	var blade: float = -(BLADE_LONG * _long + BLADE_SHORT * (1.0 - _long)) * raised
	# Looking somewhere the body is not facing turns the head, and the shoulders a little.
	var look_away: float = clampf(wrapf(walker.look_yaw - walker.facing, -PI, PI), -1.25, 1.25)
	var look_up: float = clampf(walker.look_pitch, -0.9, 0.9)
	# A runner sits lower on bent legs, and so does anyone behind a raised weapon.
	var crouch: float = 0.002 + lerpf(0.0, 0.045, run) * _moving + 0.014 * flat_out * _moving + 0.014 * raised
	var hip_at: Vector3 = _rest[hips].origin + Vector3(sway, -crouch + bob + _dip, 0.12 * _rest[hips].origin.y * sin(lean))
	var hip_turn: Basis = Basis(Vector3.UP, hip_yaw + blade * 0.35 - _swing * HIPS_SWING) * Basis(Vector3.BACK, hip_roll + bank * 0.5) * Basis(Vector3.RIGHT, -lean * 0.45)

	# --- Feet, then how low the hips have to come for the legs to reach them ------------------
	_place_feet(body, delta, phase, run, flat_out, raised)
	var reach: float = (_thigh + _shin) * LEG_REACH
	var lowest: float = hip_at.y
	for side: int in 2:
		if not _bearing[side]:
			continue
		var offset: Vector3 = hip_turn * _hip_joint[side]
		var across: float = Vector2(_ankle[side].x - hip_at.x - offset.x, _ankle[side].z - hip_at.z - offset.z).length_squared()
		lowest = minf(lowest, _ankle[side].y + sqrt(maxf(reach * reach - across, 0.0)) - offset.y)
	lowest = maxf(lowest, hip_at.y - HIPS_SINK_MOST)
	_hip_y = lowest if _hip_y < 0.0 else lerpf(_hip_y, lowest, 1.0 - exp(-45.0 * delta))
	hip_at.y = _hip_y
	hip_height = hip_at.y
	_g[hips] = Transform3D(hip_turn * _rest[hips].basis, hip_at)
	# A foot the body has passed over comes up onto its toe as far as its leg needs. One
	# left in front of a body going backwards comes up onto its heel instead.
	for side: int in 2:
		if not _rolling[side]:
			continue
		var socket: Vector3 = hip_at + hip_turn * _hip_joint[side]
		var turn: Basis = Basis(Vector3.UP, _yaw[side])
		var body_ahead: bool = (socket - _floor[side]).dot(turn * FORWARD) >= -0.03
		var lifted: float = _least[side] if body_ahead else 0.0
		if socket.distance_to(_floor[side] + turn * _boot(lifted)) > reach:
			var short: float = lifted
			var enough: float = HEEL_MOST if body_ahead else -TOES_MOST
			if socket.distance_to(_floor[side] + turn * _boot(enough)) < reach:
				for i: int in 12:
					var middle: float = (short + enough) * 0.5
					if socket.distance_to(_floor[side] + turn * _boot(middle)) > reach:
						short = middle
					else:
						enough = middle
			lifted = enough
		_pitch[side] = lifted
		_ankle[side] = _floor[side] + turn * _boot(lifted)

	# --- Spine, chest, head ---------------------------------------------------------------------
	var counter: float = -hip_yaw * 0.9
	var forward_lean: float = lean + deg_to_rad(4.0) * raised * (1.0 - _long) + deg_to_rad(7.0) * ready
	var upper: Basis = Basis(Vector3.RIGHT, aim_pitch) * Basis(Vector3.UP, blade * 0.8 + counter * 0.5 + look_away * 0.12 * (1.0 - raised)) * Basis(Vector3.BACK, bank * 0.8) * Basis(Vector3.RIGHT, -forward_lean * 0.75)
	var chest_turn: Basis = Basis(Vector3.RIGHT, aim_pitch) * Basis(Vector3.UP, blade + counter + look_away * 0.22 * (1.0 - raised)) * Basis(Vector3.BACK, bank) * Basis(Vector3.RIGHT, -forward_lean + deg_to_rad(0.5) * breath)
	_chain(&"spine", upper)
	_chain(&"chest", chest_turn)
	# The head looks where the view looks. Behind a long gun the neck cranes forward and
	# over, and the head comes down onto the stock.
	var head_yaw: float = look_away * (1.0 - raised) * 0.85
	var head_pitch: float = look_up * lerpf(0.7, 1.0, raised)
	var gaze: Basis = Basis(Vector3.UP, -head_yaw) * Basis(Vector3.RIGHT, head_pitch)
	var head_turn: Basis = gaze * Basis(Vector3.BACK, -0.26 * ready) * Basis(Vector3.RIGHT, -0.06 * ready)
	var neck_turn: Basis = Basis(chest_turn.get_rotation_quaternion().slerp(gaze.get_rotation_quaternion(), 0.45))
	neck_turn = neck_turn * Basis(Vector3.BACK, -0.40 * ready) * Basis(Vector3.RIGHT, -0.50 * ready - 0.12 * raised * (1.0 - _long))
	_chain(&"neck", neck_turn)
	_chain(&"head", head_turn)

	# --- Legs -------------------------------------------------------------------------------
	for side: int in 2:
		var thigh: int = _index[&"thigh_l" if side == LEFT else &"thigh_r"]
		var shin: int = _index[&"shin_l" if side == LEFT else &"shin_r"]
		var foot: int = _index[&"foot_l" if side == LEFT else &"foot_r"]
		var socket: Vector3 = _g[hips] * _local_rest[thigh].origin
		# The knee points the way the toes point, and a touch outwards.
		var toes: Vector3 = Basis(Vector3.UP, _yaw[side]) * FORWARD
		var knee_way: Vector3 = toes + Vector3(SIDE[side] * 0.06, 0.0, 0.0)
		var bent: Array = _two_bones(socket, _ankle[side], _thigh, _shin, knee_way)
		var knee: Vector3 = bent[0]
		var ankle: Vector3 = bent[1]
		var bend_way: Vector3 = bent[2]
		leg_short[side] = ankle.distance_to(_ankle[side])
		if _mode[side] == SWING:
			# A foot in the air hangs square to its shin, then comes up to land on its heel.
			var down_shin: Vector3 = (ankle - knee).normalized()
			var hanging: float = atan2(-down_shin.dot(toes), -down_shin.y) * 0.9
			var along: float = _part[side]
			var tipped: float = lerpf(_from_pitch[side], hanging, smoothstep(0.0, 0.3, along))
			_pitch[side] = lerpf(tipped, -_strike[side], smoothstep(0.62, 1.0, along))
		if _mode[side] != DOWN:
			# Off the ground, neither the toe nor the heel dips back into it.
			var room: float = ankle.y - CLEAR
			_pitch[side] = clampf(_pitch[side], -_tip_most(room, HEEL_BACK), _tip_most(room, TOE_AHEAD))
		_g[thigh] = Transform3D(_frame(knee - socket, bend_way) * _fix[thigh], socket)
		_g[shin] = Transform3D(_frame(ankle - knee, bend_way) * _fix[shin], knee)
		var foot_turn: Basis = Basis(Vector3.UP, _yaw[side]) * Basis(Vector3.RIGHT, -_pitch[side])
		_g[foot] = Transform3D(foot_turn * _rest[foot].basis, ankle)
		bends[side] = float(bent[3])
		var knee_flat: Vector2 = Vector2(bend_way.x, bend_way.z)
		knee_ahead[side] = knee_flat.normalized().dot(Vector2(toes.x, toes.z)) if knee_flat.length_squared() > 1.0e-6 else 1.0
		var toe: Vector3 = ankle + foot_turn * Vector3(0.0, -ANKLE_UP, -TOE_AHEAD)
		var heel: Vector3 = ankle + foot_turn * Vector3(0.0, -ANKLE_UP, HEEL_BACK)
		sole_low[side] = minf(toe.y, heel.y)
		toe_world[side] = body * toe
		heel_world[side] = body * heel
		on_heel[side] = _pitch[side] < 0.0
		planted[side] = _mode[side] == DOWN

	# --- The weapon -----------------------------------------------------------------------------
	var weapon_at: Transform3D = body
	var held: Transform3D = Transform3D.IDENTITY
	if arsenal != null and weapon != null:
		weapon_at = arsenal.call(&"weapon_transform", body)
		held = body.affine_inverse() * weapon_at
		# Carried, not aimed, it rides with the body: up and down with the hips, and in
		# one hand it swings with the arm.
		var loose: float = (1.0 - raised) * (1.0 - reloading) * float(arsenal.get(&"drawn"))
		if loose > 0.001:
			var ride: Transform3D = Transform3D(Basis.IDENTITY, Vector3(sway * 0.6, (hip_at.y - _rest[hips].origin.y) * 0.8, 0.0) * loose)
			if _long < 0.5:
				var pivot: Vector3 = _rest[_index[&"upper_arm_r"]].origin
				var swung: float = _arm_swing(RIGHT, phase, run, flat_out) * 0.5 * loose
				ride = ride * Transform3D(Basis.IDENTITY, pivot) * Transform3D(Basis(Vector3.RIGHT, swung), Vector3.ZERO) * Transform3D(Basis.IDENTITY, -pivot)
			held = ride * held
			weapon_at = body * held
	if weapon_view != null:
		weapon_view.global_transform = weapon_at

	# --- Arms ----------------------------------------------------------------------------------
	var chest: int = _index[&"chest"]
	for side: int in 2:
		var collar: int = _index[&"shoulder_l" if side == LEFT else &"shoulder_r"]
		var upper_arm: int = _index[&"upper_arm_l" if side == LEFT else &"upper_arm_r"]
		var forearm: int = _index[&"forearm_l" if side == LEFT else &"forearm_r"]
		var hand: int = _index[&"hand_l" if side == LEFT else &"hand_r"]
		var collar_at: Vector3 = _g[chest] * _local_rest[collar].origin
		var shoulder: Vector3 = collar_at + chest_turn * (_rest[upper_arm].origin - _rest[collar].origin)
		# The arm swinging free.
		var free: Array = _free_arm(side, shoulder, chest_turn, phase, run, flat_out)
		var wrist: Vector3 = free[0]
		var hand_turn: Basis = free[1]
		var elbow_way: Vector3 = free[2]
		grip_error[side] = -1.0
		var want: Transform3D = Transform3D.IDENTITY
		var share: float = 0.0
		if _hold[side] > 0.001 and weapon != null:
			# The hand on the weapon: the palm goes where the weapon says it is held.
			want = held * (_firing_grip(key) if side == RIGHT else _support_grip(key, held))
			var on_weapon: Transform3D = want * _palm[side].affine_inverse()
			share = smoothstep(0.0, 1.0, _hold[side])
			wrist = wrist.lerp(on_weapon.origin, share)
			hand_turn = Basis(hand_turn.get_rotation_quaternion().slerp(on_weapon.basis.get_rotation_quaternion(), share))
			var held_elbow: Vector3 = chest_turn * (Vector3(0.62, -0.70, 0.30) if side == RIGHT else Vector3(-0.30, -0.95, 0.10))
			elbow_way = elbow_way.lerp(held_elbow, share)
		# The shoulder comes forward to meet a long reach, and up behind a gun's butt.
		var shift: Vector3 = Vector3.ZERO
		var to_wrist: Vector3 = wrist - shoulder
		var far: float = to_wrist.length() - (_upper_arm + _forearm) * 0.86
		if far > 0.0 and share > 0.0:
			shift = to_wrist.normalized() * minf(far, 0.055) * share
		if side == RIGHT:
			shift += chest_turn * Vector3(-0.004, 0.026, -0.022) * ready
		var rest_arm: Vector3 = chest_turn * (_rest[upper_arm].origin - _rest[collar].origin)
		var swung_collar: Basis = Basis(Quaternion(rest_arm.normalized(), (rest_arm + shift).normalized()))
		_g[collar] = Transform3D(swung_collar * chest_turn * _rest[collar].basis, collar_at)
		shoulder = _g[collar] * _local_rest[upper_arm].origin
		var bent: Array = _two_bones(shoulder, wrist, _upper_arm, _forearm, elbow_way)
		var elbow: Vector3 = bent[0]
		var reached: Vector3 = bent[1]
		var bend_way: Vector3 = bent[2]
		_g[upper_arm] = Transform3D(_frame(elbow - shoulder, bend_way) * _fix[upper_arm], shoulder)
		_g[forearm] = Transform3D(_frame(reached - elbow, bend_way) * _fix[forearm], elbow)
		_g[hand] = Transform3D(hand_turn, reached)
		bends[2 + side] = float(bent[3])
		if _hold[side] > 0.999 and weapon != null:
			grip_error[side] = (_g[hand] * _palm[side].origin).distance_to(want.origin)
		if side == LEFT:
			_hand_at = (held.affine_inverse() * (_g[hand] * _palm[side])).origin if weapon != null else Vector3.ZERO

	# The fresh magazine rides in the left hand on its way to the weapon.
	if weapon_view != null and weapon != null:
		var in_hand: bool = _carrying_fresh and _stage == &"mag_out" and _stage_age > 0.3
		weapon_view.call(&"carry_magazine", in_hand, body * (_g[_index[&"hand_l"]] * _palm[LEFT]))

	# --- Hand the pose to the skeleton --------------------------------------------------------
	for bone: int in _g.size():
		var parent: int = _parent[bone]
		var local: Transform3D = _g[bone] if parent < 0 else _g[parent].affine_inverse() * _g[bone]
		skeleton.set_bone_pose_position(bone, local.origin)
		skeleton.set_bone_pose_rotation(bone, local.basis.get_rotation_quaternion())


## Turns one bone of the spine: it stays joined to the one below and takes `turn`.
func _chain(name_of: StringName, turn: Basis) -> void:
	var bone: int = _index[name_of]
	var parent: int = _parent[bone]
	_g[bone] = Transform3D(turn * _rest[bone].basis, _g[parent] * _local_rest[bone].origin)


# =============================================================================================
# Feet
# =============================================================================================

## Works out where each ankle is and which way each foot points, in the body's space.
func _place_feet(body: Transform3D, delta: float, phase: float, run: float, flat_out: float, raised: float) -> void:
	var inverse: Transform3D = body.affine_inverse()
	var turned: float = body.basis.get_euler().y
	# Put down somewhere else (out of the car, by a test): the feet go with the body.
	if body.origin.distance_to(_last_origin) > 0.9:
		for side: int in 2:
			_pitch[side] = 0.0
			_plant(side, body, _home(side, raised), _home_yaw(side, raised))
	_last_origin = body.origin

	var striding: bool = walker.grounded and walker.speed > STRIDE_FROM
	var stride_time: float = 120.0 / maxf(walker.cadence, 40.0)
	# The feet's own frame, turned towards the way they are going.
	var feet_turn: float = -_swing * FEET_SWING
	var fore_all: float = _travel.dot(Basis(Vector3.UP, feet_turn) * FORWARD)
	# The share of the stride a foot spends on the ground: most of it at a walk, under a third at a sprint.
	var duty: float = lerpf(lerpf(0.62, 0.40, run), 0.30, flat_out)
	# How far the body travels over a foot while it is down, and how far ahead it lands:
	# less far when the foot is reaching behind a body going backwards.
	var travel: float = _speed * duty * stride_time
	var lead_most: float = lerpf(0.32, 0.33, run) - 0.02 * flat_out
	lead_most = lerpf(0.27, lead_most, clampf(fore_all + 1.0, 0.0, 1.0))
	var lead: float = minf(travel * 0.5 + 0.015, lead_most)
	# A foot is not left further behind than its leg can follow. If the stride asks for
	# more, the foot leaves the ground sooner.
	var hip_up: float = (_hip_y if _hip_y > 0.0 else _rest[_index[&"hips"]].origin.y) + _hip_joint[LEFT].y
	var left_most: float = _left_behind_most((_thigh + _shin) * LEG_REACH, hip_up, fore_all) - 0.06
	if travel - lead > left_most:
		travel = lead + left_most
		duty = clampf(travel / maxf(_speed * stride_time, 0.01), 0.2, duty)
	var strike_most: float = deg_to_rad(lerpf(16.0, 5.0, run)) * clampf(travel / 0.5, 0.0, 1.0)
	# At a run the feet land nearer one line.
	var width: float = lerpf(STANCE_WIDTH, 0.55, run)
	var most_off: float = 1.0
	var steps_next: int = -1
	for side: int in 2:
		_bearing[side] = false
		_rolling[side] = false
		var hip_x: float = _hip_joint[side].x
		var home: Vector3 = _home(side, raised)
		var home_yaw: float = _home_yaw(side, raised)
		if not walker.grounded:
			# In the air the legs gather under the body, one ahead of the other, and reach
			# down again as the ground comes up.
			_mode[side] = AIR
			var falling: float = smoothstep(0.5, -3.0, walker.velocity.y)
			var tucked: Vector3 = Vector3(hip_x * 0.9, lerpf(0.36, 0.14, falling), -0.16 if side == LEFT else 0.14)
			var ease: float = 1.0 - exp(-13.0 * delta)
			_ankle[side] = _ankle[side].lerp(tucked, ease)
			_pitch[side] = lerpf(_pitch[side], lerpf(0.5, 0.15, falling) if side == RIGHT else lerpf(0.25, 0.05, falling), ease)
			_yaw[side] = lerp_angle(_yaw[side], home_yaw, ease)
		elif striding:
			var own: float = fposmod(phase + (0.5 if side == RIGHT else 0.0), 1.0)
			var under: Vector3 = Basis(Vector3.UP, feet_turn) * Vector3(hip_x * width, 0.0, 0.0)
			var toes: float = feet_turn - SIDE[side] * TOE_OUT * 0.5
			# Going the way the toes point, a foot lands on its heel and leaves from its
			# toe; going backwards it lands on its toe.
			var fore: float = _travel.dot(Basis(Vector3.UP, toes) * FORWARD)
			_strike[side] = strike_most * (fore if fore > 0.0 else fore * 0.7)
			if own < duty:
				var along: float = own / duty
				# Where a foot on the ground belongs at this point in its stride.
				var spot: Vector3 = under + _travel * (lead - travel * along)
				if _mode[side] == DOWN and leg_short[side] > OUT_OF_REACH:
					# The body has gone another way since this foot came down and its
					# leg cannot follow: it catches up with one quick step.
					_step_time[side] = CATCH_UP
					_set_off(side, STEP)
				if _mode[side] == STEP:
					_part[side] = minf(_part[side] + delta / _step_time[side], 1.0)
					var quick: float = smoothstep(0.0, 1.0, _part[side])
					_ankle[side] = _from[side].lerp(spot + Vector3(0.0, ANKLE_UP, 0.0), quick) + Vector3(0.0, 0.035 * sin(PI * _part[side]), 0.0)
					_pitch[side] = lerpf(_from_pitch[side], 0.0, quick)
					_yaw[side] = lerp_angle(_from_yaw[side], toes, quick)
					if _part[side] >= 1.0:
						_pitch[side] = 0.0
						_plant(side, body, spot, toes)
				else:
					if _mode[side] != DOWN:
						_pitch[side] = 0.0
						_plant(side, body, spot, toes)
					_floor[side] = inverse * _lock[side]
					_yaw[side] = wrapf(_lock_yaw[side] - turned, -PI, PI)
					# It lands on its heel and comes down flat. Once the body is over it the
					# heel is free to lift, and must lift a little by the time it leaves.
					_pitch[side] = -_strike[side] * (1.0 - along / 0.16) if along < 0.16 else 0.0
					_bearing[side] = along <= 0.3
					_rolling[side] = along > 0.3
					_least[side] = deg_to_rad(lerpf(26.0, 40.0, run)) * smoothstep(0.5, 1.0, along) * maxf(fore, 0.0)
					_ankle[side] = _floor[side] + Basis(Vector3.UP, _yaw[side]) * _boot(_pitch[side])
					_part[side] = along
			else:
				var part: float = (own - duty) / (1.0 - duty)
				if _mode[side] != SWING:
					_set_off(side, SWING)
					_from_part[side] = part
				var along: float = clampf((part - _from_part[side]) / maxf(1.0 - _from_part[side], 0.05), 0.0, 1.0)
				var eased: float = along * along * (3.0 - 2.0 * along)
				var landing: Vector3 = under + _travel * lead + Basis(Vector3.UP, toes) * _boot(-_strike[side])
				var at: Vector3 = _from[side].lerp(landing, eased)
				# The foot clears the ground; running, the heel comes right up behind.
				var clear: float = (lerpf(0.022, 0.17, run) + 0.14 * flat_out) * clampf(travel / 0.4, 0.3, 1.0)
				at.y += clear * sin(PI * pow(along, 0.78))
				_ankle[side] = at
				_yaw[side] = lerp_angle(_from_yaw[side], toes, eased)
				_part[side] = along
				_bearing[side] = true
		else:
			# Standing. A foot in the air comes down where it belongs; one on the ground
			# stays where it is until it is too far out of place.
			if _mode[side] == SWING or _mode[side] == AIR:
				_step_time[side] = 0.12 if _mode[side] == AIR else 0.18
				_set_off(side, STEP)
			if _mode[side] == DOWN:
				_floor[side] = inverse * _lock[side]
				# The body has turned a long way past it: the foot swivels where it stands.
				var twist: float = wrapf(_lock_yaw[side] - turned - home_yaw, -PI, PI)
				if absf(twist) > SWIVEL_MOST:
					_lock_yaw[side] = wrapf(_lock_yaw[side] - twist + signf(twist) * SWIVEL_MOST, -PI, PI)
				_yaw[side] = wrapf(_lock_yaw[side] - turned, -PI, PI)
				_pitch[side] = move_toward(_pitch[side], 0.0, 5.0 * delta)
				_ankle[side] = _floor[side] + Basis(Vector3.UP, _yaw[side]) * _boot(_pitch[side])
				var away: Vector2 = Vector2(_floor[side].x - home.x, _floor[side].z - home.z)
				if away.y > LEFT_BEHIND:
					_rolling[side] = true
					_least[side] = 0.0
				else:
					_bearing[side] = true
				var off: float = away.length() / STEP_WHEN_OFF
				off = maxf(off, absf(wrapf(_yaw[side] - home_yaw, -PI, PI)) / STEP_WHEN_TURNED)
				if off > most_off:
					most_off = off
					steps_next = side
			else:
				_part[side] = minf(_part[side] + delta / _step_time[side], 1.0)
				var eased: float = smoothstep(0.0, 1.0, _part[side])
				var to: Vector3 = home + Vector3(0.0, ANKLE_UP, 0.0)
				var hop: float = clampf(Vector2(to.x - _from[side].x, to.z - _from[side].z).length() * 0.25, 0.015, 0.07)
				_ankle[side] = _from[side].lerp(to, eased) + Vector3(0.0, hop * sin(PI * _part[side]), 0.0)
				_pitch[side] = lerpf(_from_pitch[side], 0.0, eased)
				_yaw[side] = lerp_angle(_from_yaw[side], home_yaw, eased)
				if _part[side] >= 1.0:
					_pitch[side] = 0.0
					_plant(side, body, home, home_yaw)
					_settle_wait = 0.03
	# Standing, one foot at a time steps back to where it belongs: quickly if it is close.
	if steps_next >= 0 and _mode[1 - steps_next] == DOWN and _settle_wait <= 0.0:
		var far: float = Vector2(_floor[steps_next].x, _floor[steps_next].z).distance_to(Vector2(_home(steps_next, raised).x, _home(steps_next, raised).z))
		_step_time[steps_next] = clampf(0.13 + far * 0.22, 0.15, 0.26)
		_set_off(steps_next, STEP)


## Holds a foot to the ground at `spot` (the body's space, under its ankle), toes turned `yaw`.
func _plant(side: int, body: Transform3D, spot: Vector3, yaw: float) -> void:
	var world: Vector3 = body * Vector3(spot.x, 0.0, spot.z)
	# The ground under that spot, if it is near the level the body stands on: a kerb, a step.
	var found: float = walker.ground_under(world, 0.4)
	if not is_nan(found):
		world.y = found
	_lock[side] = world
	_lock_yaw[side] = wrapf(yaw + body.basis.get_euler().y, -PI, PI)
	_mode[side] = DOWN
	_floor[side] = body.affine_inverse() * world
	_yaw[side] = yaw
	_ankle[side] = _floor[side] + Basis(Vector3.UP, yaw) * _boot(_pitch[side])


## Lifts a foot: it will move on from exactly where it is.
func _set_off(side: int, mode: int) -> void:
	_mode[side] = mode
	_from[side] = _ankle[side]
	_from_pitch[side] = _pitch[side]
	_from_yaw[side] = _yaw[side]
	_from_part[side] = 0.0
	_part[side] = 0.0


## Where a foot belongs standing still, as the point on the ground under its ankle.
## Behind a raised weapon the left foot goes forward and the right one back.
func _home(side: int, raised: float) -> Vector3:
	var relaxed: Vector3 = Vector3(_hip_joint[side].x * STANCE_WIDTH, 0.0, 0.0)
	var long_gun: Vector3 = Vector3(-0.115, 0.0, -0.13) if side == LEFT else Vector3(0.135, 0.0, 0.15)
	var short_gun: Vector3 = Vector3(-0.125, 0.0, -0.05) if side == LEFT else Vector3(0.130, 0.0, 0.07)
	return relaxed.lerp(long_gun.lerp(short_gun, 1.0 - _long), smoothstep(0.3, 0.7, raised))


func _home_yaw(side: int, raised: float) -> float:
	var relaxed: float = -SIDE[side] * TOE_OUT
	var braced: float = 0.04 if side == LEFT else lerpf(-0.22, -0.5, _long)
	return lerpf(relaxed, braced, smoothstep(0.3, 0.7, raised))


## Where the ankle is, from the point on the ground under it when the boot is flat, with
## the toes tipped down by `tipped`. Tipped down, the boot turns about its toe and the
## ankle rises over it; tipped up, it turns about the heel.
static func _boot(tipped: float) -> Vector3:
	if tipped >= 0.0:
		return Vector3(0.0, TOE_AHEAD * sin(tipped) + ANKLE_UP * cos(tipped), -(TOE_AHEAD - TOE_AHEAD * cos(tipped) + ANKLE_UP * sin(tipped)))
	var up: float = -tipped
	return Vector3(0.0, HEEL_BACK * sin(up) + ANKLE_UP * cos(up), HEEL_BACK - HEEL_BACK * cos(up) + ANKLE_UP * sin(up))


## How far behind the hip a foot on the ground can be left before the leg cannot reach it,
## as the point under its ankle with the sole flat. Going the way the toes point it comes
## up on its toe, which reaches furthest; going backwards, onto its heel; sideways, neither.
static func _left_behind_most(reach: float, hip_up: float, fore: float) -> float:
	var flat: float = sqrt(maxf(reach * reach - (hip_up - ANKLE_UP) * (hip_up - ANKLE_UP), 0.0))
	if fore >= 0.0:
		var tipped: Vector3 = _boot(HEEL_MOST)
		return lerpf(flat, -tipped.z + sqrt(maxf(reach * reach - (hip_up - tipped.y) * (hip_up - tipped.y), 0.0)), fore)
	var rocked: Vector3 = _boot(-TOES_MOST)
	return lerpf(flat, rocked.z + sqrt(maxf(reach * reach - (hip_up - rocked.y) * (hip_up - rocked.y), 0.0)), -fore)


## The furthest a boot can tip about its ankle before the end `out` from the ankle (the
## toe, or the heel) comes within reach of the ground `room` below the ankle.
static func _tip_most(room: float, out: float) -> float:
	var arm: float = sqrt(ANKLE_UP * ANKLE_UP + out * out)
	if room >= arm:
		return PI
	return maxf(atan2(out, ANKLE_UP) - acos(clampf(room / arm, -1.0, 1.0)), 0.0)


# =============================================================================================
# Arms
# =============================================================================================

## How far forward (positive) an arm is swung: opposite to the leg on its own side.
func _arm_swing(side: int, phase: float, run: float, flat_out: float) -> float:
	var reach: float = deg_to_rad(lerpf(lerpf(20.0, 34.0, run), 46.0, flat_out)) * _moving
	return reach * cos(TAU * phase) * (1.0 if side == RIGHT else -1.0)


## An arm with nothing in it. Returns [wrist, hand basis, which way the elbow points].
func _free_arm(side: int, shoulder: Vector3, chest: Basis, phase: float, run: float, flat_out: float) -> Array:
	var swing: float = _arm_swing(side, phase, run, flat_out)
	var out: float = SIDE[side]
	# Hanging at a walk; bent to a right angle and pumping at a run; out for balance in the air.
	var bend: float = deg_to_rad(lerpf(lerpf(14.0, 82.0, run), 96.0, flat_out)) + maxf(swing, 0.0) * lerpf(0.5, 0.25, run)
	var away: float = deg_to_rad(lerpf(7.0, 11.0, run)) + 0.3 * _air
	bend = lerpf(bend, deg_to_rad(38.0), _air)
	swing = lerpf(swing, -0.25, _air)
	var breathing: float = sin(_time * 1.6 + float(side)) * 0.012 * (1.0 - _moving)
	var upper: Vector3 = chest * (Basis(Vector3.RIGHT, swing + breathing) * Basis(Vector3.BACK, away * out) * Vector3.DOWN)
	var fore: Vector3 = chest * (Basis(Vector3.RIGHT, swing + bend) * Basis(Vector3.BACK, (away * 0.4 - 0.20 * run) * out) * Vector3.DOWN)
	var wrist: Vector3 = shoulder + upper * _upper_arm + fore * _forearm
	# The thumb leads: forward on a hanging arm, up on a bent one.
	var thumb: Vector3 = chest * (Basis(Vector3.RIGHT, swing + bend) * FORWARD)
	var palm: Basis = _marker(fore, thumb)
	return [wrist, palm * _palm[side].basis.inverse(), chest * Vector3(out * 0.35, -0.15, 1.0)]


## A palm marker's turn: it looks along the hand (wrist to knuckles) with its up axis at
## the thumb, which is the way a held bar runs.
static func _marker(along: Vector3, thumb: Vector3) -> Basis:
	var z: Vector3 = -along.normalized()
	var y: Vector3 = thumb - z * thumb.dot(z)
	y = y.normalized() if y.length_squared() > 1.0e-8 else z.cross(Vector3.RIGHT).normalized()
	return Basis(y.cross(z), y, z)


## Where the right palm closes on a weapon, in the weapon's own space: round the grip,
## knuckles forward, thumb up along it.
func _firing_grip(key: String) -> Transform3D:
	var grip: Dictionary = GRIPS.get(key, GRIPS["pistol"])
	return Transform3D(Basis(Vector3.RIGHT, -deg_to_rad(float(grip["rake"]))), grip["at"])


## Where the left palm goes, in the weapon's own space. Normally the marked support point;
## during a reload it goes to the magazine, the pouch, the slide or the loading port.
func _support_grip(key: String, held: Transform3D) -> Transform3D:
	var points: Dictionary = WeaponModel.points(key)
	var how: Dictionary = SUPPORT.get(key, SUPPORT["pistol"])
	# Under a fore-end the bar the hand closes on runs along the barrel, thumb forward.
	var under: Basis = Basis(Vector3.UP, Vector3.FORWARD, Vector3.LEFT)
	var rest: Transform3D
	if bool(how["under"]):
		rest = Transform3D(Basis(Vector3.BACK, -deg_to_rad(float(how["roll"]))) * under, (points["support"] as Vector3) + (how["shift"] as Vector3))
	else:
		# Wrapped round the firing hand from the left, thumb up.
		var turn: Vector3 = how["turn"]
		var wrapped: Basis = Basis(Vector3.UP, deg_to_rad(turn.y)) * Basis(Vector3.RIGHT, deg_to_rad(turn.x)) * Basis(Vector3.BACK, deg_to_rad(turn.z))
		rest = Transform3D(wrapped, (points["support"] as Vector3) + (how["shift"] as Vector3))
	var weapon: RefCounted = arsenal.get(&"current")
	if weapon == null or not bool(weapon.get(&"reloading")):
		if _stage == &"done" and _stage_age < 0.25:
			return Transform3D(rest.basis, _stage_from.lerp(rest.origin, smoothstep(0.0, 0.25, _stage_age)))
		return rest
	# The places the hand visits, in the weapon's own space.
	var pouch: Vector3 = held.affine_inverse() * POUCH
	var well: Vector3 = weapon_view.call(&"magazine_place") if weapon_view != null else Vector3(0.0, -0.08, 0.0)
	var slide: Vector3 = (points["slide"] as Vector3) + Vector3(-0.02, 0.01, 0.03)
	var port: Vector3 = (points.get("port", points["support"]) as Vector3) + Vector3(0.0, -0.025, 0.0)
	var beside: Basis = Basis(Vector3.UP, -0.42)
	var at: Vector3 = rest.origin
	var turn: Basis = rest.basis
	var shells: bool = float((weapon.get(&"params") as Dictionary)["shell_by_shell"]) > 0.5
	var each: float = maxf(float((weapon.get(&"params") as Dictionary)["reload_time"]), 0.1)
	match _stage:
		&"start":
			# To the magazine, or for a first shell.
			var go: float = smoothstep(0.0, 0.22, _stage_age)
			if shells:
				at = _stage_from.lerp(pouch, go).lerp(port, smoothstep(each * 0.45, each, _stage_age))
				turn = under
			else:
				at = _stage_from.lerp(well, go)
				turn = beside
		&"mag_out":
			# Away with the old one, and back with a fresh one.
			var total: float = each * 0.5
			var away: float = smoothstep(0.0, 0.24, _stage_age)
			var back: float = smoothstep(total - 0.26, total, _stage_age)
			at = well.lerp(pouch, away).lerp(well + Vector3(0.0, -0.05, 0.0), back)
			turn = beside
		&"mag_in":
			# Pressed home, then to the slide if it needs working.
			at = (well + Vector3(0.0, -0.05, 0.0)).lerp(well, smoothstep(0.0, 0.06, _stage_age))
			if not bool(weapon.get(&"chambered")):
				at = at.lerp(slide, smoothstep(0.10, 0.30, _stage_age))
				turn = beside
			else:
				at = at.lerp(rest.origin, smoothstep(0.10, 0.34, _stage_age))
				turn = Basis(beside.get_rotation_quaternion().slerp(rest.basis.get_rotation_quaternion(), smoothstep(0.10, 0.34, _stage_age)))
		&"rack":
			# The action let go, and back to the fore-end, or under the port for the next shell.
			var after: Vector3 = port if shells else rest.origin
			var onto: Basis = under if shells else rest.basis
			at = slide.lerp(after, smoothstep(0.08, 0.3, _stage_age))
			turn = Basis(beside.get_rotation_quaternion().slerp(onto.get_rotation_quaternion(), smoothstep(0.08, 0.3, _stage_age)))
		&"shell":
			# Pushed in, then down for the next one and back up with it.
			at = port.lerp(pouch, sin(PI * clampf(_stage_age / each, 0.0, 1.0)))
			turn = under
	return Transform3D(turn, at)


# =============================================================================================
# Bending a limb
# =============================================================================================

## Bends a limb of two bones from `root` to reach `target`, the middle joint leaning
## towards `way`. Returns [middle joint, end actually reached, the way the joint leans,
## the bend at the joint in radians].
static func _two_bones(root: Vector3, target: Vector3, first: float, second: float, way: Vector3) -> Array:
	var to: Vector3 = target - root
	var distance: float = to.length()
	var along: Vector3 = to / distance if distance > 1.0e-5 else Vector3.DOWN
	var span: float = clampf(distance, absf(first - second) + 0.01, (first + second) * 0.9995)
	var a: float = (first * first - second * second + span * span) / (2.0 * span)
	var out: float = sqrt(maxf(first * first - a * a, 0.0))
	var lean: Vector3 = way - along * way.dot(along)
	if lean.length_squared() < 1.0e-8:
		lean = along.cross(Vector3.RIGHT)
	lean = lean.normalized()
	var bend: float = PI - acos(clampf((first * first + second * second - span * span) / (2.0 * first * second), -1.0, 1.0))
	return [root + along * a + lean * out, root + along * span, lean, bend]


## A turn that points a bone along `along` with its bending side towards `way`.
static func _frame(along: Vector3, way: Vector3) -> Basis:
	var y: Vector3 = along.normalized()
	var z: Vector3 = way - y * way.dot(y)
	if z.length_squared() < 1.0e-8:
		z = y.cross(Vector3.RIGHT)
	z = z.normalized()
	return Basis(y.cross(z), y, z)


# =============================================================================================
# Building
# =============================================================================================

func _build() -> void:
	if ResourceLoader.exists(MODEL):
		var packed: PackedScene = load(MODEL)
		if packed != null:
			var model: Node3D = packed.instantiate()
			model.name = "Pilot"
			add_child(model)
			skeleton = model.find_child("Skeleton3D", true, false) as Skeleton3D
			if skeleton != null:
				_read_skeleton(model)
				modelled = true
				return
			model.queue_free()
	# No model in this copy of the project: a plain shape, so there is still someone there.
	var body: MeshInstance3D = MeshInstance3D.new()
	var capsule: CapsuleMesh = CapsuleMesh.new()
	capsule.radius = 0.24
	capsule.height = 1.8
	var cloth: StandardMaterial3D = StandardMaterial3D.new()
	cloth.albedo_color = Color(0.12, 0.14, 0.10)
	capsule.material = cloth
	body.mesh = capsule
	body.position = Vector3(0.0, 0.9, 0.0)
	add_child(body)


func _read_skeleton(model: Node3D) -> void:
	var count: int = skeleton.get_bone_count()
	_parent.resize(count)
	_rest.resize(count)
	_local_rest.resize(count)
	_fix.resize(count)
	_g.resize(count)
	for bone: int in count:
		_index[StringName(skeleton.get_bone_name(bone))] = bone
		_parent[bone] = skeleton.get_bone_parent(bone)
		_rest[bone] = skeleton.get_bone_global_rest(bone)
		_local_rest[bone] = skeleton.get_bone_rest(bone)
		_g[bone] = _rest[bone]
		_fix[bone] = Basis.IDENTITY
	# Each limb bone runs along its own y. Legs bend with the knee forward, arms with the elbow back.
	for name_of: StringName in [&"thigh_l", &"shin_l", &"thigh_r", &"shin_r"]:
		var bone: int = _index[name_of]
		_fix[bone] = _frame(_rest[bone].basis.y, FORWARD).inverse() * _rest[bone].basis
	for name_of: StringName in [&"upper_arm_l", &"forearm_l", &"upper_arm_r", &"forearm_r"]:
		var bone: int = _index[name_of]
		_fix[bone] = _frame(_rest[bone].basis.y, Vector3.BACK).inverse() * _rest[bone].basis
	_upper_arm = _rest[_index[&"upper_arm_l"]].origin.distance_to(_rest[_index[&"forearm_l"]].origin)
	_forearm = _rest[_index[&"forearm_l"]].origin.distance_to(_rest[_index[&"hand_l"]].origin)
	_thigh = _rest[_index[&"thigh_l"]].origin.distance_to(_rest[_index[&"shin_l"]].origin)
	_shin = _rest[_index[&"shin_l"]].origin.distance_to(_rest[_index[&"foot_l"]].origin)
	var hips: Vector3 = _rest[_index[&"hips"]].origin
	_hip_joint[LEFT] = _rest[_index[&"thigh_l"]].origin - hips
	_hip_joint[RIGHT] = _rest[_index[&"thigh_r"]].origin - hips
	# The markers in each hand say where a held bar passes through it.
	for side: int in 2:
		var marker: Node3D = model.find_child("palm_l" if side == LEFT else "palm_r", true, false) as Node3D
		if marker != null:
			_palm[side] = marker.transform
