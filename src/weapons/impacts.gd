extends Node3D
## What a shot leaves where it lands: a mark, a puff of dust or a spray of sparks, and the
## sound of whatever it hit.
##
## It listens to `Ballistics.struck`. Marks on things that stay put (road, walls) are one
## batch that is reused from the oldest; marks on things that move (vehicles, steel plates)
## ride on the thing itself. Sound takes its time to come back from a far target, as it
## does: a plate at 200 m is seen to move before it is heard.

const Bank := preload("res://src/audio/sound_bank.gd")

## Marks kept on ground and walls, and on any one moving thing.
const MARKS := 192
const MARKS_ON_BODY := 18
const PUFFS := 10
const SPARKS := 8
const VOICES := 12
const SOUND_SPEED := 343.0
const HEARD_TO := 420.0

## How each surface answers a shot. `mark` is the middle of the mark and `edge` the ring
## round it; `rim` is how much bare bright metal shows; `size` is metres across for a
## pistol shot; `dust` is the colour of what is thrown up (none if transparent).
const KINDS: Dictionary = {
	&"road": {"sound": "stone", "mark": Color(0.05, 0.05, 0.05), "edge": Color(0.34, 0.33, 0.31), "rim": 0.0, "size": 0.055, "dust": Color(0.36, 0.35, 0.33, 0.8), "sparks": 0.3},
	&"pavement": {"sound": "stone", "mark": Color(0.10, 0.10, 0.09), "edge": Color(0.66, 0.64, 0.60), "rim": 0.0, "size": 0.055, "dust": Color(0.62, 0.60, 0.56, 0.8), "sparks": 0.3},
	&"building": {"sound": "stone", "mark": Color(0.09, 0.08, 0.07), "edge": Color(0.70, 0.66, 0.60), "rim": 0.0, "size": 0.065, "dust": Color(0.66, 0.62, 0.56, 0.85), "sparks": 0.2},
	&"grass": {"sound": "soft", "mark": Color(0.07, 0.05, 0.03), "edge": Color(0.12, 0.09, 0.05), "rim": 0.0, "size": 0.06, "dust": Color(0.20, 0.15, 0.09, 0.8), "sparks": 0.0},
	&"shallows": {"sound": "soft", "mark": Color(0.07, 0.05, 0.03), "edge": Color(0.12, 0.09, 0.05), "rim": 0.0, "size": 0.06, "dust": Color(0.20, 0.15, 0.09, 0.8), "sparks": 0.0},
	&"deep": {"sound": "soft", "mark": Color(0.07, 0.05, 0.03), "edge": Color(0.12, 0.09, 0.05), "rim": 0.0, "size": 0.06, "dust": Color(0.20, 0.15, 0.09, 0.8), "sparks": 0.0},
	&"vehicle": {"sound": "metal", "mark": Color(0.01, 0.01, 0.01), "edge": Color(0.05, 0.05, 0.05), "rim": 1.0, "size": 0.034, "dust": Color(0.0, 0.0, 0.0, 0.0), "sparks": 1.0},
	&"steel": {"sound": "steel", "mark": Color(0.30, 0.30, 0.31), "edge": Color(0.46, 0.46, 0.47), "rim": 0.25, "size": 0.05, "dust": Color(0.0, 0.0, 0.0, 0.0), "sparks": 1.0},
	&"gong": {"sound": "gong", "mark": Color(0.30, 0.30, 0.31), "edge": Color(0.46, 0.46, 0.47), "rim": 0.25, "size": 0.05, "dust": Color(0.0, 0.0, 0.0, 0.0), "sparks": 1.0},
	&"board": {"sound": "wood", "mark": Color(0.01, 0.01, 0.01), "edge": Color(0.90, 0.88, 0.80), "rim": 0.0, "size": 0.026, "dust": Color(0.74, 0.70, 0.60, 0.7), "sparks": 0.0},
}

