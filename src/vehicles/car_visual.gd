extends Node3D
## Draws a car: body, four wheels that spin, steer and ride the suspension, and lamps.
##
## The car calls `sync` once per physics tick. Everything here hangs off the car's body, so
## with physics interpolation on it all moves smoothly between ticks.

const BodyKit := preload("res://src/vehicles/body_kit.gd")
const PAINT_SHADER := preload("res://src/vehicles/vehicle_paint.gdshader")

## Render layer for vehicles, so ground shading under a car never darkens the car itself.
const RENDER_LAYER := 2

static var _shared_material: ShaderMaterial = null

var _body: MeshInstance3D = null
var _wheel_nodes: Array[MeshInstance3D] = []
var _beams: Array[SpotLight3D] = []
var _shade: Decal = null
var _blink: float = 0.0


## The material every vehicle body and wheel shares.
static func paint_material() -> ShaderMaterial:
	if _shared_material == null:
		_shared_material = ShaderMaterial.new()
		_shared_material.shader = PAINT_SHADER
	return _shared_material


## Builds the stand-in body from simple shapes.
func build(shape_name: String, paint: Color, options: Dictionary = {}) -> void:
	for child: Node in get_children():
		child.queue_free()
	_wheel_nodes.clear()
	_beams.clear()

	_body = MeshInstance3D.new()
	_body.name = "Body"
	_body.mesh = BodyKit.build(shape_name, false, options)
	_body.material_override = paint_material()
	_body.layers = RENDER_LAYER
	_body.set_instance_shader_parameter(&"paint", paint)
	add_child(_body)

	var d: Dictionary = BodyKit.dimensions(shape_name)
	var spots: Array[Vector3] = BodyKit.wheel_positions(shape_name)
	for i: int in 4:
		var wheel: MeshInstance3D = MeshInstance3D.new()
		wheel.name = "Wheel%d" % i
		wheel.mesh = BodyKit.build_wheel(float(d["wheel_radius"]), float(d["wheel_width"]), signf(spots[i].x))
		wheel.material_override = paint_material()
		wheel.layers = RENDER_LAYER
		wheel.position = spots[i]
		add_child(wheel)
		_wheel_nodes.append(wheel)

	# Headlight beams: only worth their cost once it is getting dark.
	var nose: float = float(d["front_z"])
	for side: float in [-1.0, 1.0]:
		var beam: SpotLight3D = SpotLight3D.new()
		beam.position = Vector3(side * 0.6, 0.62, nose - 0.05)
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

	# Soft shade on the road underneath, projected straight down so it stays on the
	# ground when the car is in the air.
	_shade = Decal.new()
	_shade.name = "GroundShade"
	_shade.texture_albedo = _shade_texture()
	_shade.size = Vector3(float(d["half_width"]) * 2.0 + 0.7, 2.6, float(d["rear_z"]) - float(d["front_z"]) + 0.7)
	_shade.position = Vector3(0.0, 0.6, (float(d["front_z"]) + float(d["rear_z"])) * 0.5)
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
