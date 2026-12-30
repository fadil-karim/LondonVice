extends Node3D
## The weapon that can be seen in the hands: its model, the part that cycles when it
## fires, the flash at the muzzle, the smoke after it and the cases it throws out.
##
## Whoever poses the body puts this node where `Arsenal.weapon_transform` says the weapon
## is, every drawn frame. Everything else here follows the weapon's own state, so what is
## seen is what the rules in `weapon.gd` are doing: the slide stays back on an empty
## pistol because the pistol really is empty.

const WeaponModel := preload("res://src/weapons/weapon_model.gd")
const Schema := preload("res://src/weapons/weapon_schema.gd")

## A case hit the ground: `kind` is &"brass" or &"hull".
signal case_landed(kind: StringName, at: Vector3)

## What differs between the weapons in how they look when they fire. `flash` is metres
## across; `throw` is how a case leaves, in the weapon's own space (m/s: right, up, back).
const LOOKS: Dictionary = {
	"pistol": {"flash": 0.10, "light": 1.4, "holds_open": true, "case": &"brass", "throw": Vector3(2.0, 1.5, 0.5), "case_size": Vector2(0.0049, 0.019), "case_colour": Color(0.72, 0.56, 0.24)},
	"rifle": {"flash": 0.19, "light": 2.4, "holds_open": false, "case": &"brass", "throw": Vector3(3.4, 1.1, -1.4), "case_size": Vector2(0.0057, 0.039), "case_colour": Color(0.42, 0.38, 0.30)},
	"shotgun": {"flash": 0.25, "light": 3.0, "holds_open": true, "case": &"hull", "throw": Vector3(2.3, 1.0, 0.4), "case_size": Vector2(0.0102, 0.060), "case_colour": Color(0.50, 0.07, 0.06)},
}
const CASES := 36
const CASE_STAYS := 7.0
const FLASH_TIME := 0.045
const LAYER_WORLD := 1
const LAYER_PROPS := 2

var arsenal: Node = null
var walker: CharacterBody3D = null

var _models: Dictionary = {}
var _slides: Dictionary = {}
var _slide_rest: Dictionary = {}
var _slide_travel: Dictionary = {}
var _magazines: Dictionary = {}
var _magazine_rest: Dictionary = {}
var _fresh_in_hand: bool = false
var _fresh_at: Transform3D = Transform3D.IDENTITY
var _case_meshes: Dictionary = {}
var _shown: String = ""
var _flash: Node3D = null
var _flash_material: StandardMaterial3D = null
var _light: OmniLight3D = null
var _smoke: CPUParticles3D = null
var _flash_age: float = 1.0
var _flash_size: float = 0.1
var _flash_light: float = 1.0
## Seconds since the slide was worked by hand, and whether that stroke ends forward.
var _racked: float = 1.0
var _mag_out: bool = false
var _cases: Array[Dictionary] = []
var _next_case: int = 0
var _dropped: MeshInstance3D = null
var _dropped_velocity: Vector3 = Vector3.ZERO
var _dropped_floor: float = 0.0
var _dropped_age: float = 99.0
var _owed_cases: Array[Dictionary] = []
var _ray: PhysicsRayQueryParameters3D = null
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_rng.seed = 0x57_56
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = LAYER_WORLD | LAYER_PROPS
	for key: String in Schema.KEYS:
		var model: Node3D = WeaponModel.build(key)
		model.visible = false
		add_child(model)
		_models[key] = model
		var slide: Node3D = model.find_child("slide", true, false) as Node3D
		if slide != null:
			var points: Dictionary = WeaponModel.points(key)
			_slides[key] = slide
			_slide_rest[key] = slide.position
			_slide_travel[key] = (points["slide_back"] as Vector3) - (points["slide"] as Vector3)
		var magazine: Node3D = model.find_child("magazine", true, false) as Node3D
		if magazine != null:
			_magazines[key] = magazine
			_magazine_rest[key] = magazine.transform
		# The model carries one spent case to copy; it is not part of the weapon.
		var spare: Node3D = model.find_child("case", true, false) as Node3D
		if spare != null:
			spare.visible = false
		_case_meshes[key] = _case_mesh(key)
	_build_flash()
	_build_cases()


