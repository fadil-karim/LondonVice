extends Node3D
## Draws a car: body, four wheels that spin, steer and ride the suspension, and lamps.
##
## The body is either a modelled vehicle (see model_kit.gd) or one of the simple shapes in
## body_kit.gd. The car calls `sync` once per physics tick. Everything here hangs off the
## car's body, so with physics interpolation on it all moves smoothly between ticks.

const BodyKit := preload("res://src/vehicles/body_kit.gd")
const ModelKit := preload("res://src/vehicles/model_kit.gd")

## Render layer for vehicles, so ground shading under a car never darkens the car itself.
const RENDER_LAYER := 2
## Degrees the steering wheel turns for each degree the front wheels turn.
const STEERING_RATIO := 12.0

var _body: MeshInstance3D = null
var _wheel_nodes: Array[MeshInstance3D] = []
var _steering_wheel: MeshInstance3D = null
var _steering_rest: Basis = Basis.IDENTITY
var _beams: Array[SpotLight3D] = []
var _shade: Decal = null
var _blink: float = 0.0


## The material every vehicle body and wheel shares.
static func paint_material() -> ShaderMaterial:
	return ModelKit.paint_material()


## Builds the car from a model, in the paint the model came in. Returns false, with
## nothing changed, if the model cannot be read.
func build_model(path: String) -> bool:
	var model: Dictionary = ModelKit.load_model(path)
	if model.is_empty():
		return false
	_clear()
	_body = _add_part("Body", model["body"], Vector3.ZERO)
	_body.set_instance_shader_parameter(&"paint", model["paint"])
	var meshes: Array = model["wheels"]
	var spots: Array = model["wheel_positions"]
	for i: int in 4:
		_wheel_nodes.append(_add_part("Wheel%d" % i, meshes[i], spots[i]))
	if model["steering_wheel"] != null:
		var at: Transform3D = model["steering_wheel_transform"]
		_steering_wheel = _add_part("SteeringWheel", model["steering_wheel"], at.origin)
		_steering_rest = at.basis
		_steering_wheel.basis = _steering_rest
	var bounds: AABB = model["bounds"]
	var nose: float = bounds.position.z
	var lamps: Array = model["headlights"]
	var left: Vector3 = lamps[0] if lamps.size() == 2 else Vector3(-0.6, 0.62, nose)
	var right: Vector3 = lamps[1] if lamps.size() == 2 else Vector3(0.6, 0.62, nose)
	# Just ahead of the nose, so the beams never light the car's own bodywork.
	_add_beams([Vector3(left.x, left.y, nose - 0.05), Vector3(right.x, right.y, nose - 0.05)])
	# The body's bounds take in the door mirrors; the shade wants the width over the tyres.
	var front_left: Vector3 = spots[0]
	_add_shade(absf(front_left.x) + 0.14, nose, bounds.end.z)
	return true


## Builds a stand-in body from simple shapes.
func build(shape_name: String, paint: Color, options: Dictionary = {}) -> void:
	_clear()
	_body = _add_part("Body", BodyKit.build(shape_name, false, options), Vector3.ZERO, true)
	_body.set_instance_shader_parameter(&"paint", paint)
	var d: Dictionary = BodyKit.dimensions(shape_name)
	var spots: Array[Vector3] = BodyKit.wheel_positions(shape_name)
	for i: int in 4:
		var mesh: ArrayMesh = BodyKit.build_wheel(float(d["wheel_radius"]), float(d["wheel_width"]), signf(spots[i].x))
		_wheel_nodes.append(_add_part("Wheel%d" % i, mesh, spots[i], true))
	var nose: float = float(d["front_z"])
	_add_beams([Vector3(-0.6, 0.62, nose - 0.05), Vector3(0.6, 0.62, nose - 0.05)])
	_add_shade(float(d["half_width"]), nose, float(d["rear_z"]))


func _clear() -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_body = null
	_steering_wheel = null
	_shade = null
	_wheel_nodes.clear()
	_beams.clear()


## `shared_paint` is for meshes that carry no material of their own.
func _add_part(part_name: String, mesh: Mesh, at: Vector3, shared_paint: bool = false) -> MeshInstance3D:
	var part: MeshInstance3D = MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	if shared_paint:
		part.material_override = paint_material()
	part.layers = RENDER_LAYER
	part.position = at
	add_child(part)
	return part


