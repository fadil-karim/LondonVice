extends Control
## The corner map: a page of a street atlas with the player at its centre. North is
## always up, and an arrow shows which way they face.
##
## It is drawn from the world itself. A second, flat-coloured copy of the ground, water
## and buildings round the player is kept by the map's tiles (tiles.gd, `mirror_into`),
## in a little world of its own that a camera looks straight down on. The street names
## are set on top, from the tiles that are in the world.

const Kit := preload("res://src/ui/ui_kit.gd")
const MapData := preload("res://src/world/map_data.gd")
const GROUND_SHADER := preload("res://src/ui/atlas_ground.gdshader")
const BLOCK_SHADER := preload("res://src/ui/atlas_block.gdshader")
const EDGE_SHADER := preload("res://src/ui/atlas_edge.gdshader")

## Metres of the city shown across the width of the map.
const SPAN := 300.0
## The picture is drawn this many pixels across, and shown smaller.
const PICTURE := 680
## The names and the cordon marks near by are looked up again once the player has gone
## this far, in metres; they are kept for this far round.
const LOOK_AGAIN := 30.0
const LOOK_ROUND := 260.0

const BLOCK := Color(0.842, 0.815, 0.762)
const BLOCK_TALL := Color(0.790, 0.760, 0.705)
const PARK := Color(0.760, 0.835, 0.705)
const WATER := Color(0.690, 0.790, 0.850)
const PLAZA := Color(0.905, 0.888, 0.850)
const STREET := Color(1.0, 0.995, 0.985)
const STREET_EDGE := Color(0.560, 0.540, 0.505)
const WALK := Color(0.975, 0.965, 0.945)
const STONE := Color(0.700, 0.680, 0.640)
const GRAVEL := Color(0.860, 0.845, 0.815)
const CORDON := Color(0.890, 0.310, 0.150)
## The atlas colour of each kind of ground, by the names the map gives them.
const KIND_COLOURS: Dictionary = {
	"road": STREET, "paving": WALK, "kerb": Kit.PAPER, "pavement": Kit.PAPER, "plaza": PLAZA, "grass": PARK,
	"stone": STONE, "bed": WATER, "water": WATER, "gravel": GRAVEL, "deep": WATER,
}

var map: RefCounted = null
var target: Node3D = null

var _tiles: Node3D = null
var _viewport: SubViewport = null
var _camera: Camera3D = null
var _picture: TextureRect = null
var _overlay: Control = null
var _looked_from: Vector2 = Vector2(INF, INF)
var _names: Array[Dictionary] = []
var _closed: Array[Dictionary] = []


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Sets the map up. `tiles` is the node that keeps the map in the world. With no screen
## to draw on there is nothing to do.
func prepare(map_data: RefCounted, tiles: Node3D) -> void:
	map = map_data
	_tiles = tiles
	if map == null or tiles == null or not bool(map.get(&"available")) or DisplayServer.get_name() == "headless":
		return
	_viewport = SubViewport.new()
	_viewport.size = Vector2i(PICTURE, PICTURE)
	_viewport.own_world_3d = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.positional_shadow_atlas_size = 0
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(_viewport)
	var paper: Environment = Environment.new()
	paper.background_mode = Environment.BG_COLOR
	paper.background_color = Kit.PAPER
	paper.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	paper.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var holder: WorldEnvironment = WorldEnvironment.new()
	holder.environment = paper
	_viewport.add_child(holder)
	_camera = Camera3D.new()
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = SPAN
	_camera.near = 1.0
	_camera.far = 1200.0
	# Straight down, with north at the top of the page.
	_camera.transform = Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3(0.0, 800.0, 0.0))
	_viewport.add_child(_camera)
	_camera.make_current()
	var copy: Node3D = Node3D.new()
	copy.name = "Copy"
	_viewport.add_child(copy)

	var ground: ShaderMaterial = ShaderMaterial.new()
	ground.shader = GROUND_SHADER
	var palette: PackedVector3Array = PackedVector3Array()
	var kinds: Array = map.get(&"kinds")
	for i: int in 16:
		var colour: Color = KIND_COLOURS.get(str(kinds[i]) if i < kinds.size() else "", Kit.PAPER)
		palette.append(Vector3(colour.r, colour.g, colour.b))
	ground.set_shader_parameter(&"palette", palette)
	var block: ShaderMaterial = ShaderMaterial.new()
	block.shader = BLOCK_SHADER
	var water: StandardMaterial3D = StandardMaterial3D.new()
	water.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	water.albedo_color = WATER
	_tiles.call(&"mirror_into", copy, {"ground": ground, "building": block, "water": water})

	_picture = TextureRect.new()
	_picture.texture = _viewport.get_texture()
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_SCALE
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_picture.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var edges: ShaderMaterial = ShaderMaterial.new()
	edges.shader = EDGE_SHADER
	_picture.material = edges
	add_child(_picture)
	_overlay = Control.new()
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)


## The map as it is drawn just now, for saving to a file when checking it by eye.
func atlas_image() -> Image:
	return _viewport.get_texture().get_image() if _viewport != null else null


