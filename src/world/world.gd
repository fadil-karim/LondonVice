extends Node3D
## The place the game is played in: central London or the proving ground, under a grey sky.
##
## It owns the sky, the light and the weather, so both grounds look and behave the same.
## The hour and the wetness of the road come from `Game`; the handling panel sets both.
##
## London is far too big to have in the world at once. `tiles.gd` keeps the part round
## the player there; the vehicles at the kerb and the police cordon come and go with it.

const MapData := preload("res://src/world/map_data.gd")
const Tiles := preload("res://src/world/tiles.gd")
const TestTrack := preload("res://src/world/test_track.gd")
const Parked := preload("res://src/world/parked.gd")
const Cordon := preload("res://src/world/cordon.gd")
const SKY_SHADER := preload("res://src/world/overcast_sky.gdshader")
const RAIN_SHADER := preload("res://src/world/rain.gdshader")
## The named place the game starts at.
const START := "oxford_circus"

## True when this is the flat proving ground and not the map.
var proving_ground: bool = false
var map: MapData = MapData.new()
## The node holding the ground and buildings: the proving ground, or the tiles of the map.
var ground: Node3D = null
var parked: Node3D = null
var cordon: Node3D = null

var _environment: Environment = null
var _sky_material: ShaderMaterial = null
var _sun: DirectionalLight3D = null
var _rain: GPUParticles3D = null
var _rain_amount: float = 0.0


## Builds the world. With `use_proving_ground` it is the flat test area; otherwise London,
## with the part of it round the start already there when this comes back.
func build(use_proving_ground: bool) -> void:
	proving_ground = use_proving_ground or not MapData.has_map() or not map.load_map()
	_add_sky_and_light()
	if proving_ground:
		ground = TestTrack.new()
		ground.name = "ProvingGround"
		add_child(ground)
	else:
		parked = Parked.new()
		parked.name = "Parked"
		add_child(parked)
		parked.call(&"setup")
		cordon = Cordon.new()
		cordon.name = "Cordon"
		add_child(cordon)
		cordon.call(&"setup", map)
		ground = Tiles.new()
		ground.name = "Map"
		add_child(ground)
		ground.call(&"setup", map)
		ground.connect(&"tile_solid", _on_tile_solid)
		ground.connect(&"tile_dropped", _on_tile_dropped)
		settle_at(spawn_transform().origin)
	_add_rain()
	Game.hour_changed.connect(func(_hour: float) -> void: _apply_hour())
	Game.settings_changed.connect(_apply_detail)
	_apply_hour()
	_apply_detail()


## Where the player's vehicle starts: Oxford Circus, facing east along Oxford Street.
func spawn_transform(place: String = START) -> Transform3D:
	if proving_ground:
		return Transform3D(Basis.IDENTITY, Vector3(0.0, 0.3, 0.0))
	var spot: Transform3D = map.place_transform(place)
	spot.origin.y += 0.3
	return spot


func has_place(place: String) -> bool:
	return not proving_ground and map.places.has(place)


## What a named place is called where they are listed.
func place_title(place: String) -> String:
	if proving_ground:
		return ""
	var record: Dictionary = map.places.get(place, {})
	return str(record.get("title", place.capitalize()))