## Headlight beams: only worth their cost once it is getting dark.
func _add_beams(spots: Array[Vector3]) -> void:
	for spot: Vector3 in spots:
		var beam: SpotLight3D = SpotLight3D.new()
		beam.position = spot
		beam.rotation_degrees = Vector3(-4.0, 0.0, 0.0)
		beam.spot_range = 70.0
		beam.spot_angle = 30.0
		beam.spot_attenuation = 1.1
		beam.spot_angle_attenuation = 0.6
		beam.light_color = Color(1.0, 0.96, 0.88)
		beam.light_energy = 34.0
		beam.shadow_enabled = false
		beam.visible = false
		add_child(beam)
		_beams.append(beam)


## Soft shade on the road underneath, projected straight down so it stays on the ground
## when the car is in the air.
func _add_shade(half_width: float, front_z: float, rear_z: float) -> void:
	_shade = Decal.new()
	_shade.name = "GroundShade"
	_shade.texture_albedo = _shade_texture()
	_shade.size = Vector3(half_width * 2.0 + 0.7, 2.6, rear_z - front_z + 0.7)
	_shade.position = Vector3(0.0, 0.6, (front_z + rear_z) * 0.5)
	_shade.cull_mask = 1
	_shade.upper_fade = 0.02
	_shade.lower_fade = 1.2
	_shade.albedo_mix = 1.0
	add_child(_shade)


## Called by the car after every physics tick.
func sync(car: Node) -> void:
	var wheels: Array = car.get(&"wheels")
	for i: int in mini(wheels.size(), _wheel_nodes.size()):
		var w: RefCounted = wheels[i]
		var node: MeshInstance3D = _wheel_nodes[i]
		var rest: Vector3 = w.get(&"rest_local")
		node.position = Vector3(node.position.x, float(w.get(&"radius")) + float(w.get(&"compression")), rest.z)
		node.rotation = Vector3(-float(w.get(&"spin_angle")), -(float(w.get(&"steer_angle")) + float(w.get(&"toe_offset"))), 0.0)

	if _body == null:
		return
	if _steering_wheel != null:
		# Its own Y axis runs up the column towards the driver, so turning right is a turn the other way about it.
		_steering_wheel.basis = _steering_rest * Basis(Vector3.UP, -float(car.get(&"steer_angle")) * STEERING_RATIO)
	var headlights: bool = car.get(&"headlights_on")
	var braking: bool = float(car.get(&"brake_applied")) > 0.05 and int(car.get(&"gear_direction")) > 0
	if int(car.get(&"gear_direction")) < 0:
		braking = float(car.get(&"brake_applied")) > 0.05
	var indicator: int = car.get(&"indicator")
	_blink = fmod(_blink + get_physics_process_delta_time(), 0.72) if indicator != 0 else 0.0
	var lit: bool = indicator != 0 and _blink < 0.36
	var lamps: Vector4 = Vector4(
		1.0 if headlights else 0.22,
		1.0 if braking else (0.28 if headlights else 0.0),
		1.0 if lit and indicator < 0 else 0.0,
		1.0 if lit and indicator > 0 else 0.0)
	_body.set_instance_shader_parameter(&"lamps", lamps)
	_body.set_instance_shader_parameter(&"extra_lamps", Vector2(1.0 if int(car.get(&"gear_direction")) < 0 else 0.0, 0.0))
	for beam: SpotLight3D in _beams:
		beam.visible = headlights


## True on the lit half of the indicator's blink, for the tick sound.
func indicator_lit() -> bool:
	return _blink > 0.0 and _blink < 0.36


static func _shade_texture() -> Texture2D:
	var gradient: Gradient = Gradient.new()
	gradient.set_color(0, Color(0.0, 0.0, 0.0, 0.62))
	gradient.set_color(1, Color(0.0, 0.0, 0.0, 0.0))
	gradient.add_point(0.55, Color(0.0, 0.0, 0.0, 0.5))
	var texture: GradientTexture2D = GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 128
	texture.height = 128
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	return texture
