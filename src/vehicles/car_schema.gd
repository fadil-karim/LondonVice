extends RefCounted
## Every tunable number of a car: where it shows in the debug panel, its range, its
## default and what it does. The values themselves live in res://handling/car.json.

const VEHICLE := "car"

const DRIVE_REAR := 0
const DRIVE_FRONT := 1
const DRIVE_ALL := 2


static func entries() -> Array:
	return [
		# --- Body ---------------------------------------------------------------
		_f("mass", "Body", "Mass", "kg", 900.0, 2800.0, 10.0, 1700.0,
			"Weight of the whole car. More mass means slower to pick up speed and slower to stop turning."),
		_f("weight_front", "Body", "Weight on front axle", "share", 0.40, 0.66, 0.005, 0.52,
			"Share of the weight carried by the front wheels. More at the front runs wide; more at the rear swings the tail."),
		_f("com_height", "Body", "Centre of mass height", "m", 0.30, 0.90, 0.01, 0.52,
			"Higher makes the car lean, dive and squat more, and move more grip around when it does."),
		_f("inertia_yaw", "Body", "Resistance to turning", "kg m2", 1200.0, 6000.0, 50.0, 3100.0,
			"How slowly the car starts and stops rotating. High feels heavy and calm; low feels darty."),
		_f("inertia_pitch", "Body", "Resistance to pitching", "kg m2", 1000.0, 6000.0, 50.0, 2900.0,
			"How slowly the nose dips and lifts."),
		_f("inertia_roll", "Body", "Resistance to rolling", "kg m2", 250.0, 1500.0, 10.0, 640.0,
			"How slowly the body leans over in a corner."),
		_f("wheelbase", "Body", "Wheelbase", "m", 2.2, 3.4, 0.01, 2.90,
			"Distance between the front and rear axles. Longer is steadier and needs more road to turn."),
		_f("track", "Body", "Track width", "m", 1.3, 1.9, 0.01, 1.58,
			"Distance between left and right wheels. Wider leans less."),
		_f("wheel_radius", "Body", "Wheel radius", "m", 0.26, 0.42, 0.005, 0.34,
			"Rolling radius of the tyre. Changes gearing as well as the look."),

		# --- Suspension ---------------------------------------------------------
		_f("spring_front", "Suspension", "Front springs", "N/mm", 12.0, 90.0, 0.5, 30.0,
			"Stiffness at each front wheel. Softer rides and dives more; stiffer answers faster."),
		_f("spring_rear", "Suspension", "Rear springs", "N/mm", 12.0, 90.0, 0.5, 31.0,
			"Stiffness at each rear wheel. Softer squats more under power."),
		_f("damper_bump_front", "Suspension", "Front dampers, bump", "N s/m", 400.0, 9000.0, 50.0, 2500.0,
			"Resistance as a front wheel is pushed up. Too little and the nose keeps bobbing."),
		_f("damper_rebound_front", "Suspension", "Front dampers, rebound", "N s/m", 400.0, 12000.0, 50.0, 5400.0,
			"Resistance as a front wheel drops back down."),
		_f("damper_bump_rear", "Suspension", "Rear dampers, bump", "N s/m", 400.0, 9000.0, 50.0, 2400.0,
			"Resistance as a rear wheel is pushed up."),
		_f("damper_rebound_rear", "Suspension", "Rear dampers, rebound", "N s/m", 400.0, 12000.0, 50.0, 5200.0,
			"Resistance as a rear wheel drops back down."),
		_f("arb_front", "Suspension", "Front anti-roll bar", "N/mm", 0.0, 70.0, 0.5, 17.0,
			"Links the front wheels to cut body lean. Stiffer front makes the nose run wide sooner."),
		_f("arb_rear", "Suspension", "Rear anti-roll bar", "N/mm", 0.0, 70.0, 0.5, 9.0,
			"Links the rear wheels to cut body lean. Stiffer rear makes the tail step out sooner."),
		_f("bump_travel", "Suspension", "Upward travel", "m", 0.04, 0.16, 0.005, 0.085,
			"How far a wheel can rise before it hits the bump stop."),
		_f("droop_travel", "Suspension", "Downward travel", "m", 0.04, 0.20, 0.005, 0.105,
			"How far a wheel can drop before it leaves the road."),

		# --- Tyres --------------------------------------------------------------
		_f("grip", "Tyres", "Grip", "x weight", 0.5, 1.8, 0.01, 1.06,
			"Best grip on dry tarmac as a multiple of the load on the tyre. The master grip number."),
		_f("grip_front", "Tyres", "Front grip trim", "x", 0.75, 1.25, 0.01, 1.0,
			"Scales front grip only. Less runs wide; more tucks the nose in."),
		_f("grip_rear", "Tyres", "Rear grip trim", "x", 0.75, 1.25, 0.01, 1.0,
			"Scales rear grip only. Less lets the tail go; more plants it."),
		_f("grip_braking", "Tyres", "Braking and traction grip", "x", 0.7, 1.3, 0.01, 1.0,
			"Scales grip along the tyre. Sets stopping distance and how hard it launches."),
		_f("grip_cornering", "Tyres", "Cornering grip", "x", 0.7, 1.3, 0.01, 0.92,
			"Scales grip across the tyre. Sets how hard it corners."),
		_f("wet_grip", "Tyres", "Grip left in the wet", "share", 0.35, 1.0, 0.01, 0.69,
			"Share of dry grip that remains on a soaked road."),
		_f("slide_grip", "Tyres", "Grip left in a slide", "share", 0.55, 1.0, 0.01, 0.86,
			"Share of best grip that remains once the tyre is sliding. Higher makes slides easier to hold and catch."),
		_f("slide_onset", "Tyres", "How gradually grip fades", "x", 0.3, 8.0, 0.1, 2.2,
			"How far past the limit the tyre has to go before grip has faded. Higher is more gradual."),
		_f("peak_slip_angle", "Tyres", "Slip angle at best grip", "deg", 4.0, 16.0, 0.25, 8.0,
			"How far the tyre is turned across its path when it grips best. Higher feels softer and slower to answer."),
		_f("peak_slip_ratio", "Tyres", "Wheelspin at best grip", "share", 0.04, 0.30, 0.005, 0.11,
			"How much the tyre spins or drags when it pulls hardest."),
		_f("curve_shape", "Tyres", "Grip build-up", "", 1.5, 3.0, 0.05, 2.3,
			"Low builds grip steadily to the limit; high builds it early and then holds a long, flat warning zone."),
		_f("load_sensitivity", "Tyres", "Grip loss under load", "", 0.0, 0.35, 0.01, 0.10,
			"How much grip per kilo a tyre loses as it is loaded up. Makes the anti-roll bars matter."),
		_f("relax_side", "Tyres", "Sideways response distance", "m", 0.1, 1.5, 0.01, 0.45,
			"Distance the tyre rolls before cornering force builds. Longer feels lazier."),
		_f("relax_long", "Tyres", "Forward response distance", "m", 0.08, 1.0, 0.01, 0.22,
			"Distance the tyre rolls before drive or braking force builds."),
		_f("rolling_resistance", "Tyres", "Rolling drag", "", 0.0, 0.05, 0.001, 0.013,
			"Drag from the tyres as a share of weight."),

		# --- Engine and gearbox -------------------------------------------------
		_e("drive_layout", "Engine and gearbox", "Driven wheels", ["Rear", "Front", "All four"], DRIVE_REAR,
			"Which wheels the engine turns. Rear swings the tail under power; front drags the nose wide."),
		_f("peak_torque", "Engine and gearbox", "Engine torque", "N m", 120.0, 1000.0, 5.0, 380.0,
			"Pulling power of the engine. The main number for acceleration."),
		_f("redline", "Engine and gearbox", "Rev limit", "rpm", 4000.0, 9000.0, 50.0, 6500.0,
			"Engine speed where the limiter cuts in."),
		_f("idle_rpm", "Engine and gearbox", "Idle speed", "rpm", 500.0, 1500.0, 10.0, 800.0,
			"Engine speed with no throttle."),
		_f("stall_rpm", "Engine and gearbox", "Pull-away revs", "rpm", 1200.0, 4000.0, 50.0, 2300.0,
			"Engine speed the gearbox lets it reach at full throttle from rest."),
		_f("launch_boost", "Engine and gearbox", "Pull-away boost", "x", 0.0, 1.5, 0.05, 0.6,
			"Extra shove from the gearbox while pulling away, like a torque converter."),
		_f("engine_inertia", "Engine and gearbox", "Engine flywheel", "kg m2", 0.08, 0.6, 0.01, 0.22,
			"How lazily the engine and wheels spin up together. Higher makes wheelspin build more slowly."),
		_f("engine_braking", "Engine and gearbox", "Engine braking", "N m", 0.0, 200.0, 5.0, 60.0,
			"Drag from the engine when the throttle is closed."),
		_a("gear_ratios", "Engine and gearbox", "Gear ratios", [4.71, 3.14, 2.11, 1.67, 1.29, 1.0, 0.84, 0.67],
			"Forward gears, lowest first. Edit in the file."),
		_f("reverse_ratio", "Engine and gearbox", "Reverse ratio", "", 2.0, 5.0, 0.01, 3.30,
			"Reverse gear."),
		_f("final_drive", "Engine and gearbox", "Final drive", "", 2.0, 5.5, 0.01, 3.15,
			"Overall gearing. Higher accelerates harder and tops out sooner."),
		_f("shift_time", "Engine and gearbox", "Gear change time", "s", 0.05, 0.8, 0.01, 0.20,
			"How long drive is interrupted on each change."),
		_f("drivetrain_efficiency", "Engine and gearbox", "Drivetrain efficiency", "share", 0.7, 1.0, 0.01, 0.90,
			"Share of engine torque that reaches the wheels."),
		_f("diff_lock", "Engine and gearbox", "Differential lock", "share", 0.0, 1.0, 0.01, 0.30,
			"How much the driven wheels are forced to turn together. More gives stronger, steadier power slides."),
		_f("top_speed", "Engine and gearbox", "Speed limiter", "km/h", 80.0, 320.0, 5.0, 250.0,
			"Speed at which the engine stops pushing."),
		_a("torque_curve", "Engine and gearbox", "Torque curve",
			[[800.0, 0.56], [1400.0, 0.80], [1900.0, 1.0], [4500.0, 1.0], [5500.0, 0.93], [6200.0, 0.84], [6700.0, 0.70]],
			"Share of engine torque at each engine speed. Edit in the file."),

		# --- Brakes -------------------------------------------------------------
		_f("brake_torque", "Brakes", "Brake strength", "N m", 1500.0, 14000.0, 50.0, 7200.0,
			"Total stopping torque at full pedal. Beyond what the tyres can use, it only makes them lock sooner."),
		_f("brake_bias", "Brakes", "Front brake share", "share", 0.40, 0.85, 0.005, 0.64,
			"Share of braking done by the front wheels. Too far back and the tail comes round under braking."),
		_f("handbrake_torque", "Brakes", "Handbrake strength", "N m", 500.0, 8000.0, 50.0, 3600.0,
			"Torque the handbrake puts on the rear wheels."),
		_b("abs", "Brakes", "Anti-lock brakes", true,
			"Stops the wheels locking so the car still steers under full braking."),
		_f("brake_fade", "Brakes", "Brake fade when hot", "share", 0.0, 0.7, 0.01, 0.35,
			"Share of brake strength lost once the brakes are cooked."),

		# --- Steering -----------------------------------------------------------
		_f("steer_lock", "Steering", "Full lock", "deg", 18.0, 48.0, 0.5, 35.0,
			"How far the front wheels turn at walking pace."),
		_f("steer_speed", "Steering", "Steering speed, stick", "locks/s", 0.6, 8.0, 0.05, 2.8,
			"How fast the wheels follow the stick. Lower feels heavier."),
		_f("steer_speed_keys", "Steering", "Steering speed, keys", "locks/s", 0.4, 6.0, 0.05, 1.7,
			"How fast the wheels turn while a steering key is held."),
		_f("steer_return_keys", "Steering", "Self-centring, keys", "locks/s", 0.4, 8.0, 0.05, 2.6,
			"How fast the wheels straighten when the keys are released."),
		_f("steer_limit_g", "Steering", "Steering reach at speed", "g", 0.6, 2.5, 0.05, 1.25,
			"Caps how much turn full stick asks for as speed rises. Lower is calmer; higher lets you overdrive the front tyres."),
		_f("steer_slip_allowance", "Steering", "Extra lock at speed", "deg", 0.0, 14.0, 0.25, 6.0,
			"Lock kept in hand at speed so the front tyres can still be worked up to their limit."),
		_f("steer_curve", "Steering", "Stick curve", "", 1.0, 3.0, 0.05, 1.5,
			"1 is linear. Higher gives finer control around the centre of the stick."),
		_f("ackermann", "Steering", "Inner wheel turns tighter", "share", 0.0, 1.0, 0.05, 0.6,
			"How much more the inside front wheel turns than the outside one."),
		_f("countersteer_assist", "Steering", "Slide catching help", "share", 0.0, 1.0, 0.05, 0.5,
			"How much the front wheels turn into a slide by themselves, like letting the wheel run through your hands."),

		# --- Driver aids --------------------------------------------------------
		_f("traction_control", "Driver aids", "Traction control", "share", 0.0, 1.0, 0.05, 0.35,
			"How firmly wheelspin is reined in. 0 is off; 1 allows almost none."),
		_f("stability_control", "Driver aids", "Stability control", "share", 0.0, 1.0, 0.05, 0.50,
			"How early a slide is reined in by easing the engine and braking one front wheel. 0 is off; 1 allows almost no slide."),

		# --- Air ----------------------------------------------------------------
		_f("drag_area", "Air", "Drag", "m2", 0.3, 1.6, 0.01, 0.69,
			"Air drag head-on. Sets top speed and how quickly it slows when you lift."),
		_f("side_drag_area", "Air", "Sideways drag", "m2", 0.5, 5.0, 0.1, 2.4,
			"Air drag when travelling sideways."),

		# --- Wear ---------------------------------------------------------------
		_f("wear_rate", "Wear", "How fast knocks add up", "x", 0.0, 4.0, 0.1, 1.0,
			"Scales the wear from hits and hard landings. 0 switches wear off."),
		_f("wear_pull", "Wear", "Worst steering pull", "deg", 0.0, 4.0, 0.1, 1.6,
			"How far a badly knocked wheel can end up pointing off-line."),
	]


static func _f(key: String, group: String, label: String, unit: String, lo: float, hi: float, step: float, value: float, tip: String) -> Dictionary:
	return {"key": key, "group": group, "label": label, "unit": unit, "min": lo, "max": hi, "step": step, "default": value, "tip": tip, "type": "float"}


static func _b(key: String, group: String, label: String, value: bool, tip: String) -> Dictionary:
	return {"key": key, "group": group, "label": label, "unit": "", "min": 0.0, "max": 1.0, "step": 1.0, "default": 1.0 if value else 0.0, "tip": tip, "type": "bool"}


static func _e(key: String, group: String, label: String, options: Array, value: int, tip: String) -> Dictionary:
	return {"key": key, "group": group, "label": label, "unit": "", "min": 0.0, "max": float(options.size() - 1), "step": 1.0, "default": float(value), "tip": tip, "type": "enum", "options": options}


static func _a(key: String, group: String, label: String, value: Array, tip: String) -> Dictionary:
	return {"key": key, "group": group, "label": label, "unit": "", "default": value, "tip": tip, "type": "array"}