## Follows what `carried` (an Arsenal) has in hand.
func watch(carried: Node, body: CharacterBody3D) -> void:
	arsenal = carried
	walker = body
	arsenal.connect(&"shot", _on_shot)
	arsenal.connect(&"reload_stage", _on_reload_stage)
	arsenal.connect(&"switched", _on_switched)


## Where a named point on the weapon in hand is in the world: "muzzle", "support",
## "port" and the rest. Falls back to the weapon's own origin.
func point(name_of: String) -> Vector3:
	if _shown == "":
		return global_position
	var points: Dictionary = WeaponModel.points(_shown)
	return global_transform * (points.get(name_of, Vector3.ZERO) as Vector3)


## While a fresh magazine is on its way to the weapon, it is shown in the hand that
## brings it: `palm` is where that hand's hold is in the world.
func carry_magazine(in_hand: bool, palm: Transform3D) -> void:
	_fresh_in_hand = in_hand
	_fresh_at = palm


## The magazine of the weapon in hand, in the weapon's own space, or the grip if it has none.
func magazine_place() -> Vector3:
	if _magazine_rest.has(_shown):
		return (_magazine_rest[_shown] as Transform3D).origin + Vector3(0.0, -0.075, 0.0)
	return Vector3(0.0, -0.06, 0.0)


func _process(delta: float) -> void:
	if arsenal == null:
		return
	var weapon: RefCounted = arsenal.get(&"current")
	var key: String = str(weapon.get(&"key")) if weapon != null else ""
	if key != _shown:
		for each: String in _models:
			(_models[each] as Node3D).visible = each == key
		_shown = key
	if weapon != null:
		_move_slide(weapon, key, delta)
	_run_flash(delta)
	_run_cases(delta)


# --- The moving part -----------------------------------------------------------------------

func _move_slide(weapon: RefCounted, key: String, delta: float) -> void:
	if not _slides.has(key):
		return
	var look: Dictionary = LOOKS[key]
	var since: float = float(weapon.get(&"since_shot"))
	# Back in two hundredths of a second, home again in six.
	var back: float = 0.0
	if since < 0.018:
		back = since / 0.018
	elif since < 0.075:
		back = 1.0 - (since - 0.018) / 0.057
	var empty: bool = not bool(weapon.get(&"chambered")) and int(weapon.get(&"rounds")) == 0
	_racked += delta
	if bool(look["holds_open"]) and not bool(weapon.get(&"chambered")) and int(weapon.get(&"shots")) > 0 and (empty or bool(weapon.get(&"reloading"))):
		# Shot dry: it stays back until it is let go on a fresh round.
		back = 1.0
	elif _racked < 0.20:
		# Worked by hand: drawn back and let fly.
		back = maxf(back, sin(clampf(_racked / 0.20, 0.0, 1.0) * PI))
	(_slides[key] as Node3D).position = (_slide_rest[key] as Vector3) + (_slide_travel[key] as Vector3) * clampf(back, 0.0, 1.0)
	if _magazines.has(key):
		var magazine: Node3D = _magazines[key]
		var brought: bool = _mag_out and _fresh_in_hand
		magazine.visible = not _mag_out or brought
		if brought:
			# In the hand that brings it: top towards the thumb, the hand round its body.
			magazine.global_transform = _fresh_at * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.075, 0.0))
		else:
			magazine.transform = _magazine_rest[key]


func _on_reload_stage(weapon: RefCounted, stage: StringName) -> void:
	if weapon != arsenal.get(&"current"):
		return
	match stage:
		&"mag_out":
			_mag_out = true
			if int(weapon.get(&"rounds")) == 0:
				_drop_magazine(str(weapon.get(&"key")))
		&"mag_in":
			_mag_out = false
		&"rack":
			_racked = 0.0 if not bool(LOOKS[str(weapon.get(&"key"))]["holds_open"]) else 0.10
		&"done":
			_mag_out = false


func _on_switched(_weapon: RefCounted) -> void:
	_mag_out = false
	_racked = 1.0


