extends RefCounted
## Stopwatch and tape measure for a vehicle: the same figures the automated tests check,
## taken live while someone drives, for the handling panel.

const MPH := 2.23694
const SIXTY_MPH := 26.8224
const HUNDRED_KMH := 27.7778

var zero_to_sixty_last: float = 0.0
var zero_to_sixty_best: float = 0.0
var zero_to_hundred_last: float = 0.0
var stop_last: float = 0.0
var stop_best: float = 0.0
## Hardest cornering in the last few seconds, and in the session, in g.
var corner_recent: float = 0.0
var corner_best: float = 0.0
var top_speed: float = 0.0
var slide_peak: float = 0.0
## What is being timed right now, for the panel to show: "", "launch" or "stop".
var timing: String = ""
var timing_value: float = 0.0

var _armed: bool = false
var _running: bool = false
var _run_time: float = 0.0
var _lift_time: float = 0.0
var _got_sixty: bool = false
var _stop_distance: float = -1.0
var _was_above_sixty: bool = false


func reset() -> void:
	zero_to_sixty_last = 0.0
	zero_to_sixty_best = 0.0
	zero_to_hundred_last = 0.0
	stop_last = 0.0
	stop_best = 0.0
	corner_recent = 0.0
	corner_best = 0.0
	top_speed = 0.0
	slide_peak = 0.0
	_running = false
	_stop_distance = -1.0


## Call once per physics tick with the vehicle's readouts. Speed in m/s, slide in degrees.
func update(speed: float, throttle: float, brake: float, side_g: float, slide_deg: float, dt: float) -> void:
	top_speed = maxf(top_speed, speed)
	corner_recent = maxf(corner_recent - dt * 0.12, absf(side_g) if speed > 3.0 else 0.0)
	corner_best = maxf(corner_best, corner_recent)
	slide_peak = maxf(slide_peak - dt * 3.0, absf(slide_deg) if speed > 3.0 else 0.0)

	# 0 to 60: the clock starts when the throttle goes down from a standstill.
	if speed < 0.3 and throttle < 0.1:
		_armed = true
	if _armed and throttle > 0.5:
		_armed = false
		_running = true
		_run_time = 0.0
		_lift_time = 0.0
		_got_sixty = false
	if _running:
		_run_time += dt
		_lift_time = _lift_time + dt if throttle < 0.5 else 0.0
		if _lift_time > 0.4 or brake > 0.2 or _run_time > 40.0:
			_running = false
		else:
			if not _got_sixty and speed >= SIXTY_MPH:
				_got_sixty = true
				zero_to_sixty_last = _run_time
				zero_to_sixty_best = _run_time if zero_to_sixty_best <= 0.0 else minf(zero_to_sixty_best, _run_time)
			if speed >= HUNDRED_KMH:
				zero_to_hundred_last = _run_time
				_running = false

	# 60 to 0: the tape starts as the speed falls through 60 mph with the brakes hard on.
	if _stop_distance < 0.0:
		if _was_above_sixty and speed <= SIXTY_MPH and brake > 0.8:
			_stop_distance = 0.0
	else:
		_stop_distance += speed * dt
		if brake < 0.5:
			_stop_distance = -1.0
		elif speed < 0.25:
			stop_last = _stop_distance
			stop_best = _stop_distance if stop_best <= 0.0 else minf(stop_best, _stop_distance)
			_stop_distance = -1.0
	_was_above_sixty = speed > SIXTY_MPH

	if _running and not _got_sixty:
		timing = "launch"
		timing_value = _run_time
	elif _stop_distance >= 0.0:
		timing = "stop"
		timing_value = _stop_distance
	else:
		timing = ""