const MARK_SHADER := """shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, specular_disabled, shadows_disabled;
%s
varying vec4 middle;
varying vec4 edge;
void vertex() {
%s
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	// A ragged outline: how far out it reaches wobbles round the mark.
	float seed = edge.a * 61.0;
	float ragged = 0.74 + 0.15 * sin(a * 5.0 + seed) + 0.09 * sin(a * 11.0 + seed * 2.7);
	float hole = 1.0 - smoothstep(ragged * 0.36, ragged * 0.46, r);
	float around = 1.0 - smoothstep(ragged * 0.55, ragged, r);
	float bare = smoothstep(ragged * 0.34, ragged * 0.44, r) * (1.0 - smoothstep(ragged * 0.50, ragged * 0.66, r)) * middle.a;
	vec3 colour = mix(edge.rgb, middle.rgb, hole);
	ALBEDO = mix(colour, vec3(0.72, 0.73, 0.75), bare);
	METALLIC = bare * 0.8;
	ROUGHNESS = mix(0.95, 0.4, bare);
	ALPHA = max(hole, max(around * 0.85, bare));
}
"""

var listener: Callable = Callable()

var _marks: MultiMeshInstance3D = null
var _next_mark: int = 0
var _body_material: ShaderMaterial = null
var _quad: QuadMesh = null
var _on_bodies: Dictionary = {}
var _puffs: Array[CPUParticles3D] = []
var _next_puff: int = 0
var _sparks: Array[CPUParticles3D] = []
var _next_spark: int = 0
var _voices: Array[AudioStreamPlayer3D] = []
var _next_voice: int = 0
var _waiting: Array[Dictionary] = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _silent: bool = false


func _ready() -> void:
	_rng.seed = 0x4c_56
	_silent = DisplayServer.get_name() == "headless"
	_build_marks()
	_build_particles()
	if not _silent:
		for i: int in VOICES:
			var voice: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
			voice.unit_size = 14.0
			voice.max_distance = HEARD_TO
			voice.max_db = 3.0
			voice.attenuation_filter_cutoff_hz = 9000.0
			voice.bus = &"World" if AudioServer.get_bus_index(&"World") >= 0 else &"Master"
			add_child(voice)
			_voices.append(voice)


## Listens to every hit that `ballistics` reports.
func watch(ballistics: Node) -> void:
	ballistics.connect(&"struck", on_struck)


func on_struck(hit: Dictionary) -> void:
	var surface: StringName = hit.get("surface", &"road")
	var kind: Dictionary = KINDS.get(surface, KINDS[&"road"])
	var at: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	var direction: Vector3 = hit["direction"]
	var energy: float = float(hit.get("energy", 500.0))
	var weight: float = clampf(pow(energy / 500.0, 0.25), 0.6, 1.5)
	var collider: Object = hit.get("collider", null)
	_mark(collider, at, normal, kind, weight)
	var away: Vector3 = direction.bounce(normal) if direction.dot(normal) < 0.0 else normal
	away = (away + normal * 1.2).normalized()
	var dust: Color = kind["dust"]
	if dust.a > 0.0:
		_puff(at, away, dust, weight)
	if _rng.randf() < float(kind["sparks"]):
		_spark(at, away, weight)
	# The sound of it, when it gets here.
	var loudness: float = clampf(0.35 + 0.4 * weight, 0.2, 1.0)
	sound_at(Bank.impact(str(kind["sound"]), _rng.randi_range(0, 1)), at, loudness, _rng.randf_range(0.92, 1.08))
	# A glancing shot off something hard sings away.
	var glancing: float = 1.0 - absf(direction.dot(normal))
	if (kind["sound"] == "stone" or kind["sound"] == "steel") and _rng.randf() < glancing * glancing * 0.9:
		sound_at(Bank.whine(_rng.randi_range(0, 1)), at, 0.5, _rng.randf_range(0.9, 1.15), 0.03)


## Plays `stream` at a place in the world, after the time sound takes to get to the listener.
func sound_at(stream: AudioStream, at: Vector3, loudness: float = 1.0, pitch: float = 1.0, extra_delay: float = 0.0) -> void:
	if _silent or stream == null:
		return
	var ears: Vector3 = _ears()
	var distance: float = ears.distance_to(at)
	if distance > HEARD_TO:
		return
	_waiting.append({"due": distance / SOUND_SPEED + extra_delay, "stream": stream, "at": at, "loudness": loudness, "pitch": pitch})


## Takes every mark off a moving thing (a repaired car, a repainted plate).
func clean(body: Object) -> void:
	if body == null:
		return
	var id: int = body.get_instance_id()
	if not _on_bodies.has(id):
		return
	for mark: MeshInstance3D in _on_bodies[id]:
		if is_instance_valid(mark):
			mark.queue_free()
	_on_bodies.erase(id)