## The empty magazine falls out of the weapon and lies where it lands for a while.
func _drop_magazine(key: String) -> void:
	if not _magazines.has(key):
		return
	var source: MeshInstance3D = _magazines[key] as MeshInstance3D
	if source == null:
		return
	if _dropped == null:
		_dropped = MeshInstance3D.new()
		_dropped.top_level = true
		_dropped.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(_dropped)
	_dropped.mesh = source.mesh
	_dropped.global_transform = source.global_transform
	_dropped.visible = true
	_dropped_velocity = (walker.velocity if walker != null else Vector3.ZERO) + Vector3(0.0, -0.4, 0.0)
	_dropped_floor = _floor_under(_dropped.global_position)
	_dropped_age = 0.0


# --- Flash and smoke -----------------------------------------------------------------------

func _on_shot(weapon: RefCounted, _muzzle: Vector3, _direction: Vector3) -> void:
	var key: String = str(weapon.get(&"key"))
	var look: Dictionary = LOOKS.get(key, LOOKS["pistol"])
	_flash_age = 0.0
	_flash_size = float(look["flash"]) * _rng.randf_range(0.8, 1.25)
	_flash_light = float(look["light"])
	_flash.rotation.z = _rng.randf() * TAU
	_owed_cases.append({"key": key, "due": 0.03})
	_smoke.restart()
	_smoke.emitting = true


func _run_flash(delta: float) -> void:
	_flash_age += delta
	var at: Vector3 = point("muzzle")
	var alive: bool = _flash_age < FLASH_TIME and _shown != ""
	_flash.visible = alive
	_light.visible = _flash_age < FLASH_TIME * 1.6 and _shown != ""
	_smoke.global_position = at
	_smoke.direction = -global_basis.z
	if _light.visible:
		_light.global_position = at - global_basis.z * 0.12
		_light.light_energy = _flash_light * maxf(1.0 - _flash_age / (FLASH_TIME * 1.6), 0.0)
	if alive:
		var grown: float = _flash_size * lerpf(0.7, 1.0, _flash_age / FLASH_TIME)
		_flash.global_transform = Transform3D(global_basis.orthonormalized() * Basis(Vector3.BACK, _flash.rotation.z), at).scaled_local(Vector3.ONE * grown)
		_flash_material.albedo_color.a = 1.0 - _flash_age / FLASH_TIME * 0.6


