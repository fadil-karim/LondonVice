extends RefCounted
## One weapon: what is loaded, when it may fire next, and how a reload goes.
##
## It knows nothing about who holds it or where it points. Whoever carries it tells it
## every physics tick whether the trigger is down, and it answers with whether a round
## went off. Every number comes from the weapon's handling file.

const Handling := preload("res://src/vehicles/handling.gd")
const Schema := preload("res://src/weapons/weapon_schema.gd")

## A press of the trigger is remembered this long, so one made a moment too early still fires.
const PRESS_MEMORY := 0.14

signal fired
## The trigger was pulled on an empty chamber.
signal dry
## A stage of a reload: &"start", &"mag_out", &"mag_in", &"shell", &"rack", &"done".
signal reload_event(stage: StringName)
signal params_applied

var key: String = ""
var title: String = ""
## Handling values, keyed as in the schema.
var params: Dictionary = {}

## Rounds in the magazine or tube, and whether one is in the chamber.
var rounds: int = 0
var chambered: bool = false
var reloading: bool = false
## Spread added by recent firing, degrees.
var bloom: float = 0.0
## Rounds fired since it was made.
var shots: int = 0
## Seconds since the last round went off.
var since_shot: float = 10.0
## Seconds between the last two rounds, for the rate-of-fire readout.
var last_gap: float = 0.0
## The last thing it hit, as `Ballistics.struck` reports it, and where the last few hits landed.
var last_hit: Dictionary = {}
var recent_hits: Array[Vector3] = []

var _cool: float = 0.0
var _trigger_was: bool = false
var _press: float = 0.0
var _reload_clock: float = 0.0
var _reload_plan: Array = []
var _stop_loading: bool = false
var _dry_told: bool = false
var _bloom_due: bool = false

var _interval: float = 0.1
var _automatic: bool = false
var _magazine: int = 17
var _plus_one: bool = true
var _by_shell: bool = false
var _reload_time: float = 1.75
var _empty_extra: float = 0.35


func setup(weapon_key: String) -> void:
	key = weapon_key
	title = Schema.title(key)
	params = Handling.load_values(key, Schema.entries(key))
	apply_params()
	fill()


## Re-reads `params` into the weapon. Call after changing any value.
func apply_params() -> void:
	_interval = 60.0 / maxf(float(params["rounds_per_minute"]), 1.0)
	_automatic = float(params["automatic"]) > 0.5
	_magazine = maxi(int(float(params["magazine"])), 1)
	_plus_one = float(params["plus_one"]) > 0.5
	_by_shell = float(params["shell_by_shell"]) > 0.5
	_reload_time = float(params["reload_time"])
	_empty_extra = float(params["reload_empty_extra"])
	rounds = mini(rounds, _magazine)
	params_applied.emit()


## Loads the handling file again, discarding unsaved changes.
func reload_params() -> void:
	params = Handling.load_values(key, Schema.entries(key))
	apply_params()


## Rounds that can be fired before it needs reloading.
func ready_rounds() -> int:
	return rounds + (1 if chambered else 0)


## The most it can hold.
func capacity() -> int:
	return _magazine + (1 if _plus_one else 0)


## Loads it right up, with nothing in progress.
func fill() -> void:
	chambered = true
	rounds = _magazine if _plus_one else _magazine - 1
	reloading = false
	_reload_plan.clear()
	bloom = 0.0
	_cool = 0.0
	_press = 0.0


func is_automatic() -> bool:
	return _automatic


## How far through a reload it is, 0 to 1. For a weapon loaded round by round, how far
## through the round in hand.
func reload_progress() -> float:
	if not reloading or _reload_plan.is_empty():
		return 0.0
	var last: Array = _reload_plan[_reload_plan.size() - 1]
	return clampf(_reload_clock / maxf(float(last[0]), 0.01), 0.0, 1.0)


## The width of the cone its shots fall in right now, degrees. `aimed` is 0 (not aimed) to
## 1 (aimed); `moving` is 0 (still) to 1 (a full jog or faster).
func spread(aimed: float, moving: float) -> float:
	var steady: float = lerpf(float(params["spread_hip"]), float(params["spread_aimed"]), clampf(aimed, 0.0, 1.0))
	return steady + float(params["spread_moving"]) * clampf(moving, 0.0, 1.0) + bloom


## Starts a reload. Returns false if there is nothing to do.
func start_reload() -> bool:
	if reloading or ready_rounds() >= capacity():
		return false
	if not chambered and rounds >= _magazine and not _by_shell:
		# A full magazine and an empty chamber: only the slide needs working.
		_reload_plan = [[_empty_extra, &"rack"], [_empty_extra + 0.05, &"done"]]
	elif _by_shell:
		_reload_plan = _shell_plan()
	else:
		var total: float = _reload_time
		_reload_plan = [[total * 0.16, &"mag_out"], [total * 0.66, &"mag_in"]]
		if not chambered:
			_reload_plan.append([total + _empty_extra * 0.6, &"rack"])
			total += _empty_extra
		_reload_plan.append([total, &"done"])
	reloading = true
	_stop_loading = false
	_reload_clock = 0.0
	reload_event.emit(&"start")
	return true


