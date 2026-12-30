extends RefCounted
## Measured tests for the body that is drawn.
##
## The walker is the physics; the figure is what is seen, posed in code every frame. These
## check what a picture cannot: that a foot on the ground stays where it came down, that
## the hips ride the way a walk and a run do, that knees bend forwards and nothing goes
## through the ground, that both hands stay on each weapon wherever it points, and that the
## feet step back into place after a stop or a turn.

const Walker := preload("res://src/foot/walker.gd")
const Arsenal := preload("res://src/weapons/arsenal.gd")
const Ballistics := preload("res://src/weapons/ballistics.gd")
const Figure := preload("res://src/foot/figure.gd")
const WeaponModel := preload("res://src/weapons/weapon_model.gd")

const TICK := 1.0 / 120.0
## Where they stand: open ground, away from the other tests.
const STAND := Vector3(150.0, 0.0, 250.0)
const LEFT := 0
const RIGHT := 1
## Which part of a foot is holding the ground.
const ON_HEEL := 0
const ON_SOLE := 1
const ON_TOE := 2

var host: Node
var walker: CharacterBody3D
var arsenal: Node
var ballistics: Node3D
var figure: Node3D
var results: Dictionary = {}

var _ticks: int = 0
var _clock: float = 0.0
var _sound: bool = true
var _lowest: float = 0.0
var _knee_ahead: float = 1.0

# What is gathered over one test.
var _slide: float = 0.0
var _hips: Vector2 = Vector2(INF, -INF)
var _knee_most: float = 0.0
var _hands: float = 0.0
var _short: float = 0.0
var _short_ever: float = 0.0
var _last_step: float = 0.0
var _twist: float = 0.0
var _was_down: Array[bool] = [false, false]
var _held_by: Array[int] = [ON_SOLE, ON_SOLE]
var _anchor: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _landed: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _strides: Array[float] = []


func name() -> String:
	return "figure"


func run(test_host: Node) -> Dictionary:
	host = test_host
	ballistics = Ballistics.new()
	host.add_child(ballistics)
	walker = Walker.new()
	host.add_child(walker)
	arsenal = Arsenal.new()
	walker.add_child(arsenal)
	arsenal.stock(walker, ballistics)
	figure = Figure.new()
	walker.add_child(figure)
	figure.call(&"setup", walker, arsenal)
	results["model_found"] = 1.0 if bool(figure.get(&"modelled")) else 0.0
	if bool(figure.get(&"modelled")):
		await _standing()
		await _paces()
		await _stopping()
		await _turning()
		await _holding()
		await _aim_walking()
		await _reloading()
		await _jumping()
		results["feet_lowest_mm"] = _lowest * 1000.0
		results["leg_short_most_mm"] = _short_ever * 1000.0
		results["knees_ahead_least"] = _knee_ahead
		results["pose_is_sound"] = 1.0 if _sound else 0.0
	walker.queue_free()
	ballistics.queue_free()
	return results


# --- Helpers -----------------------------------------------------------------------------

func _tick() -> void:
	await host.get_tree().physics_frame
	_clock += TICK
	# With no vehicle in it the test world steps faster than the physics engine's worker
	# threads hand their jobs back; see the foot suite.
	_ticks += 1
	if _ticks % 8 == 0:
		WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(_nothing, true))
	_look_at_the_body()


func _nothing() -> void:
	pass


func _wait(seconds: float) -> void:
	for i: int in int(seconds * 120.0):
		await _tick()


func _reset(heading_deg: float = 0.0) -> void:
	walker.controls.clear()
	arsenal.call(&"holster")
	walker.place(Transform3D(Basis(Vector3.UP, -deg_to_rad(heading_deg)), STAND))
	walker.look_pitch = 0.0
	await _wait(1.2)
	_begin()


## Starts a fresh set of measurements.
func _begin() -> void:
	_slide = 0.0
	_hips = Vector2(INF, -INF)
	_knee_most = 0.0
	_hands = 0.0
	_short = 0.0
	_twist = 0.0
	_last_step = _clock
	_strides.clear()
	_was_down = [false, false]
	_landed = [Vector3.INF, Vector3.INF]


func _go(forward: float, right: float = 0.0, sprint: bool = false, walk: bool = false) -> void:
	walker.controls.move = Vector2(right, forward)
	walker.controls.sprint = sprint
	walker.controls.walk = walk


