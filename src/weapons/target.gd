extends Node3D
## A steel target for trying the weapons on.
##
## Three kinds. A plate on a post is hinged at the ground and leans a little towards the
## shooter against a stop: a hit shoves it with the momentum the shot arrived with, and if
## that carries it past upright it falls, lies there a few seconds and stands itself up
## again. A gong hangs from a frame: it rings and swings and never falls. A board is a
## ringed card on a backing, there to show where the shots are landing.
##
## The node's -Z is the side it is shot at from. Nothing here is a rigid body: the plate
## and the gong each turn about one hinge, worked out in a few lines below, so a row of
## them costs nothing while nobody is shooting.

const KIND_PLATE := &"plate"
const KIND_GONG := &"gong"
const KIND_BOARD := &"board"

const LAYER_VEHICLES := 4
const LAYER_TARGETS := 32
const GRAVITY := 9.81

## The plate and its post: sizes in metres, weights in kilograms.
const PLATE_RADIUS := 0.15
const PLATE_CENTRE := 1.25
const PLATE_MASS := 5.5
const POST_HEIGHT := 1.10
const POST_MASS := 4.0
## How far it leans towards the shooter at rest, radians.
const LEAN := 0.07
const FLAT := 1.50
const STAY_DOWN := 3.5
const STAND_TIME := 0.9

## The gong: a square of steel hanging from two chains.
const GONG_SIZE := 0.46
const GONG_MASS := 16.0
const GONG_DROP := 0.55
const GONG_TOP := 1.75

## It was hit: how hard, 0 to 1.
signal rang(at: Vector3, strength: float)
## A plate went over and hit the ground.
signal fell(at: Vector3)

var kind: StringName = KIND_PLATE
## How many times it has been knocked down, and hit, since it was set up.
var falls: int = 0
var hits: int = 0
## True while a plate is up and can be knocked down.
var standing: bool = true

var _body: AnimatableBody3D = null
var _angle: float = 0.0
var _turning: float = 0.0
var _inertia: float = 1.0
var _heavy: float = 1.0
var _down_for: float = 0.0
var _rising: bool = false
var _run_over: int = 0
var _fall_side: float = 1.0


## Stands the target at `where`, facing the way `where` faces.
func set_up(where: Transform3D, target_kind: StringName = KIND_PLATE) -> void:
	kind = target_kind
	transform = where
	for child: Node in get_children():
		child.queue_free()
	match kind:
		KIND_GONG:
			_build_gong()
		KIND_BOARD:
			_build_board()
		_:
			_build_plate()
	set_physics_process(false)


## The point to aim at: the middle of the plate, the gong or the rings.
func aim_at() -> Vector3:
	match kind:
		KIND_GONG:
			return global_transform * Vector3(0.0, GONG_TOP - GONG_DROP - GONG_SIZE * 0.5, 0.0)
		KIND_BOARD:
			return global_transform * Vector3(0.0, 1.25, -0.03)
	return global_transform * Vector3(0.0, PLATE_CENTRE, 0.0)


## Connect to `Ballistics.struck`: every hit in the world passes through here.
func on_struck(hit: Dictionary) -> void:
	if _body == null or hit.get("collider", null) != _body:
		return
	hits += 1
	var momentum: Vector3 = (hit["direction"] as Vector3) * (float(hit["mass"]) * float(hit["speed"]))
	rang.emit(hit["position"], clampf(momentum.length() / 4.0, 0.15, 1.0))
	if kind == KIND_BOARD:
		return
	# The turning effect of the hit about the hinge, which runs along the target's own X.
	var hinge: Vector3 = global_transform * _hinge()
	var arm: Vector3 = global_basis.inverse() * ((hit["position"] as Vector3) - hinge)
	var shove: Vector3 = global_basis.inverse() * momentum
	_turning += (arm.y * shove.z - arm.z * shove.y) / _inertia
	if kind == KIND_PLATE and not standing:
		_turning = 0.0
		return
	set_physics_process(true)


func _physics_process(dt: float) -> void:
	if kind == KIND_GONG:
		_swing(dt)
	else:
		_tip(dt)
	_body.transform = Transform3D(Basis(Vector3.RIGHT, _angle), _hinge())


# --- The plate -----------------------------------------------------------------------------