## Call once every physics tick. Returns true on a tick when a round goes off.
func update(dt: float, trigger: bool) -> bool:
	since_shot += dt
	_cool = maxf(_cool - dt, -dt)
	bloom = maxf(bloom - float(params["bloom_recovery"]) * dt, 0.0)
	if _bloom_due:
		# The shot that has just gone is not spread by its own firing; the next one is.
		_bloom_due = false
		bloom = minf(bloom + float(params["bloom"]), float(params["bloom_max"]))
	var pressed: bool = trigger and not _trigger_was
	_trigger_was = trigger
	if not trigger:
		_dry_told = false
	_press = PRESS_MEMORY if pressed else maxf(_press - dt, 0.0)
	var wants: bool = trigger if _automatic else _press > 0.0

	if reloading:
		# Loading round by round can be broken off to fire what is already in.
		if wants and _by_shell and chambered:
			_stop_loading = true
		_run_reload(dt)
		if reloading:
			return false
	if not wants or _cool > 0.0:
		return false
	if not chambered:
		# Empty: a click on the pull itself, then the reload starts without being asked.
		if pressed or _press > 0.0 or (_automatic and not _dry_told):
			_press = 0.0
			_dry_told = true
			dry.emit()
			start_reload()
		return false

	chambered = false
	if rounds > 0:
		rounds -= 1
		chambered = true
	_cool += _interval
	_press = 0.0
	shots += 1
	last_gap = since_shot
	since_shot = 0.0
	_bloom_due = true
	fired.emit()
	return true


## Abandons a reload part-way: what has gone in stays in.
func cancel_reload() -> void:
	reloading = false
	_reload_plan.clear()


## Remembers a hit for the readouts.
func note_hit(hit: Dictionary) -> void:
	last_hit = hit
	recent_hits.append(hit["position"])
	if recent_hits.size() > 5:
		recent_hits.pop_front()


## What the handling panel shows beside the sliders.
func readouts() -> Array:
	var loaded: String = "%d in the magazine%s" % [rounds, ", one in the chamber" if chambered else ", chamber empty"]
	var out: Array = [["Loaded", loaded]]
	out.append(["Rate just now", "%d a minute" % roundi(60.0 / last_gap) if last_gap > 0.02 and last_gap < 2.0 else "-"])
	if last_hit.is_empty():
		out.append(["Last hit", "-"])
	else:
		out.append(["Last hit", "%.1f m away, %.3f s in the air" % [float(last_hit["distance"]), float(last_hit["flight"])]])
		out.append(["It arrived at", "%d m/s with %d J" % [roundi(float(last_hit["speed"])), roundi(float(last_hit["energy"]))]])
	if recent_hits.size() >= 2:
		var widest: float = 0.0
		for a: Vector3 in recent_hits:
			for b: Vector3 in recent_hits:
				widest = maxf(widest, a.distance_to(b))
		out.append(["Last %d hits" % recent_hits.size(), "%.1f cm across" % (widest * 100.0)])
	return out


func _shell_plan() -> Array:
	var plan: Array = []
	var t: float = 0.0
	var loaded: int = rounds
	var in_chamber: bool = chambered
	if not in_chamber:
		# The first shell goes straight into the chamber and the bolt is let go on it.
		t += _reload_time
		plan.append([t, &"shell"])
		t += _empty_extra
		plan.append([t, &"rack"])
		in_chamber = true
	var room: int = _magazine - loaded if _plus_one else _magazine - 1 - loaded
	for i: int in maxi(room, 0):
		t += _reload_time
		plan.append([t, &"shell"])
	plan.append([t + 0.12, &"done"])
	return plan


func _run_reload(dt: float) -> void:
	_reload_clock += dt
	while not _reload_plan.is_empty() and _reload_clock >= float((_reload_plan[0] as Array)[0]):
		var stage: StringName = (_reload_plan.pop_front() as Array)[1]
		match stage:
			&"shell":
				if chambered:
					rounds = mini(rounds + 1, _magazine)
			&"rack":
				if _by_shell:
					chambered = true
				elif rounds > 0 and not chambered:
					rounds -= 1
					chambered = true
			&"mag_in":
				rounds = _magazine if _plus_one or not chambered else _magazine - 1
			&"done":
				reloading = false
		reload_event.emit(stage)
		if stage == &"done":
			_reload_plan.clear()
			return
		if _stop_loading and _by_shell and chambered and stage in [&"shell", &"rack"]:
			# Broken off: what is in stays in, and it is ready after a moment.
			reloading = false
			_reload_plan.clear()
			_cool = maxf(_cool, 0.18)
			reload_event.emit(&"done")
			return
