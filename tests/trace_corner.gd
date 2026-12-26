extends Node
## Diagnostic: settles the car on a 40 m circle at 0.62 g, then lifts off, brakes or
## floors it for two seconds with the stick held, printing what the car does ten times a
## second. Use it to see why a handling change moved a number in the tests.
##
##   godot --headless --fixed-fps 120 res://tests/trace_corner.tscn -- lift|brake|power

const Car := preload("res://src/vehicles/car.gd")
const Track := preload("res://src/world/test_track.gd")
var car: RigidBody3D

func _ready() -> void:
	add_child(Track.new())
	car = Car.new()
	add_child(car)
	car.place(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.02, 0.0)))
	_run.call_deferred()

func _run() -> void:
	var what: String = "lift"
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() > 0:
		what = args[0]
	for i: int in 72:
		await get_tree().physics_frame
	var radius: float = 40.0
	var centre: Vector3 = car.global_position + Vector3(radius, 0.0, 0.0)
	var speed: float = sqrt(0.62 * 9.8 * radius)
	var integral: float = 0.0
	var throttle_i: float = 0.0
	var t: float = 0.0
	var steer_held: float = 0.0
	var phase_start: float = 24.0
	while t < phase_start + 4.0:
		var to_car: Vector3 = car.global_position - centre
		to_car.y = 0.0
		var rho: float = to_car.length()
		var error: float = rho - radius
		var radial: Vector3 = to_car / maxf(rho, 0.01)
		var tangent: Vector3 = Vector3(-radial.z, 0.0, radial.x)
		var fwd: Vector3 = -car.global_transform.basis.z
		var heading_error: float = atan2(fwd.cross(tangent).y, fwd.dot(tangent))
		if t < phase_start:
			integral = clampf(integral + error * (1.0 / 120.0) * 0.25, -1.0, 1.0)
			steer_held = clampf(0.3 + error * 0.22 - heading_error * 1.6 + integral, -1.0, 1.0)
			var v: float = car.forward_speed
			var target: float = minf(6.0 + t * 0.6, speed)
			throttle_i = clampf(throttle_i + (target - v) * 0.3 / 120.0, 0.0, 0.5)
			car.controls.throttle = clampf((target - v) * 0.3 + throttle_i, 0.0, 0.6)
			car.controls.steer = steer_held
		elif t < phase_start + 2.0:
			car.controls.steer = steer_held
			if what == "lift":
				car.controls.throttle = 0.0
			elif what == "brake":
				car.controls.throttle = 0.0
				car.controls.brake = 0.55
			else:
				car.controls.throttle = 1.0
		else:
			car.controls.steer = steer_held * 0.6
			car.controls.throttle = 0.15
			car.controls.brake = 0.0
		await get_tree().physics_frame
		t += 1.0 / 120.0
		var k: int = int(round(t * 120.0))
		if t > phase_start - 0.3 and k % 12 == 0:
			var w: Array = car.wheels
			print("t=%5.2f v=%5.2f err=%5.2f stick=%.2f ang=%5.1f slide=%6.1f yaw=%5.1f latg=%5.2f lng=%5.2f gear=%d rpm=%4.0f cut=%.2f | load %4.0f %4.0f %4.0f %4.0f | slipA %5.1f %5.1f %5.1f %5.1f | sr %5.2f %5.2f %5.2f %5.2f" % [t, car.forward_speed, error, car.controls.steer, rad_to_deg(car.steer_angle), rad_to_deg(car.rear_slide_angle), rad_to_deg(-car.angular_velocity.y), car.accel_g.x, -car.accel_g.z, car.gear, car.engine_rpm, car.power_cut,
				w[0].load, w[1].load, w[2].load, w[3].load, rad_to_deg(w[0].slip_angle), rad_to_deg(w[1].slip_angle), rad_to_deg(w[2].slip_angle), rad_to_deg(w[3].slip_angle), w[0].slip_ratio, w[1].slip_ratio, w[2].slip_ratio, w[3].slip_ratio])
	get_tree().quit(0)