func _tip(dt: float) -> void:
	if not standing:
		if _run_over > 0:
			return
		_down_for += dt
		if _down_for < STAY_DOWN:
			return
		# Stands itself up again, slowing as it arrives.
		_rising = true
		_angle = move_toward(_angle, -LEAN, absf(_fall_side * FLAT + LEAN) / STAND_TIME * dt)
		if is_equal_approx(_angle, -LEAN):
			standing = true
			_rising = false
			_turning = 0.0
			set_physics_process(false)
		return
	# An upside-down pendulum: past upright, its own weight takes it the rest of the way.
	_turning += _heavy * sin(_angle) * dt
	_angle += _turning * dt
	if _angle <= -LEAN:
		# Back against its stop.
		_angle = -LEAN
		if _turning > -0.05:
			_turning = 0.0
			set_physics_process(false)
		else:
			_turning = -_turning * 0.25
	elif _angle >= FLAT:
		_land(1.0)


func _land(side: float) -> void:
	_fall_side = side
	_angle = FLAT * side
	_turning = 0.0
	standing = false
	_down_for = 0.0
	falls += 1
	fell.emit(global_transform * Vector3(0.0, 0.05, PLATE_CENTRE * side))


func _on_vehicle_in(body: Node3D) -> void:
	if not body is RigidBody3D:
		return
	_run_over += 1
	if standing:
		# Flattened the way the vehicle is going.
		var going: Vector3 = global_basis.inverse() * (body as RigidBody3D).linear_velocity
		_land(1.0 if going.z >= 0.0 else -1.0)
		falls -= 1
		_body.transform = Transform3D(Basis(Vector3.RIGHT, _angle), _hinge())
		set_physics_process(true)


func _on_vehicle_out(body: Node3D) -> void:
	if body is RigidBody3D:
		_run_over = maxi(_run_over - 1, 0)
		_down_for = 0.0


# --- The gong ------------------------------------------------------------------------------

func _swing(dt: float) -> void:
	_turning += (-_heavy * sin(_angle) - 1.4 * _turning) * dt
	_angle += _turning * dt
	if absf(_angle) < 0.002 and absf(_turning) < 0.01:
		_angle = 0.0
		_turning = 0.0
		set_physics_process(false)


func _hinge() -> Vector3:
	return Vector3(0.0, GONG_TOP, 0.0) if kind == KIND_GONG else Vector3.ZERO


# --- Building them -------------------------------------------------------------------------

func _build_plate() -> void:
	var plate_reach: float = PLATE_CENTRE
	_inertia = PLATE_MASS * plate_reach * plate_reach + POST_MASS * POST_HEIGHT * POST_HEIGHT / 3.0
	_heavy = (PLATE_MASS * plate_reach + POST_MASS * POST_HEIGHT * 0.5) * GRAVITY / _inertia
	_angle = -LEAN
	_body = _moving_body()
	_body.transform = Transform3D(Basis(Vector3.RIGHT, _angle), Vector3.ZERO)
	_add_box(_body, Vector3(0.0, POST_HEIGHT * 0.5, 0.012), Vector3(0.04, POST_HEIGHT, 0.04), _steel(Color(0.16, 0.17, 0.18)), true)
	# The face is painted white so that hits show.
	_add_disc(_body, Vector3(0.0, PLATE_CENTRE, 0.0), PLATE_RADIUS, 0.012, _steel(Color(0.86, 0.86, 0.82)))
	# A foot that stays put.
	var foot: StaticBody3D = _still_body()
	_add_box(foot, Vector3(0.0, 0.012, 0.05), Vector3(0.36, 0.024, 0.34), _steel(Color(0.16, 0.17, 0.18)), true)
	# Anything driven over it knocks it flat instead of stopping dead against it.
	var feeler: Area3D = Area3D.new()
	feeler.collision_layer = 0
	feeler.collision_mask = LAYER_VEHICLES
	feeler.monitorable = false
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(0.5, 1.5, 0.5)
	shape.shape = box
	shape.position = Vector3(0.0, 0.75, 0.0)
	feeler.add_child(shape)
	add_child(feeler)
	feeler.body_entered.connect(_on_vehicle_in)
	feeler.body_exited.connect(_on_vehicle_out)