func _build_flash() -> void:
	# A hot blob, bright in the middle; made here so there is no picture to ship.
	var heat: Gradient = Gradient.new()
	heat.set_color(0, Color(1.0, 1.0, 0.92, 1.0))
	heat.add_point(0.35, Color(1.0, 0.78, 0.36, 0.85))
	heat.set_color(heat.get_point_count() - 1, Color(1.0, 0.45, 0.10, 0.0))
	var blob: GradientTexture2D = GradientTexture2D.new()
	blob.gradient = heat
	blob.fill = GradientTexture2D.FILL_RADIAL
	blob.fill_from = Vector2(0.5, 0.5)
	blob.fill_to = Vector2(0.5, 0.0)
	blob.width = 64
	blob.height = 64
	_flash_material = StandardMaterial3D.new()
	_flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_flash_material.albedo_texture = blob
	_flash_material.albedo_color = Color(1.0, 0.9, 0.7, 1.0)
	_flash_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_flash_material.no_depth_test = false
	_flash = Node3D.new()
	_flash.name = "Flash"
	_flash.top_level = true
	_flash.visible = false
	add_child(_flash)
	# One blob seen from the front and two long ones along the barrel, crossed.
	for part: Array in [
		[Vector3.ZERO, Vector3.ZERO, Vector2(1.0, 1.0)],
		[Vector3(0.0, 0.0, -0.55), Vector3(0.0, PI * 0.5, 0.0), Vector2(1.5, 0.55)],
		[Vector3(0.0, 0.0, -0.55), Vector3(PI * 0.5, PI * 0.5, 0.0), Vector2(1.5, 0.55)],
	]:
		var sheet: MeshInstance3D = MeshInstance3D.new()
		var quad: QuadMesh = QuadMesh.new()
		quad.size = part[2]
		quad.material = _flash_material
		sheet.mesh = quad
		sheet.position = part[0]
		sheet.rotation = part[1]
		sheet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_flash.add_child(sheet)
	_light = OmniLight3D.new()
	_light.name = "FlashLight"
	_light.top_level = true
	_light.light_color = Color(1.0, 0.78, 0.48)
	_light.omni_range = 7.0
	_light.shadow_enabled = false
	_light.visible = false
	add_child(_light)

	var grey: Gradient = Gradient.new()
	grey.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	grey.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var puff: GradientTexture2D = GradientTexture2D.new()
	puff.gradient = grey
	puff.fill = GradientTexture2D.FILL_RADIAL
	puff.fill_from = Vector2(0.5, 0.5)
	puff.fill_to = Vector2(0.5, 0.0)
	puff.width = 64
	puff.height = 64
	var smoke_material: StandardMaterial3D = StandardMaterial3D.new()
	smoke_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_material.vertex_color_use_as_albedo = true
	smoke_material.albedo_texture = puff
	smoke_material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	smoke_material.billboard_keep_scale = true
	smoke_material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	smoke_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	smoke_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var smoke_quad: QuadMesh = QuadMesh.new()
	smoke_quad.size = Vector2(0.12, 0.12)
	smoke_quad.material = smoke_material
	var grow: Curve = Curve.new()
	grow.add_point(Vector2(0.0, 0.3))
	grow.add_point(Vector2(1.0, 2.4))
	var thin: Gradient = Gradient.new()
	thin.set_color(0, Color(0.75, 0.75, 0.75, 0.30))
	thin.set_color(1, Color(0.75, 0.75, 0.75, 0.0))
	_smoke = CPUParticles3D.new()
	_smoke.name = "Smoke"
	_smoke.top_level = true
	_smoke.mesh = smoke_quad
	_smoke.amount = 5
	_smoke.lifetime = 0.7
	_smoke.one_shot = true
	_smoke.explosiveness = 0.9
	_smoke.emitting = false
	_smoke.spread = 16.0
	_smoke.initial_velocity_min = 0.6
	_smoke.initial_velocity_max = 2.2
	_smoke.damping_min = 3.0
	_smoke.damping_max = 5.0
	_smoke.gravity = Vector3(0.0, 0.5, 0.0)
	_smoke.scale_amount_curve = grow
	_smoke.color_ramp = thin
	_smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(_smoke)


# --- Spent cases ---------------------------------------------------------------------------

func _run_cases(delta: float) -> void:
	# A case leaves a moment after the shot, as the slide comes back.
	var i: int = 0
	while i < _owed_cases.size():
		var owed: Dictionary = _owed_cases[i]
		owed["due"] = float(owed["due"]) - delta
		if float(owed["due"]) <= 0.0:
			_throw_case(str(owed["key"]))
			_owed_cases.remove_at(i)
		else:
			i += 1
	for case: Dictionary in _cases:
		var age: float = float(case["age"])
		if age < 0.0:
			continue
		age += delta
		case["age"] = age
		var node: MeshInstance3D = case["node"]
		if age > CASE_STAYS:
			node.visible = false
			case["age"] = -1.0
			continue
		if bool(case["resting"]):
			continue
		var velocity: Vector3 = (case["velocity"] as Vector3) + Vector3.DOWN * (9.81 * delta)
		var at: Vector3 = node.global_position + velocity * delta
		var floor_y: float = float(case["floor"]) + 0.006
		if at.y <= floor_y and velocity.y < 0.0:
			at.y = floor_y
			if int(case["bounces"]) == 0:
				case_landed.emit(case["kind"], at)
			case["bounces"] = int(case["bounces"]) + 1
			if int(case["bounces"]) >= 3 or absf(velocity.y) < 0.5:
				case["resting"] = true
				node.global_transform = Transform3D(Basis(Vector3.UP, float(case["yaw"])) * Basis(Vector3.RIGHT, PI * 0.5), at)
				continue
			velocity = Vector3(velocity.x * 0.45, -velocity.y * 0.32, velocity.z * 0.45)
			case["spin"] = (case["spin"] as Vector3) * 0.5
		case["velocity"] = velocity
		var spin: Vector3 = case["spin"]
		var turned: Basis = Basis(spin.normalized(), spin.length() * delta) * node.global_basis if spin.length_squared() > 0.001 else node.global_basis
		node.global_transform = Transform3D(turned.orthonormalized(), at)
	# The dropped magazine.
	if _dropped != null and _dropped.visible:
		_dropped_age += delta
		if _dropped_age > CASE_STAYS:
			_dropped.visible = false
		elif _dropped.global_position.y > _dropped_floor + 0.012:
			_dropped_velocity += Vector3.DOWN * (9.81 * delta)
			var to: Vector3 = _dropped.global_position + _dropped_velocity * delta
			if to.y <= _dropped_floor + 0.012:
				to.y = _dropped_floor + 0.012
				_dropped.global_transform = Transform3D(Basis(Vector3.UP, _rng.randf() * TAU) * Basis(Vector3.BACK, PI * 0.5), to)
				case_landed.emit(&"magazine", to)
			else:
				_dropped.global_position = to