func _process(_delta: float) -> void:
	if not visible or _viewport == null or target == null or not is_instance_valid(target):
		return
	var at: Vector3 = target.get_global_transform_interpolated().origin
	_camera.position = Vector3(at.x, 800.0, at.z)
	(_picture.material as ShaderMaterial).set_shader_parameter(&"pixel", Vector2(1.0 / maxf(size.x, 1.0), 1.0 / maxf(size.y, 1.0)))
	var here: Vector2 = Vector2(at.x, at.z)
	if here.distance_to(_looked_from) > LOOK_AGAIN:
		_look_round(here)
	_overlay.queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Kit.PAPER)
	if _viewport == null:
		# no picture to be had: the frame and the arrow still say which way is north
		_draw_marks(self)


## Finds the street names and the closed roads near enough to come into the picture soon.
func _look_round(here: Vector2) -> void:
	_looked_from = here
	_names.clear()
	_closed.clear()
	var labels: Dictionary = _tiles.call(&"labels")
	var reach: Rect2 = Rect2(here, Vector2.ZERO).grow(LOOK_ROUND)
	for key: Vector2i in labels:
		if not (map.call(&"tile_rect", key) as Rect2).intersects(reach):
			continue
		for label: Dictionary in labels[key]:
			if reach.has_point(Vector2(float(label["x"]), float(label["z"]))):
				_names.append(label)
	for exit: Dictionary in map.get(&"exits"):
		if reach.has_point(Vector2(float(exit["x"]), float(exit["z"]))):
			_closed.append(exit)


func _draw_overlay() -> void:
	if target == null or not is_instance_valid(target):
		return
	var centre3: Vector3 = target.get_global_transform_interpolated().origin
	var centre: Vector2 = Vector2(centre3.x, centre3.z)
	var px: float = size.x / SPAN
	var mid: Vector2 = size * 0.5
	var window: Rect2 = Rect2(Vector2.ZERO, size).grow(60.0)

	# Where the police have closed the way out.
	for exit: Dictionary in _closed:
		var at: Vector2 = mid + (Vector2(float(exit["x"]), float(exit["z"])) - centre) * px
		if not window.has_point(at):
			continue
		var along: Vector2 = Vector2(float(exit.get("dir_x", 0.0)), float(exit.get("dir_z", 1.0))).normalized()
		var across: Vector2 = Vector2(-along.y, along.x)
		# The tape as it runs, and never too short to see.
		var span: Vector2 = MapData.closure_span(exit) * px
		var short: float = maxf(8.0 - (span.y - span.x), 0.0) * 0.5
		_overlay.draw_line(at + across * (span.x - short), at + across * (span.y + short), CORDON, 3.0, true)

	# Street names, set along their streets.
	var font: Font = get_theme_default_font()
	for label: Dictionary in _names:
		var at: Vector2 = mid + (Vector2(float(label["x"]), float(label["z"])) - centre) * px
		if not window.has_point(at):
			continue
		var cls: String = str(label.get("cls", ""))
		var main: bool = cls in ["primary", "secondary", "trunk"]
		var minor: bool = cls in ["footway", "service", "pedestrian"]
		var font_size: int = 15 if main else (10 if minor else 12)
		var text: String = str(label["text"]).to_upper() if main else str(label["text"])
		var text_size: Vector2 = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		_overlay.draw_set_transform(at, deg_to_rad(float(label.get("angle_deg", 0.0))), Vector2.ONE)
		var origin: Vector2 = Vector2(-text_size.x * 0.5, font_size * 0.36)
		_overlay.draw_string_outline(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 3, Color(Kit.PAPER, 0.85))
		_overlay.draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Kit.INK if not minor else Kit.INK_SOFT)
	_overlay.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_draw_marks(_overlay)


## The arrow for the player, the frame, and a small N for north.
func _draw_marks(on: Control) -> void:
	var mid: Vector2 = size * 0.5
	if target != null and is_instance_valid(target):
		var nose: Vector3 = -target.get_global_transform_interpolated().basis.z
		on.draw_set_transform(mid, atan2(nose.x, -nose.z), Vector2.ONE)
		var arrow: PackedVector2Array = PackedVector2Array([Vector2(0, -13), Vector2(9, 10), Vector2(0, 5), Vector2(-9, 10)])
		var rim: PackedVector2Array = PackedVector2Array([Vector2(0, -17), Vector2(13, 14), Vector2(0, 8), Vector2(-13, 14)])
		on.draw_colored_polygon(rim, Kit.PAPER)
		on.draw_colored_polygon(arrow, Kit.ACCENT)
		on.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	on.draw_rect(Rect2(Vector2(1, 1), size - Vector2(2, 2)), Kit.INK, false, 2.0)
	var font: Font = get_theme_default_font()
	on.draw_rect(Rect2(Vector2(size.x - 30.0, 8.0), Vector2(22.0, 24.0)), Kit.PAPER)
	on.draw_string(font, Vector2(size.x - 25.0, 26.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_BODY, Kit.INK)
	on.draw_line(Vector2(size.x - 19.0, 8.0), Vector2(size.x - 19.0, 2.0), Kit.INK, 2.0)