func _build_gong() -> void:
	var reach: float = GONG_DROP + GONG_SIZE * 0.5
	_inertia = GONG_MASS * reach * reach
	_heavy = GRAVITY / reach
	_angle = 0.0
	var dark: StandardMaterial3D = _steel(Color(0.16, 0.17, 0.18))
	var frame: StaticBody3D = _still_body()
	var half: float = GONG_SIZE * 0.5 + 0.16
	for side: float in [-1.0, 1.0]:
		_add_box(frame, Vector3(half * side, GONG_TOP * 0.5, 0.0), Vector3(0.05, GONG_TOP, 0.05), dark, true)
		_add_box(frame, Vector3(half * side, 0.02, 0.0), Vector3(0.05, 0.04, 0.7), dark, true)
	_add_box(frame, Vector3(0.0, GONG_TOP, 0.0), Vector3(half * 2.0 + 0.05, 0.05, 0.05), dark, true)
	_body = _moving_body()
	_body.transform = Transform3D(Basis.IDENTITY, _hinge())
	_add_box(_body, Vector3(0.0, -reach, 0.0), Vector3(GONG_SIZE, GONG_SIZE, 0.016), _steel(Color(0.86, 0.86, 0.82)), true)
	for side: float in [-1.0, 1.0]:
		_add_box(_body, Vector3(GONG_SIZE * 0.36 * side, -GONG_DROP * 0.5, 0.0), Vector3(0.012, GONG_DROP, 0.012), dark, false)


func _build_board() -> void:
	_body = _moving_body()
	var timber: StandardMaterial3D = StandardMaterial3D.new()
	timber.albedo_color = Color(0.52, 0.42, 0.30)
	timber.roughness = 0.9
	for side: float in [-1.0, 1.0]:
		_add_box(_body, Vector3(0.27 * side, 0.85, 0.035), Vector3(0.045, 1.7, 0.045), timber, true)
	_add_box(_body, Vector3(0.0, 1.25, 0.0), Vector3(0.62, 0.86, 0.022), timber, true)
	# The card: rings drawn by a few lines of shader, so there is no picture to ship.
	var card: MeshInstance3D = MeshInstance3D.new()
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.56, 0.80)
	var material: ShaderMaterial = ShaderMaterial.new()
	var shader: Shader = Shader.new()
	shader.code = """shader_type spatial;
render_mode cull_disabled;
void fragment() {
	vec2 p = (UV - vec2(0.5)) * vec2(0.56, 0.80);
	float r = length(p);
	float ring = smoothstep(0.004, 0.0015, abs(fract(r / 0.05 + 0.5) - 0.5) * 0.05);
	float inside = step(r, 0.25);
	vec3 paper = vec3(0.80, 0.78, 0.70);
	vec3 ink = vec3(0.10, 0.10, 0.11);
	vec3 colour = mix(paper, ink, ring * inside);
	colour = mix(colour, ink, step(r, 0.05) * 0.85);
	ALBEDO = colour;
	ROUGHNESS = 0.95;
}
"""
	material.shader = shader
	quad.material = material
	card.mesh = quad
	card.position = Vector3(0.0, 1.25, -0.0125)
	card.rotation.y = PI
	_body.add_child(card)


func _moving_body() -> AnimatableBody3D:
	var body: AnimatableBody3D = AnimatableBody3D.new()
	body.collision_layer = LAYER_TARGETS
	body.collision_mask = 0
	body.sync_to_physics = false
	body.set_meta("surface", "board" if kind == KIND_BOARD else ("gong" if kind == KIND_GONG else "steel"))
	add_child(body)
	return body


func _still_body() -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = LAYER_TARGETS
	body.collision_mask = 0
	body.set_meta("surface", "steel")
	add_child(body)
	return body


static func _steel(colour: Color) -> StandardMaterial3D:
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = colour
	material.metallic = 0.55
	material.roughness = 0.55
	return material


static func _add_box(body: Node3D, at: Vector3, size: Vector3, material: Material, solid: bool) -> void:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	box.material = material
	mesh.mesh = box
	mesh.position = at
	body.add_child(mesh)
	if solid:
		var shape: CollisionShape3D = CollisionShape3D.new()
		var solid_box: BoxShape3D = BoxShape3D.new()
		solid_box.size = size
		shape.shape = solid_box
		shape.position = at
		body.add_child(shape)


static func _add_disc(body: Node3D, at: Vector3, radius: float, thickness: float, material: Material) -> void:
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var disc: CylinderMesh = CylinderMesh.new()
	disc.top_radius = radius
	disc.bottom_radius = radius
	disc.height = thickness
	disc.radial_segments = 28
	disc.rings = 1
	disc.material = material
	mesh.mesh = disc
	mesh.position = at
	mesh.rotation.x = PI * 0.5
	body.add_child(mesh)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var solid: CylinderShape3D = CylinderShape3D.new()
	solid.radius = radius
	solid.height = thickness
	shape.shape = solid
	shape.position = at
	shape.rotation.x = PI * 0.5
	body.add_child(shape)
