extends Node3D
## The modelled car is checked by its numbers, against the handling file the physics
## uses: wheels where the physics has them, a body the size of the collision box, every
## lamp present on both sides, and wheel arches that clear the tyres at full lock and
## full bump.
##
##   godot --headless --path . res://tests/check_model.tscn [-- bump=0.12 lock=40]
##
## bump (metres) and lock (degrees) stand in for the handling file's values, to see how
## much room the arches have left before a change to the suspension or steering is made.

const ModelKit := preload("res://src/vehicles/model_kit.gd")
const BodyKit := preload("res://src/vehicles/body_kit.gd")
const Handling := preload("res://src/vehicles/handling.gd")
const Schema := preload("res://src/vehicles/car_schema.gd")

const MODEL := "res://assets/vehicles/warden/warden.glb"
## Rings of points around each tyre: [distance along the axle as a share of the tyre's
## half-width, share of the tyre's radius]. Lines from the hub to these must be clear.
const TYRE_RINGS: Array = [[-1.0, 0.94], [-0.6, 1.0], [0.0, 1.0], [0.6, 1.0], [1.0, 0.94]]
const RING_STEPS := 36

var _failures: int = 0


func _ready() -> void:
	var p: Dictionary = Handling.load_values(Schema.VEHICLE, Schema.entries(), false)
	var wheelbase: float = float(p["wheelbase"])
	var track: float = float(p["track"])
	var radius: float = float(p["wheel_radius"])
	var bump: float = float(p["bump_travel"])
	var lock: float = deg_to_rad(float(p["steer_lock"]))
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("bump="):
			bump = arg.substr(5).to_float()
		elif arg.begins_with("lock="):
			lock = deg_to_rad(arg.substr(5).to_float())

	var model: Dictionary = ModelKit.load_model(MODEL)
	if model.is_empty():
		print("MODEL FAILED: %s could not be read (run godot --headless --path . --import first)" % MODEL)
		get_tree().quit(1)
		return

	# Wheels where the physics has them.
	var spots: Array = model["wheel_positions"]
	var wanted: Array[Vector3] = [
		Vector3(-track * 0.5, radius, -wheelbase * 0.5), Vector3(track * 0.5, radius, -wheelbase * 0.5),
		Vector3(-track * 0.5, radius, wheelbase * 0.5), Vector3(track * 0.5, radius, wheelbase * 0.5)]
	var names: Array[String] = ["front left", "front right", "rear left", "rear right"]
	var tyre_half_width: float = 0.0
	for i: int in 4:
		var spot: Vector3 = spots[i]
		_check("%s hub at %s" % [names[i], _v(spot)], spot.distance_to(wanted[i]) < 0.005, "the physics has it at %s" % _v(wanted[i]))
		var wheel: ArrayMesh = (model["wheels"] as Array)[i]
		var points: PackedVector3Array = wheel.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var reach: float = 0.0
		var outer: float = 0.0
		for point: Vector3 in points:
			reach = maxf(reach, Vector2(point.y, point.z).length())
			outer = maxf(outer, point.x * signf(spot.x))
			tyre_half_width = maxf(tyre_half_width, absf(point.x))
		_check("%s tyre radius %.3f m" % [names[i], reach], absf(reach - radius) < 0.005, "the physics rolls on %.3f m" % radius)
		_check("%s wheel faces outwards" % names[i], outer > 0.11, "its centre cap is on the inside")

	# A body the size of the box the physics collides with (see car.gd, _layout_collision).
	var body: ArrayMesh = model["body"]
	var bounds: AABB = model["bounds"]
	var box_front: float = -(wheelbase * 0.5 + 0.88)
	var box_back: float = wheelbase * 0.5 + 1.05
	_check("nose at %.2f m" % bounds.position.z, absf(bounds.position.z - box_front) < 0.08, "the collision box ends at %.2f" % box_front)
	_check("tail at %.2f m" % bounds.end.z, absf(bounds.end.z - box_back) < 0.08, "the collision box ends at %.2f" % box_back)
	_check("roof at %.2f m" % bounds.end.y, bounds.end.y > 1.36 and bounds.end.y < 1.52, "the collision box tops out at 1.40")
	_check("underside %.2f m off the road" % bounds.position.y, bounds.position.y > 0.12, "it would scrape")
	_check("width %.2f m over the mirrors" % bounds.size.x, bounds.size.x < 2.3 and absf(bounds.position.x + bounds.end.x) < 0.01, "too wide or lopsided")

	# What each face is made of, by side.
	var solid: Array = body.surface_get_arrays(0)
	var body_points: PackedVector3Array = solid[Mesh.ARRAY_VERTEX]
	var body_colors: PackedColorArray = solid[Mesh.ARRAY_COLOR]
	var counts: Dictionary = {}
	var skin_half_width: float = 0.0
	for i: int in body_points.size():
		var kind: int = roundi(body_colors[i].a * 20.0)
		var key: String = "%d%s" % [kind, "L" if body_points[i].x < 0.0 else "R"]
		counts[key] = int(counts.get(key, 0)) + 1
		if kind >= 19 and body_points[i].y < 0.85:
			skin_half_width = maxf(skin_half_width, absf(body_points[i].x))
	_check("body %.2f m wide below the windows" % (skin_half_width * 2.0), absf(skin_half_width - (track * 0.5 + 0.13)) < 0.03, "the collision box is %.2f m wide" % (track + 0.26))
	var lamps: Dictionary = {
		"headlamps": BodyKit.KIND_HEAD, "tail lamps": BodyKit.KIND_TAIL, "reversing lamps": BodyKit.KIND_REVERSE,
		"paint": BodyKit.KIND_PAINT, "number plates": BodyKit.KIND_PLATE}
	for lamp: String in lamps:
		var kind: int = roundi(float(lamps[lamp]) * 20.0)
		_check("%s on both sides" % lamp, counts.has("%dL" % kind) and counts.has("%dR" % kind), "missing on one side")
	var left_kind: int = roundi(BodyKit.KIND_INDICATOR_LEFT * 20.0)
	var right_kind: int = roundi(BodyKit.KIND_INDICATOR_RIGHT * 20.0)
	_check("left indicators only on the left", counts.has("%dL" % left_kind) and not counts.has("%dR" % left_kind), "the sides are mixed up")
	_check("right indicators only on the right", counts.has("%dR" % right_kind) and not counts.has("%dL" % right_kind), "the sides are mixed up")
	_check("glass is a see-through surface of its own", body.get_surface_count() == 2, "%d surfaces" % body.get_surface_count())
	var lights: Array = model["headlights"]
	_check("headlamp beams have somewhere to start", lights.size() == 2 and (lights[0] as Vector3).x < -0.4 and (lights[1] as Vector3).x > 0.4, "no headlamp centres found")
	_check("steering wheel on the right", model["steering_wheel"] != null and (model["steering_wheel_transform"] as Transform3D).origin.x > 0.2, "none, or on the wrong side for a British car")
	var column: Vector3 = (model["steering_wheel_transform"] as Transform3D).basis.y
	_check("steering column leans back towards the driver", column.z > 0.5 and column.y > 0.1, "its turning axis points %s" % _v(column))

	# Wheel arches: with the body as a solid wall, a line from each hub to any point on its
	# tyre must be clear, wherever the suspension and the steering can put the wheel.
	var wall: StaticBody3D = StaticBody3D.new()
	var shape: CollisionShape3D = CollisionShape3D.new()
	var trimesh: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
	trimesh.backface_collision = true
	trimesh.set_faces(body.get_faces())
	shape.shape = trimesh
	wall.add_child(shape)
	add_child(wall)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var tightest: String = ""
	var blocked: int = 0
	var lines: int = 0
	for i: int in 4:
		var hub_rest: Vector3 = wanted[i]
		var steers: Array[float] = [0.0]
		if i < 2:
			steers = [-lock, 0.0, lock]
		for lift: float in [0.0, bump]:
			for steer: float in steers:
				var hub: Vector3 = hub_rest + Vector3(0.0, lift, 0.0)
				var turn: Basis = Basis(Vector3.UP, -steer)
				for ring: Array in TYRE_RINGS:
					for step: int in RING_STEPS:
						var angle: float = TAU * float(step) / float(RING_STEPS)
						var local: Vector3 = Vector3(float(ring[0]) * tyre_half_width, sin(angle) * radius * float(ring[1]), cos(angle) * radius * float(ring[1]))
						var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(hub, hub + turn * local)
						query.hit_back_faces = true
						query.hit_from_inside = true
						lines += 1
						if not space.intersect_ray(query).is_empty():
							blocked += 1
							if tightest.is_empty():
								tightest = "%s wheel, %.0f mm up, steered %.0f degrees" % [names[i], lift * 1000.0, rad_to_deg(steer)]
	_check("arches clear the tyres %.0f mm up and steered %.0f degrees (%d lines tried)" % [bump * 1000.0, rad_to_deg(lock), lines], blocked == 0, "%d lines blocked, first at: %s" % [blocked, tightest])

	print("\nMODEL OK" if _failures == 0 else "\n%d MODEL CHECKS FAILED" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _check(what: String, passed: bool, otherwise: String) -> void:
	if not passed:
		_failures += 1
	print("%-74s %s" % [what, "ok" if passed else "FAILED: " + otherwise])


func _v(v: Vector3) -> String:
	return "(%.3f, %.3f, %.3f)" % [v.x, v.y, v.z]
