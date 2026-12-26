extends Control
## The corner map: a window on the street atlas with the vehicle at its centre. North is
## always up, like a page of the atlas, and an arrow shows which way the vehicle faces.

const Kit := preload("res://src/ui/ui_kit.gd")
const Painter := preload("res://src/ui/atlas_painter.gd")

## Metres of the city shown across the width of the map.
const SPAN := 300.0
const TEXTURE_WIDTH := 2048

var map: RefCounted = null
var target: Node3D = null

var _texture: Texture2D = null
var _scale_px: float = 2.0


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Draws the atlas once into a texture. Call after the map data is loaded.
func prepare(map_data: RefCounted) -> void:
	map = map_data
	if map == null or not bool(map.get(&"available")) or DisplayServer.get_name() == "headless":
		return
	var rect: Rect2 = map.get(&"rect")
	_scale_px = float(TEXTURE_WIDTH) / rect.size.x
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(TEXTURE_WIDTH, int(ceil(rect.size.y * _scale_px)))
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var painter: Control = Painter.new()
	painter.set(&"map", map)
	painter.set(&"scale_px", _scale_px)
	painter.size = Vector2(viewport.size)
	viewport.add_child(painter)
	add_child(viewport)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image: Image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	image.generate_mipmaps()
	_texture = ImageTexture.create_from_image(image)
	viewport.queue_free()
	queue_redraw()


## The finished drawing, for saving to a file when checking the map by eye.
func atlas_image() -> Image:
	return _texture.get_image() if _texture != null else null


func _process(_delta: float) -> void:
	if visible and target != null:
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Kit.PAPER)
	if _texture == null or map == null or target == null or not is_instance_valid(target):
		return
	var xf: Transform3D = target.get_global_transform_interpolated()
	var rect: Rect2 = map.get(&"rect")
	var metres_per_px: float = SPAN / size.x
	var half: Vector2 = size * 0.5 * metres_per_px
	var centre: Vector2 = Vector2(xf.origin.x, xf.origin.z)
	# The part of the city under the window, then the part of that the drawing covers.
	var want: Rect2 = Rect2(centre - half, half * 2.0)
	var have: Rect2 = want.intersection(rect)
	if have.size.x > 0.0 and have.size.y > 0.0:
		var source: Rect2 = Rect2((have.position - rect.position) * _scale_px, have.size * _scale_px)
		var dest: Rect2 = Rect2((have.position - want.position) / metres_per_px, have.size / metres_per_px)
		draw_texture_rect_region(_texture, dest, source)

	# The vehicle: an arrow pointing the way its nose points.
	var nose: Vector3 = -xf.basis.z
	var heading: float = atan2(nose.x, -nose.z)
	var mid: Vector2 = size * 0.5
	draw_set_transform(mid, heading, Vector2.ONE)
	var arrow: PackedVector2Array = PackedVector2Array([Vector2(0, -13), Vector2(9, 10), Vector2(0, 5), Vector2(-9, 10)])
	var rim: PackedVector2Array = PackedVector2Array([Vector2(0, -17), Vector2(13, 14), Vector2(0, 8), Vector2(-13, 14)])
	draw_colored_polygon(rim, Kit.PAPER)
	draw_colored_polygon(arrow, Kit.ACCENT)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Frame, and a small N for north.
	draw_rect(Rect2(Vector2(1, 1), size - Vector2(2, 2)), Kit.INK, false, 2.0)
	var font: Font = get_theme_default_font()
	draw_rect(Rect2(Vector2(size.x - 30.0, 8.0), Vector2(22.0, 24.0)), Kit.PAPER)
	draw_string(font, Vector2(size.x - 25.0, 26.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_BODY, Kit.INK)
	draw_line(Vector2(size.x - 19.0, 8.0), Vector2(size.x - 19.0, 2.0), Kit.INK, 2.0)
