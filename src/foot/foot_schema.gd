extends RefCounted
## Every tunable number for moving on foot: where it shows in the handling panel, its
## range, its default and what it does. The values live in res://handling/foot.json.

const VEHICLE := "foot"


static func entries() -> Array:
	return [
		# --- Pace ---------------------------------------------------------------
		_f("walk_speed", "Pace", "Walking speed", "m/s", 0.8, 2.4, 0.05, 1.55,
			"Speed at a walk: a light push on the stick, or the walk key held."),
		_f("jog_speed", "Pace", "Jogging speed", "m/s", 2.4, 5.0, 0.05, 3.6,
			"Speed with the stick pushed right over, or a direction key held. The everyday pace."),
		_f("sprint_speed", "Pace", "Sprinting speed", "m/s", 4.5, 9.0, 0.05, 6.5,
			"Flat-out speed with sprint held."),
		_f("aim_speed", "Pace", "Speed while aiming", "m/s", 0.8, 3.5, 0.05, 1.9,
			"Fastest they can move with the weapon up."),
		_f("backward_share", "Pace", "Backwards and sideways pace", "share", 0.4, 1.0, 0.01, 0.72,
			"Share of the pace kept when stepping sideways or backwards with the weapon up."),

		# --- Weight -------------------------------------------------------------
		_f("acceleration", "Weight", "Pick-up", "m/s2", 3.0, 30.0, 0.5, 10.5,
			"How quickly they get up to a walk or a jog. Lower feels heavier."),
		_f("sprint_acceleration", "Weight", "Pick-up into a sprint", "m/s2", 2.0, 20.0, 0.5, 5.5,
			"How quickly the last of the speed arrives above a jog."),
		_f("braking", "Weight", "Slowing down", "m/s2", 4.0, 40.0, 0.5, 14.0,
			"How quickly they stop when the stick is let go. Lower slides on further."),
		_f("turn_rate", "Weight", "Change of direction", "m/s2", 6.0, 60.0, 0.5, 22.0,
			"How quickly they can swap one direction for another at speed. Lower runs wider round corners."),
		_f("facing_rate", "Weight", "Turning to face", "deg/s", 180.0, 1440.0, 10.0, 620.0,
			"How fast the body turns to face the way it is going."),
		_f("air_control", "Weight", "Steering in the air", "share", 0.0, 1.0, 0.01, 0.15,
			"Share of the pick-up left while off the ground."),

		# --- Ground -------------------------------------------------------------
		_f("step_height", "Ground", "Tallest step", "m", 0.10, 0.50, 0.01, 0.32,
			"Anything lower than this is walked up without breaking stride: kerbs, steps, thresholds."),
		_f("step_rate", "Ground", "Rise onto a step", "m/s", 0.5, 8.0, 0.1, 2.6,
			"How fast the body rises onto a step or settles off one."),
		_f("slope_limit", "Ground", "Steepest slope", "deg", 20.0, 60.0, 1.0, 42.0,
			"Ground steeper than this cannot be stood on."),
		_f("jump_height", "Ground", "Jump height", "m", 0.0, 1.2, 0.01, 0.48,
			"How high a jump lifts the feet. 0 switches jumping off."),
		_f("fall_gravity", "Ground", "Weight in the air", "x", 0.6, 3.0, 0.05, 1.35,
			"Gravity while falling, as a multiple of the real thing. Higher comes down sooner."),

		# --- Stride -------------------------------------------------------------
		_f("stride_walk", "Stride", "Steps a minute, walking", "/min", 80.0, 150.0, 1.0, 118.0,
			"How many steps a minute at a walk."),
		_f("stride_jog", "Stride", "Steps a minute, jogging", "/min", 130.0, 200.0, 1.0, 168.0,
			"How many steps a minute at a jog."),
		_f("stride_sprint", "Stride", "Steps a minute, sprinting", "/min", 180.0, 280.0, 1.0, 232.0,
			"How many steps a minute flat out."),
		_f("lean", "Stride", "Lean into speed", "deg", 0.0, 20.0, 0.5, 9.0,
			"How far the body leans forward at a full sprint."),
		_f("bob", "Stride", "Rise and fall", "mm", 0.0, 80.0, 1.0, 32.0,
			"How far the hips rise and fall with each step at a jog."),

		# --- View ---------------------------------------------------------------
		_f("view_distance", "View", "Camera distance", "m", 1.5, 6.0, 0.05, 3.1,
			"How far behind the camera sits on foot."),
		_f("view_height", "View", "Camera height", "m", 1.0, 2.2, 0.01, 1.58,
			"Height of the point the camera swings round."),
		_f("view_side", "View", "Camera to one side", "m", -1.0, 1.0, 0.01, 0.42,
			"How far to the right of the body the camera sits. Negative puts it on the left."),
		_f("aim_distance", "View", "Camera distance, aiming", "m", 0.6, 3.0, 0.05, 1.35,
			"How far behind the camera sits with the weapon up."),
		_f("aim_side", "View", "Camera to one side, aiming", "m", -1.0, 1.0, 0.01, 0.52,
			"How far over the shoulder the camera sits with the weapon up."),
		_f("view_fov", "View", "Field of view", "deg", 40.0, 90.0, 1.0, 62.0,
			"How wide the picture is on foot."),
		_f("aim_fov", "View", "Field of view, aiming", "deg", 25.0, 80.0, 1.0, 46.0,
			"How wide the picture is with the weapon up. Narrower brings the target closer."),
		_f("stick_turn", "View", "Stick turning speed", "deg/s", 60.0, 360.0, 5.0, 170.0,
			"How fast the right stick swings the view. Mouse speed is in the settings."),
		_f("aim_turn_share", "View", "Turning speed, aiming", "share", 0.2, 1.0, 0.01, 0.55,
			"Share of the turning speed kept with the weapon up, for finer aim."),
	]


static func _f(key: String, group: String, label: String, unit: String, lo: float, hi: float, step: float, value: float, tip: String) -> Dictionary:
	return {"key": key, "group": group, "label": label, "unit": unit, "min": lo, "max": hi, "step": step, "default": value, "tip": tip, "type": "float"}