func _throw_case(key: String) -> void:
	if _shown != key:
		return
	var look: Dictionary = LOOKS.get(key, LOOKS["pistol"])
	var case: Dictionary = _cases[_next_case]
	_next_case = (_next_case + 1) % _cases.size()
	var node: MeshInstance3D = case["node"]
	node.mesh = _case_meshes[key]
	var basis: Basis = global_basis.orthonormalized()
	var from: Vector3 = point("eject")
	var throw: Vector3 = look["throw"]
	var velocity: Vector3 = basis * Vector3(throw.x * _rng.randf_range(0.8, 1.2), throw.y * _rng.randf_range(0.7, 1.3), throw.z + _rng.randf_range(-0.4, 0.4))
	if walker != null:
		velocity += walker.velocity
	node.global_transform = Transform3D(basis, from)
	node.visible = true
	case["velocity"] = velocity
	case["spin"] = Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0)).normalized() * _rng.randf_range(12.0, 30.0)
	case["age"] = 0.0
	case["bounces"] = 0
	case["resting"] = false
	case["kind"] = look["case"]
	case["yaw"] = _rng.randf() * TAU
	# Where the ground is under where it will come down, found once.
	case["floor"] = _floor_under(from + Vector3(velocity.x, 0.0, velocity.z) * 0.45)


func _floor_under(at: Vector3) -> float:
	if not is_inside_tree():
		return at.y - 1.3
	_ray.from = at + Vector3.UP * 0.3
	_ray.to = at + Vector3.DOWN * 3.0
	var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(_ray)
	if not hit.is_empty():
		return (hit["position"] as Vector3).y
	return walker.global_position.y if walker != null else at.y - 1.3


func _build_cases() -> void:
	for i: int in CASES:
		var node: MeshInstance3D = MeshInstance3D.new()
		node.top_level = true
		node.visible = false
		node.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		_cases.append({"node": node, "velocity": Vector3.ZERO, "spin": Vector3.ZERO, "age": -1.0, "bounces": 0, "resting": false, "kind": &"brass", "floor": 0.0, "yaw": 0.0})


## The model's own spent case, or a plain tube of the right size and colour.
func _case_mesh(key: String) -> Mesh:
	var modelled: Mesh = WeaponModel.case_mesh(key)
	if modelled != null:
		return modelled
	var look: Dictionary = LOOKS.get(key, LOOKS["pistol"])
	var size: Vector2 = look["case_size"]
	var tube: CylinderMesh = CylinderMesh.new()
	tube.top_radius = size.x
	tube.bottom_radius = size.x
	tube.height = size.y
	tube.radial_segments = 8
	tube.rings = 1
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = look["case_colour"]
	material.metallic = 0.0 if key == "shotgun" else 0.9
	material.roughness = 0.6 if key == "shotgun" else 0.35
	tube.material = material
	return tube