## Once a tick: what the feet, knees, hips and hands are doing.
func _look_at_the_body() -> void:
	if figure == null or not bool(figure.get(&"modelled")):
		return
	var planted: Array = figure.get(&"planted")
	var toes: Array = figure.get(&"toe_world")
	var heels: Array = figure.get(&"heel_world")
	var on_heel: Array = figure.get(&"on_heel")
	var bends: Array = figure.get(&"bends")
	var knees: Array = figure.get(&"knee_ahead")
	var grips: Array = figure.get(&"grip_error")
	var short: Array = figure.get(&"leg_short")
	var ahead: Vector3 = Basis(Vector3.UP, -walker.facing) * Vector3.FORWARD
	for side: int in 2:
		var toe: Vector3 = toes[side]
		var heel: Vector3 = heels[side]
		_lowest = minf(_lowest, minf(toe.y, heel.y))
		_knee_ahead = minf(_knee_ahead, float(knees[side]))
		_knee_most = maxf(_knee_most, float(bends[side]))
		_short = maxf(_short, float(short[side]))
		_short_ever = maxf(_short_ever, float(short[side]))
		if bool(planted[side]):
			# A foot holds the ground by its heel as it lands, by its toe as it leaves and by
			# the whole sole between. Whichever it is must not move.
			var by: int = ON_HEEL if bool(on_heel[side]) else (ON_TOE if heel.y - toe.y > 0.004 else ON_SOLE)
			var at: Vector3 = heel if by == ON_HEEL else (toe if by == ON_TOE else heel.lerp(toe, 0.2727))
			if not _was_down[side]:
				if _landed[side] != Vector3.INF:
					_strides.append(heel.distance_to(_landed[side]))
				_landed[side] = heel
			if not _was_down[side] or by != _held_by[side]:
				_anchor[side] = at
			_held_by[side] = by
			_slide = maxf(_slide, at.distance_to(_anchor[side]))
			var points: Vector3 = (toe - heel).normalized()
			_twist = maxf(_twist, absf(atan2(points.cross(ahead).y, points.dot(ahead))))
		else:
			_last_step = _clock
		_was_down[side] = bool(planted[side])
		if float(grips[side]) >= 0.0:
			_hands = maxf(_hands, float(grips[side]))
	var hips: float = float(figure.get(&"hip_height"))
	_hips = Vector2(minf(_hips.x, hips), maxf(_hips.y, hips))
	if _ticks % 6 == 0:
		var skeleton: Skeleton3D = figure.get(&"skeleton")
		for bone: int in skeleton.get_bone_count():
			if not skeleton.get_bone_pose_position(bone).is_finite() or not skeleton.get_bone_pose_rotation(bone).is_finite():
				_sound = false