## The map's named places as {"key", "title"}, by title. None on the proving ground.
func place_list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if proving_ground:
		return out
	for key: String in map.places:
		out.append({"key": key, "title": place_title(key)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out


## The map is kept in the world round this from now on: the car, or the player on foot.
func follow(node: Node3D) -> void:
	if not proving_ground:
		ground.call(&"follow", node)


## The ground stays under this wherever the player goes: the car they have walked away from.
func keep(node: Node3D) -> void:
	if not proving_ground:
		ground.call(&"keep", node)


## Has the map round a spot in the world, whole and solid, before it comes back: for the
## start, and before anything is put down somewhere far from where the player was.
func settle_at(at: Vector3) -> void:
	if not proving_ground:
		ground.call(&"settle_at", at)


## Throws away, now, what has left the world and was waiting its turn to go: for a test
## that jumps about the map.
func tidy() -> void:
	if proving_ground:
		return
	ground.call(&"tidy")
	parked.call(&"tidy")


## Where vehicles stand at the kerb in these tiles of the map, whether or not the tiles
## are in the world just now: for planning a way round them.
func standing_in(keys: Array[Vector2i]) -> Array[Vector3]:
	var out: Array[Vector3] = []
	if proving_ground:
		return out
	for key: Vector2i in keys:
		var facts: Dictionary = map.tile_facts(key)
		for entry: Array in Parked.plan(key, facts.get("parking", [])):
			out.append((entry[2] as Transform3D).origin)
	return out


func _on_tile_solid(key: Vector2i, facts: Dictionary) -> void:
	parked.call(&"add_tile", key, facts.get("parking", []))
	cordon.call(&"add_tile", key, facts.get("exits", []))


func _on_tile_dropped(key: Vector2i) -> void:
	parked.call(&"remove_tile", key)
	cordon.call(&"remove_tile", key)


func _process(delta: float) -> void:
	# Rain follows the camera, so there is always some in view and none wasted elsewhere.
	_rain_amount = move_toward(_rain_amount, 1.0 if Game.raining else 0.0, delta / 2.5)
	_rain.emitting = _rain_amount > 0.01
	_rain.amount_ratio = clampf(_rain_amount, 0.05, 1.0)
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera != null and _rain.emitting:
		var ahead: Vector3 = -camera.global_transform.basis.z
		ahead.y = 0.0
		_rain.global_position = camera.global_position + ahead.normalized() * 7.0 + Vector3(0.0, 9.0, 0.0)


# --- Sky and light -----------------------------------------------------------------------

func _add_sky_and_light() -> void:
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_SKY
	_sky_material = ShaderMaterial.new()
	_sky_material.shader = SKY_SHADER
	var sky: Sky = Sky.new()
	sky.sky_material = _sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	_environment.sky = sky
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	# Distance fades into the sky, which also hides the edge of the map.
	_environment.fog_enabled = true
	_environment.fog_density = 0.0011
	_environment.fog_aerial_perspective = 0.85
	_environment.fog_sky_affect = 0.0
	_environment.fog_sun_scatter = 0.0
	_environment.glow_intensity = 0.35
	_environment.glow_hdr_threshold = 1.15
	_environment.ssao_radius = 1.6
	_environment.ssao_intensity = 1.6
	var holder: WorldEnvironment = WorldEnvironment.new()
	holder.name = "Sky"
	holder.environment = _environment
	add_child(holder)

	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.shadow_enabled = true
	# Cloud spreads the light: soft-edged, weak shadows.
	_sun.light_angular_distance = 3.0
	# No hard glints off glass and paint: the sun is behind cloud.
	_sun.light_specular = 0.2
	_sun.shadow_opacity = 0.62
	_sun.shadow_blur = 1.5
	_sun.directional_shadow_blend_splits = true
	add_child(_sun)


func _apply_hour() -> void:
	var hour: float = Game.hour
	# How high the sun is: 1 at its highest, below 0 after dark.
	var day: float = sin((hour - 5.5) / 14.0 * PI)
	var daylight: float = smoothstep(-0.08, 0.22, day)
	var night: float = 1.0 - daylight
	var elevation: float = deg_to_rad(maxf(day, 0.06) * 38.0)
	var bearing: float = deg_to_rad(90.0 + (hour - 6.0) * 15.0)
	var to_sun: Vector3 = Vector3(cos(elevation) * sin(bearing), sin(elevation), -cos(elevation) * cos(bearing))
	_sun.look_at_from_position(Vector3.ZERO, -to_sun, Vector3.UP)
	_sun.light_energy = 0.85 * daylight
	_sun.visible = daylight > 0.02
	_sun.light_color = Color(1.0, 0.97, 0.92).lerp(Color(1.0, 0.80, 0.62), smoothstep(0.35, 0.0, day))

	var dusk: float = smoothstep(0.4, 0.0, day) * daylight
	var zenith: Color = Color(0.43, 0.46, 0.50).lerp(Color(0.40, 0.38, 0.42), dusk).lerp(Color(0.085, 0.080, 0.085), night)
	var horizon: Color = Color(0.72, 0.74, 0.76).lerp(Color(0.80, 0.68, 0.58), dusk).lerp(Color(0.21, 0.165, 0.125), night)
	_sky_material.set_shader_parameter(&"zenith", zenith)
	_sky_material.set_shader_parameter(&"horizon", horizon)
	# Below the horizon the sky is haze, not ground: distant things fade into it, and
	# from the air that is what lies beyond the edge of the map.
	_sky_material.set_shader_parameter(&"ground", Color(0.56, 0.58, 0.60).lerp(Color(0.80, 0.68, 0.58), dusk * 0.5).lerp(Color(0.06, 0.055, 0.055), night))
	_sky_material.set_shader_parameter(&"sun_dir", to_sun)
	_sky_material.set_shader_parameter(&"sun_glow", 0.35 * daylight)
	_sky_material.set_shader_parameter(&"brightness", 1.0)
	# After dark the cloud glows from the city under it, and that glow is most of the
	# light there is: street lamps are not modelled yet.
	_environment.ambient_light_energy = lerpf(1.0, 3.0, night)
	RenderingServer.global_shader_parameter_set(&"night", night)


func _apply_detail() -> void:
	var detail: int = clampi(int(Game.settings.get("detail", 1)), 0, 2)
	_environment.ssao_enabled = detail >= 1
	_environment.glow_enabled = detail >= 1
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if detail == 0 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = [90.0, 150.0, 230.0][detail]
	RenderingServer.directional_shadow_atlas_set_size([2048, 4096, 4096][detail], true)
	if parked != null:
		parked.call(&"set_detail", detail)


# --- Rain --------------------------------------------------------------------------------

func _add_rain() -> void:
	_rain = GPUParticles3D.new()
	_rain.name = "Rain"
	_rain.amount = 3200
	_rain.lifetime = 0.75
	_rain.preprocess = 0.75
	_rain.emitting = false
	_rain.local_coords = false
	_rain.visibility_aabb = AABB(Vector3(-18.0, -16.0, -18.0), Vector3(36.0, 20.0, 36.0))
	_rain.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
	_rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process: ParticleProcessMaterial = ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(14.0, 0.5, 14.0)
	process.direction = Vector3(0.12, -1.0, 0.05)
	process.spread = 2.0
	process.initial_velocity_min = 15.0
	process.initial_velocity_max = 19.0
	process.gravity = Vector3(0.0, -4.0, 0.0)
	_rain.process_material = process
	var streak: QuadMesh = QuadMesh.new()
	streak.size = Vector2(0.014, 0.55)
	var material: ShaderMaterial = ShaderMaterial.new()
	material.shader = RAIN_SHADER
	streak.material = material
	_rain.draw_pass_1 = streak
	add_child(_rain)