func _process(delta: float) -> void:
	if _waiting.is_empty():
		return
	var i: int = 0
	while i < _waiting.size():
		var sound: Dictionary = _waiting[i]
		sound["due"] = float(sound["due"]) - delta
		if float(sound["due"]) > 0.0:
			i += 1
			continue
		var voice: AudioStreamPlayer3D = _voices[_next_voice]
		_next_voice = (_next_voice + 1) % _voices.size()
		voice.global_position = sound["at"]
		voice.stream = sound["stream"]
		voice.volume_linear = float(sound["loudness"])
		voice.pitch_scale = float(sound["pitch"])
		voice.play()
		_waiting.remove_at(i)


func _ears() -> Vector3:
	if listener.is_valid():
		return listener.call()
	var camera: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return camera.global_position if camera != null else Vector3.ZERO


# --- Marks ---------------------------------------------------------------------------------

func _mark(collider: Object, at: Vector3, normal: Vector3, kind: Dictionary, weight: float) -> void:
	var size: float = float(kind["size"]) * weight * _rng.randf_range(0.85, 1.2)
	var up: Vector3 = Vector3.UP if absf(normal.y) < 0.95 else Vector3.RIGHT
	var basis: Basis = Basis.looking_at(-normal, up).rotated(normal, _rng.randf() * TAU)
	var middle: Color = kind["mark"]
	middle.a = float(kind["rim"])
	var edge: Color = kind["edge"]
	edge.a = _rng.randf()
	if collider is StaticBody3D or collider == null:
		var multimesh: MultiMesh = _marks.multimesh
		multimesh.set_instance_transform(_next_mark, Transform3D(basis.scaled_local(Vector3(size, size, 1.0)), at + normal * 0.004))
		multimesh.set_instance_color(_next_mark, middle)
		multimesh.set_instance_custom_data(_next_mark, edge)
		_next_mark = (_next_mark + 1) % MARKS
		return
	# On something that moves, the mark is fixed to it and goes where it goes.
	var body: Node3D = collider as Node3D
	if body == null:
		return
	var id: int = body.get_instance_id()
	if not _on_bodies.has(id):
		_on_bodies[id] = []
		body.tree_exiting.connect(func() -> void: _on_bodies.erase(id))
	var held: Array = _on_bodies[id]
	var mark: MeshInstance3D = null
	if held.size() >= MARKS_ON_BODY:
		mark = held.pop_front()
	if mark == null or not is_instance_valid(mark):
		mark = MeshInstance3D.new()
		mark.mesh = _quad
		mark.material_override = _body_material
		mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		body.add_child(mark)
	held.append(mark)
	mark.global_transform = Transform3D(basis.scaled_local(Vector3(size, size, 1.0)), at + normal * 0.003)
	mark.set_instance_shader_parameter(&"middle_in", middle)
	mark.set_instance_shader_parameter(&"edge_in", edge)
	mark.reset_physics_interpolation()


func _build_marks() -> void:
	_quad = QuadMesh.new()
	_quad.size = Vector2.ONE
	var batch_shader: Shader = Shader.new()
	batch_shader.code = MARK_SHADER % ["", "\tmiddle = COLOR;\n\tedge = INSTANCE_CUSTOM;"]
	var batch_material: ShaderMaterial = ShaderMaterial.new()
	batch_material.shader = batch_shader
	var body_shader: Shader = Shader.new()
	body_shader.code = MARK_SHADER % ["instance uniform vec4 middle_in = vec4(0.0, 0.0, 0.0, 0.0);\ninstance uniform vec4 edge_in = vec4(0.3, 0.3, 0.3, 0.0);", "\tmiddle = middle_in;\n\tedge = edge_in;"]
	_body_material = ShaderMaterial.new()
	_body_material.shader = body_shader
	var batch_quad: QuadMesh = QuadMesh.new()
	batch_quad.size = Vector2.ONE
	batch_quad.material = batch_material
	var multimesh: MultiMesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = batch_quad
	multimesh.instance_count = MARKS
	for i: int in MARKS:
		multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
	_marks = MultiMeshInstance3D.new()
	_marks.name = "Marks"
	_marks.multimesh = multimesh
	_marks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_marks.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_marks.custom_aabb = AABB(Vector3(-4000.0, -100.0, -4000.0), Vector3(8000.0, 800.0, 8000.0))
	_marks.top_level = true
	add_child(_marks)


