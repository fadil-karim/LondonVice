extends Node3D
## Every shot in the air.
##
## A shot is not a line drawn to whatever is under the aiming mark. Each bullet or pellet
## leaves the muzzle at its real speed and is carried forward every physics tick: it slows
## in the air, drops under gravity, takes time to arrive, and stops at the first thing it
## meets. Whoever wants to know about hits (the marks and sparks, the targets, the tests)
## listens to `struck`.

const LAYER_WORLD := 1
const LAYER_PROPS := 2
const LAYER_VEHICLES := 4
const LAYER_PEOPLE := 16
const LAYER_TARGETS := 32
const MASK := LAYER_WORLD | LAYER_PROPS | LAYER_VEHICLES | LAYER_PEOPLE | LAYER_TARGETS
const GRAVITY := 9.81
## Nothing flies for longer than this, seconds.
const LONGEST_FLIGHT := 4.0
## How long a shot's streak is, as seconds of its flight, and the longest it may be.
const STREAK_TIME := 0.011
const STREAK_MOST := 7.0
const STREAKS := 96

## A shot met something. `hit` holds: position, normal, collider, surface (StringName),
## direction, speed (m/s on arrival), energy (joules), mass (kg), distance (m flown),
## flight (seconds), from (where it was fired from), weapon (the weapon object or null).
signal struck(hit: Dictionary)
## A shot ran out of reach without meeting anything.
signal lost(shot: Dictionary)

var flying: Array[Dictionary] = []

var _ray: PhysicsRayQueryParameters3D = null
var _streaks: MultiMeshInstance3D = null


func _ready() -> void:
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = MASK
	_ray.hit_back_faces = false
	_build_streaks()


## Sends one projectile on its way. `speed_kept` is the share of its speed it still has
## after 100 m. `ignore` is whoever fired it, so a shot cannot hit its own shooter.
func launch(from: Vector3, direction: Vector3, speed: float, mass_kg: float, speed_kept: float, reach: float, weapon: Object = null, ignore: RID = RID(), streak: float = 0.4) -> void:
	flying.append({
		"at": from, "from": from, "velocity": direction.normalized() * speed, "mass": mass_kg,
		# Speed falls away with distance: after `fade` metres it is down to 37 per cent.
		"fade": -100.0 / log(clampf(speed_kept, 0.02, 0.999)),
		"reach": reach, "flown": 0.0, "flight": 0.0, "weapon": weapon, "ignore": ignore,
		"streak": streak,
	})


## Time for a shot to fly `distance` metres on the level, and how far it drops on the way.
## Returns [seconds, metres]. The sights use this to be zeroed at a range.
static func flight_to(distance: float, speed: float, speed_kept: float) -> Array[float]:
	var fade: float = -100.0 / log(clampf(speed_kept, 0.02, 0.999))
	var seconds: float = fade / maxf(speed, 1.0) * (exp(distance / fade) - 1.0)
	return [seconds, 0.5 * GRAVITY * seconds * seconds]


func _physics_process(dt: float) -> void:
	if flying.is_empty():
		return
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var i: int = 0
	while i < flying.size():
		var shot: Dictionary = flying[i]
		var at: Vector3 = shot["at"]
		var velocity: Vector3 = shot["velocity"]
		var next: Vector3 = at + velocity * dt + Vector3.DOWN * (0.5 * GRAVITY * dt * dt)
		_ray.from = at
		_ray.to = next
		var ignore: RID = shot["ignore"]
		_ray.exclude = [ignore] if ignore.is_valid() else []
		var hit: Dictionary = space.intersect_ray(_ray)
		if not hit.is_empty():
			var where: Vector3 = hit["position"]
			var travelled: float = at.distance_to(where)
			var speed: float = velocity.length()
			var mass: float = shot["mass"]
			var collider: Object = hit["collider"]
			struck.emit({
				"position": where, "normal": hit["normal"], "collider": collider,
				"surface": _surface_of(collider), "direction": velocity / maxf(speed, 0.001),
				"speed": speed, "energy": 0.5 * mass * speed * speed, "mass": mass,
				"distance": float(shot["flown"]) + travelled,
				"flight": float(shot["flight"]) + travelled / maxf(speed, 0.001),
				"from": shot["from"], "weapon": shot["weapon"],
			})
			flying.remove_at(i)
			continue
		var step: float = at.distance_to(next)
		velocity += Vector3.DOWN * (GRAVITY * dt)
		velocity *= exp(-step / float(shot["fade"]))
		shot["at"] = next
		shot["velocity"] = velocity
		shot["flown"] = float(shot["flown"]) + step
		shot["flight"] = float(shot["flight"]) + dt
		if float(shot["flown"]) > float(shot["reach"]) or float(shot["flight"]) > LONGEST_FLIGHT or next.y < -50.0:
			lost.emit(shot)
			flying.remove_at(i)
			continue
		i += 1


func _process(_delta: float) -> void:
	# The streaks are drawn where each shot is at this moment, between two physics ticks.
	var multimesh: MultiMesh = _streaks.multimesh
	var ahead: float = Engine.get_physics_interpolation_fraction() / float(Engine.physics_ticks_per_second)
	var shown: int = mini(flying.size(), STREAKS)
	for i: int in shown:
		var shot: Dictionary = flying[i]
		var velocity: Vector3 = shot["velocity"]
		var speed: float = velocity.length()
		var head: Vector3 = (shot["at"] as Vector3) + velocity * ahead
		var flown: float = float(shot["flown"]) + speed * ahead
		var length: float = minf(minf(speed * STREAK_TIME, STREAK_MOST), flown)
		if length < 0.05 or speed < 1.0:
			multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), head))
			continue
		var forward: Vector3 = velocity / speed
		var side: Vector3 = forward.cross(Vector3.UP)
		side = side.normalized() if side.length_squared() > 1.0e-6 else Vector3.RIGHT
		var up: Vector3 = side.cross(forward)
		multimesh.set_instance_transform(i, Transform3D(Basis(side, up, -forward * length), head - forward * length * 0.5))
		multimesh.set_instance_color(i, Color(1.0, 1.0, 1.0, float(shot["streak"])))
	multimesh.visible_instance_count = shown


func _surface_of(collider: Object) -> StringName:
	if collider == null:
		return &"road"
	if collider.has_meta(&"surface"):
		return StringName(str(collider.get_meta(&"surface")))
	return &"vehicle" if collider is RigidBody3D else &"road"


func _build_streaks() -> void:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = Vector3(0.014, 0.014, 1.0)
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.vertex_color_use_as_albedo = true
	material.albedo_color = Color(1.0, 0.86, 0.60)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material = material
	var multimesh: MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = mesh
	multimesh.instance_count = STREAKS
	multimesh.visible_instance_count = 0
	_streaks = MultiMeshInstance3D.new()
	_streaks.name = "Streaks"
	_streaks.multimesh = multimesh
	_streaks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_streaks.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# Shots can be anywhere, so the batch is never culled as a whole.
	_streaks.custom_aabb = AABB(Vector3(-4000.0, -100.0, -4000.0), Vector3(8000.0, 800.0, 8000.0))
	_streaks.top_level = true
	add_child(_streaks)
