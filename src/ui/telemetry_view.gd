extends Control
## Live readouts for the handling panel, drawn rather than laid out so they can update
## every frame for next to nothing: speed and revs, pedals, a plot of how hard the car is
## cornering against how hard it is braking or pulling, and what each tyre is doing.

const Kit := preload("res://src/ui/ui_kit.gd")
const MPH := 2.23694

var vehicle: RigidBody3D = null
var meters: RefCounted = null

var _trail: PackedVector2Array = PackedVector2Array()


func _draw() -> void:
	if vehicle == null or not is_instance_valid(vehicle):
		return
	var font: Font = get_theme_default_font()
	var w: float = size.x
	draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.04))

	var speed: float = float(vehicle.get(&"forward_speed"))
	var accel: Vector3 = vehicle.get(&"accel_g")
	var reverse: bool = int(vehicle.get(&"gear_direction")) < 0
	var gear_text: String = "R" if reverse else str(int(vehicle.get(&"gear")))

	# Headline: speed, gear, revs.
	draw_string(font, Vector2(12, 34), "%d" % roundi(absf(speed) * MPH), HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Kit.TEXT)
	draw_string(font, Vector2(72, 34), "mph", HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.TEXT_DIM)
	draw_string(font, Vector2(116, 34), "gear %s" % gear_text, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_BODY, Kit.TEXT)
	draw_string(font, Vector2(190, 34), "%d rpm" % (roundi(float(vehicle.get(&"engine_rpm")) / 10.0) * 10), HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_BODY, Kit.TEXT)

	# Pedals and steering.
	_bar(font, Vector2(12, 50), "Throttle", float(vehicle.get(&"throttle_applied")) * (1.0 - float(vehicle.get(&"power_cut"))), float(vehicle.get(&"throttle_applied")), Kit.GOOD)
	_bar(font, Vector2(12, 72), "Brake", float(vehicle.get(&"brake_applied")), float(vehicle.get(&"brake_applied")), Kit.BAD)
	var steer_deg: float = rad_to_deg(float(vehicle.get(&"steer_angle")))
	draw_string(font, Vector2(12, 108), "Steering %+.0f°" % steer_deg, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.TEXT)
	draw_string(font, Vector2(12, 128), "Tail slide %+.0f°" % rad_to_deg(float(vehicle.get(&"rear_slide_angle"))), HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.TEXT)
	draw_string(font, Vector2(12, 148), "Side %+.2f g   Fwd %+.2f g" % [accel.x, -accel.z], HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.TEXT)

	# Which helpers are stepping in.
	var aids: bool = vehicle.get(&"aids_active")
	draw_string(font, Vector2(12, 168), "Driver aids working" if aids else "Driver aids quiet", HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.WARN if aids else Kit.TEXT_DIM)

	# Wear.
	var wear: Dictionary = vehicle.call(&"wear_report")
	draw_string(font, Vector2(12, 198), "Wear: tracking %d%%, brakes %d%%, engine %d%%, knocks %d" % [
		roundi(float(wear["alignment"]) * 100.0), roundi(float(wear["brakes"]) * 100.0),
		roundi(float(wear["engine"]) * 100.0), int(wear["knocks"])],
		HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.TEXT_DIM)
	if meters != null and str(meters.get(&"timing")) != "":
		var label: String = "0 to 60: %.1f s" % float(meters.get(&"timing_value")) if str(meters.get(&"timing")) == "launch" else "Stopping: %.1f m" % float(meters.get(&"timing_value"))
		draw_string(font, Vector2(12, 222), label, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.ACCENT)

	# Grip plot: sideways g across, braking up, pulling down. The ring is 1 g.
	var centre: Vector2 = Vector2(w - 262.0, 92.0)
	var ring: float = 62.0
	draw_arc(centre, ring, 0.0, TAU, 48, Color(1, 1, 1, 0.22), 1.0, true)
	draw_arc(centre, ring * 0.5, 0.0, TAU, 32, Color(1, 1, 1, 0.10), 1.0, true)
	draw_line(centre - Vector2(ring, 0), centre + Vector2(ring, 0), Color(1, 1, 1, 0.10))
	draw_line(centre - Vector2(0, ring), centre + Vector2(0, ring), Color(1, 1, 1, 0.10))
	var dot: Vector2 = centre + Vector2(accel.x, -accel.z).limit_length(1.6) * ring
	_trail.append(dot)
	if _trail.size() > 90:
		_trail.remove_at(0)
	for i: int in _trail.size():
		draw_circle(_trail[i], 1.5, Color(Kit.ACCENT, 0.5 * float(i) / float(_trail.size())))
	draw_circle(dot, 4.0, Kit.ACCENT)
	draw_string(font, centre + Vector2(-ring, ring + 18.0), "grip used (ring = 1 g)", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Kit.TEXT_DIM)

	# Tyres: a box per wheel, taller with more load, redder the further past its best grip.
	var wheels: Array = vehicle.get(&"wheels")
	var names: Array[String] = ["FL", "FR", "RL", "RR"]
	var origin: Vector2 = Vector2(w - 150.0, 20.0)
	for i: int in mini(wheels.size(), 4):
		var wheel: RefCounted = wheels[i]
		var cell: Vector2 = origin + Vector2(float(i % 2) * 72.0, float(i / 2) * 96.0)
		var load_share: float = clampf(float(wheel.get(&"load")) / maxf(float(wheel.get(&"static_load")), 1.0), 0.0, 2.2)
		var slip: float = float(wheel.get(&"slip_total"))
		var colour: Color = Kit.GOOD.lerp(Kit.WARN, clampf(slip - 0.6, 0.0, 1.0)).lerp(Kit.BAD, clampf(slip - 1.4, 0.0, 1.0))
		if not bool(wheel.get(&"in_contact")):
			colour = Color(1, 1, 1, 0.15)
		draw_rect(Rect2(cell, Vector2(58.0, 72.0)), Color(1, 1, 1, 0.06))
		var tall: float = 70.0 * load_share / 2.2
		draw_rect(Rect2(cell + Vector2(1.0, 71.0 - tall), Vector2(56.0, tall)), Color(colour, 0.75))
		draw_string(font, cell + Vector2(4.0, 14.0), names[i], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Kit.TEXT)
		draw_string(font, cell + Vector2(4.0, 86.0), str(wheel.get(&"surface")) if bool(wheel.get(&"in_contact")) else "air", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Kit.TEXT_DIM)


func _bar(font: Font, at: Vector2, text: String, value: float, asked: float, colour: Color) -> void:
	draw_string(font, at + Vector2(0.0, 13.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_SMALL, Kit.TEXT_DIM)
	var box: Rect2 = Rect2(at + Vector2(74.0, 2.0), Vector2(150.0, 13.0))
	draw_rect(box, Color(1, 1, 1, 0.08))
	# What the driver asked for, faint; what the car is actually doing, solid.
	draw_rect(Rect2(box.position, Vector2(box.size.x * clampf(asked, 0.0, 1.0), box.size.y)), Color(colour, 0.3))
	draw_rect(Rect2(box.position, Vector2(box.size.x * clampf(value, 0.0, 1.0), box.size.y)), colour)