func _mean(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var total: float = 0.0
	for value: float in values:
		total += value
	return total / values.size()


# --- Tests -------------------------------------------------------------------------------

## Standing: legs all but straight, eyes at the right height, feet where they were put.
func _standing() -> void:
	await _reset()
	await _wait(2.0)
	var bends: Array = figure.get(&"bends")
	results["stand_knee_deg"] = rad_to_deg(maxf(float(bends[0]), float(bends[1])))
	results["stand_eye_height_m"] = (figure.call(&"eye_position") as Vector3).y - walker.global_position.y
	var toes: Array = figure.get(&"toe_world")
	results["stand_feet_apart_m"] = (toes[0] as Vector3).distance_to(toes[1])
	results["stand_foot_drift_mm"] = _slide * 1000.0
	results["stand_hips_m"] = float(figure.get(&"hip_height"))


## Walking, jogging and sprinting in a straight line.
func _paces() -> void:
	for pace: Array in [["walk", false, true], ["jog", false, false], ["sprint", true, false]]:
		var label: String = pace[0]
		await _reset()
		_go(1.0, 0.0, bool(pace[1]), bool(pace[2]))
		await _wait(3.0)
		_begin()
		await _wait(4.0)
		results[label + "_foot_slide_mm"] = _slide * 1000.0
		results[label + "_hips_rise_mm"] = (_hips.y - _hips.x) * 1000.0
		results[label + "_stride_m"] = _mean(_strides)
		results[label + "_knee_most_deg"] = rad_to_deg(_knee_most)
		results[label + "_leg_short_mm"] = _short * 1000.0
	_go(0.0)


## Stopping dead from a jog: the feet step in under the body, and the body does not lunge.
func _stopping() -> void:
	await _reset()
	_go(1.0)
	await _wait(2.5)
	_begin()
	_go(0.0)
	var let_go: float = _clock
	await _wait(2.0)
	results["stop_settle_s"] = _last_step - let_go
	results["stop_hips_sink_mm"] = (float(results["stand_hips_m"]) - _hips.x) * 1000.0
	results["stop_foot_slide_mm"] = _slide * 1000.0
	results["stop_leg_short_mm"] = _short * 1000.0


## Turning a long way round on the spot: the feet follow, one at a time.
func _turning() -> void:
	await _reset()
	walker.controls.aim = true
	await _wait(0.8)
	_begin()
	var from: float = _clock
	walker.look_yaw = wrapf(walker.look_yaw + deg_to_rad(110.0), -PI, PI)
	await _wait(2.0)
	results["turn_settle_s"] = _last_step - from
	results["turn_foot_twist_deg"] = rad_to_deg(_twist)
	results["turn_foot_slide_mm"] = _slide * 1000.0
	results["turn_leg_short_mm"] = _short * 1000.0
	walker.controls.aim = false


## Each weapon aimed level, up, down and on the move: both palms stay where the weapon is held.
func _holding() -> void:
	for index: int in 3:
		await _reset()
		arsenal.call(&"select", index)
		var weapon: RefCounted = arsenal.get(&"current")
		var key: String = str(weapon.get(&"key"))
		await _wait(1.4)
		# Carried, standing and at a jog: the hands that hold it stay on it.
		_begin()
		await _wait(0.5)
		_go(1.0)
		await _wait(1.6)
		_go(0.0)
		await _wait(0.8)
		results[key + "_carry_hands_off_mm"] = _hands * 1000.0
		walker.controls.aim = true
		await _wait(0.9)
		_begin()
		await _wait(0.4)
		var bends: Array = figure.get(&"bends")
		results[key + "_left_elbow_deg"] = rad_to_deg(float(bends[2]))
		if key != "pistol":
			# How far the eye is from the line of the sights, and the butt from the shoulder joint.
			var body: Transform3D = figure.global_transform
			var held: Transform3D = arsenal.call(&"weapon_transform", body)
			var points: Dictionary = WeaponModel.points(key)
			var rear: Vector3 = held * (points["sight_rear"] as Vector3)
			var front: Vector3 = held * (points["sight_front"] as Vector3)
			var along: Vector3 = (front - rear).normalized()
			var eye: Vector3 = figure.call(&"eye_position")
			results[key + "_eye_off_sights_mm"] = ((eye - rear) - along * (eye - rear).dot(along)).length() * 1000.0
			var shoulder: Vector3 = body * (figure.call(&"joint", &"upper_arm_r") as Vector3)
			results[key + "_butt_to_shoulder_mm"] = shoulder.distance_to(held * (points["stock"] as Vector3)) * 1000.0
		for pitch: float in [0.6, -0.6, 0.0]:
			walker.look_pitch = pitch
			await _wait(0.5)
		_go(1.0)
		await _wait(1.2)
		_go(0.0, 1.0)
		await _wait(1.0)
		_go(-1.0, -0.7)
		await _wait(1.0)
		_go(0.0)
		await _wait(0.5)
		results[key + "_hands_off_mm"] = _hands * 1000.0
		walker.controls.aim = false


## Weapon up and stepping forwards, sideways and backwards: the feet still hold the ground.
func _aim_walking() -> void:
	await _reset()
	arsenal.call(&"select", 1)
	await _wait(1.4)
	walker.controls.aim = true
	await _wait(0.9)
	# One side straight after the other, and backwards straight after forwards: the feet
	# have to turn round under a body that goes on facing the same way.
	for way: Array in [["forward", Vector2(0.0, 1.0)], ["backward", Vector2(0.0, -1.0)], ["sideways", Vector2(1.0, 0.0)], ["other_side", Vector2(-1.0, 0.0)], ["slantwise", Vector2(0.7, -0.7)]]:
		walker.controls.move = way[1]
		await _wait(1.5)
		_begin()
		await _wait(3.0)
		results["aim_%s_foot_slide_mm" % way[0]] = _slide * 1000.0
		results["aim_%s_hips_rise_mm" % way[0]] = (_hips.y - _hips.x) * 1000.0
		results["aim_%s_knee_most_deg" % way[0]] = rad_to_deg(_knee_most)
		results["aim_%s_leg_short_mm" % way[0]] = _short * 1000.0
	_go(0.0)
	walker.controls.aim = false


## A reload from empty: how far the left hand misses the places it reaches for.
func _reloading() -> void:
	for index: int in 3:
		await _reset()
		arsenal.call(&"select", index)
		var weapon: RefCounted = arsenal.get(&"current")
		var key: String = str(weapon.get(&"key"))
		await _wait(1.4)
		weapon.set(&"rounds", 0)
		weapon.set(&"chambered", false)
		_begin()
		arsenal.call(&"reload")
		await _wait(0.2)
		for i: int in 120 * 8:
			await _tick()
			if not bool(weapon.get(&"reloading")):
				break
		await _wait(0.4)
		results[key + "_reload_reach_mm"] = _hands * 1000.0


## A jump at a jog: nothing goes through the ground and the landing sinks, then recovers.
func _jumping() -> void:
	await _reset()
	_go(1.0)
	await _wait(2.0)
	_begin()
	walker.controls.jump = true
	await _wait(0.1)
	walker.controls.jump = false
	await _wait(1.6)
	results["jump_landing_sink_mm"] = (float(results["stand_hips_m"]) - _hips.x) * 1000.0
	_go(0.0)
	await _wait(0.5)