# --- Dust and sparks -----------------------------------------------------------------------

func _puff(at: Vector3, away: Vector3, colour: Color, weight: float) -> void:
	var puff: CPUParticles3D = _puffs[_next_puff]
	_next_puff = (_next_puff + 1) % _puffs.size()
	puff.global_position = at + away * 0.02
	puff.direction = away
	puff.color = colour
	puff.initial_velocity_min = 0.5 * weight
	puff.initial_velocity_max = 2.6 * weight
	puff.restart()
	puff.emitting = true


func _spark(at: Vector3, away: Vector3, weight: float) -> void:
	var spark: CPUParticles3D = _sparks[_next_spark]
	_next_spark = (_next_spark + 1) % _sparks.size()
	spark.global_position = at + away * 0.01
	spark.direction = away
	spark.initial_velocity_min = 3.0 * weight
	spark.initial_velocity_max = 10.0 * weight
	spark.restart()
	spark.emitting = true


func _build_particles() -> void:
	# A soft round blob, made here so there is no picture to ship.
	var fade: Gradient = Gradient.new()
	fade.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	fade.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var blob: GradientTexture2D = GradientTexture2D.new()
	blob.gradient = fade
	blob.fill = GradientTexture2D.FILL_RADIAL
	blob.fill_from = Vector2(0.5, 0.5)
	blob.fill_to = Vector2(0.5, 0.0)
	blob.width = 64
	blob.height = 64
	var dust_material: StandardMaterial3D = StandardMaterial3D.new()
	dust_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dust_material.vertex_color_use_as_albedo = true
	dust_material.albedo_texture = blob
	dust_material.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dust_material.billboard_keep_scale = true
	dust_material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	dust_material.roughness = 1.0
	dust_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	dust_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var dust_quad: QuadMesh = QuadMesh.new()
	dust_quad.size = Vector2(0.16, 0.16)
	dust_quad.material = dust_material
	var grow: Curve = Curve.new()
	grow.add_point(Vector2(0.0, 0.35))
	grow.add_point(Vector2(1.0, 1.9))
	var thin: Gradient = Gradient.new()
	thin.set_color(0, Color(1.0, 1.0, 1.0, 0.85))
	thin.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	for i: int in PUFFS:
		var puff: CPUParticles3D = CPUParticles3D.new()
		puff.mesh = dust_quad
		puff.amount = 12
		puff.lifetime = 0.75
		puff.one_shot = true
		puff.explosiveness = 0.95
		puff.emitting = false
		puff.spread = 34.0
		puff.gravity = Vector3(0.0, -1.6, 0.0)
		puff.damping_min = 2.5
		puff.damping_max = 4.0
		puff.scale_amount_min = 0.5
		puff.scale_amount_max = 1.2
		puff.scale_amount_curve = grow
		puff.color_ramp = thin
		puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		puff.top_level = true
		puff.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(puff)
		_puffs.append(puff)

	var spark_material: StandardMaterial3D = StandardMaterial3D.new()
	spark_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_material.albedo_color = Color(1.0, 0.78, 0.42)
	spark_material.emission_enabled = true
	spark_material.emission = Color(1.0, 0.70, 0.30)
	spark_material.emission_energy_multiplier = 4.0
	var streak: BoxMesh = BoxMesh.new()
	streak.size = Vector3(0.006, 0.07, 0.006)
	streak.material = spark_material
	var shrink: Curve = Curve.new()
	shrink.add_point(Vector2(0.0, 1.0))
	shrink.add_point(Vector2(1.0, 0.1))
	for i: int in SPARKS:
		var spark: CPUParticles3D = CPUParticles3D.new()
		spark.mesh = streak
		spark.amount = 9
		spark.lifetime = 0.24
		spark.lifetime_randomness = 0.5
		spark.one_shot = true
		spark.explosiveness = 1.0
		spark.emitting = false
		spark.spread = 42.0
		spark.gravity = Vector3(0.0, -9.8, 0.0)
		spark.particle_flag_align_y = true
		spark.scale_amount_curve = shrink
		spark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		spark.top_level = true
		spark.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		add_child(spark)
		_sparks.append(spark)
