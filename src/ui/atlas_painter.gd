extends Control
## Draws the whole map once, in the style of a printed street atlas: pale paper, blocks of
## building, white streets with their names set along them. The corner map then shows a
## window of this drawing, so it costs nothing while driving.

const Kit := preload("res://src/ui/ui_kit.gd")

const BLOCK := Color(0.842, 0.815, 0.762)
const BLOCK_TALL := Color(0.790, 0.760, 0.705)
const PARK := Color(0.760, 0.835, 0.705)
const WATER := Color(0.690, 0.790, 0.850)
const PLAZA := Color(0.905, 0.888, 0.850)
const STREET := Color(1.0, 0.995, 0.985)
const STREET_MAIN := Color(0.995, 0.935, 0.800)
const STREET_EDGE := Color(0.560, 0.540, 0.505)
const WALK := Color(0.975, 0.965, 0.945)
const CORDON := Color(0.890, 0.310, 0.150)

var map: RefCounted = null
## Pixels per metre in this drawing.
var scale_px: float = 2.0


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Kit.PAPER)
	if map == null:
		return
	var atlas: Dictionary = map.get(&"atlas")
	for ring: Variant in atlas.get("parks", []):
		_fill(ring, PARK)
	for ring: Variant in atlas.get("water", []):
		_fill(ring, WATER)
	for ring: Variant in atlas.get("plazas", []):
		_fill(ring, PLAZA)

	# Streets under the buildings' edges: casing first, then the fill, so junctions join up.
	var edges: Array = map.get(&"edges")
	var order: Array[String] = ["footway", "pedestrian", "road"]
	for kind: String in order:
		for edge: Dictionary in edges:
			if str(edge.get("kind", "road")) != kind:
				continue
			var line: PackedVector2Array = _line(edge)
			if line.size() < 2:
				continue
			var width: float = maxf(float(edge.get("width", 5.0)) * scale_px, 3.0)
			if kind == "footway":
				draw_polyline(line, WALK, maxf(width * 0.8, 2.0), true)
			else:
				draw_polyline(line, STREET_EDGE, width + 3.0, true)
				_round_ends(line, STREET_EDGE, (width + 3.0) * 0.5)
	for kind: String in ["pedestrian", "road"]:
		for pass_main: bool in [false, true]:
			for edge: Dictionary in edges:
				if str(edge.get("kind", "road")) != kind:
					continue
				var main: bool = str(edge.get("class", "")) in ["primary", "primary_link", "secondary"]
				if main != pass_main:
					continue
				var line: PackedVector2Array = _line(edge)
				if line.size() < 2:
					continue
				var width: float = maxf(float(edge.get("width", 5.0)) * scale_px, 3.0)
				var colour: Color = STREET_MAIN if main else (WALK if kind == "pedestrian" else STREET)
				draw_polyline(line, colour, width, true)
				_round_ends(line, colour, width * 0.5)

	var heights: Array = atlas.get("building_heights", [])
	var rings: Array = atlas.get("buildings", [])
	for i: int in rings.size():
		var tall: bool = i < heights.size() and float(heights[i]) > 45.0
		_fill(rings[i], BLOCK_TALL if tall else BLOCK)

	# Where the police have closed the way out.
	for exit: Dictionary in map.get(&"exits"):
		var at: Vector2 = _to_px(float(exit["x"]), float(exit["z"]))
		var along: Vector2 = Vector2(float(exit.get("dir_x", 0.0)), float(exit.get("dir_z", 1.0))).normalized()
		var across: Vector2 = Vector2(-along.y, along.x) * maxf(float(exit.get("street_width", 6.0)) * 0.5 * scale_px, 4.0)
		draw_line(at - across, at + across, CORDON, 4.0, true)

	# Street names, set along their streets.
	var font: Font = get_theme_default_font()
	for label: Dictionary in atlas.get("labels", []):
		var cls: String = str(label.get("cls", ""))
		var main: bool = cls in ["primary", "secondary"]
		var minor: bool = cls in ["footway", "service", "pedestrian"]
		var font_size: int = 27 if main else (17 if minor else 21)
		var text: String = str(label["text"]).to_upper() if main else str(label["text"])
		var text_size: Vector2 = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		draw_set_transform(_to_px(float(label["x"]), float(label["z"])), deg_to_rad(float(label.get("angle_deg", 0.0))), Vector2.ONE)
		var origin: Vector2 = Vector2(-text_size.x * 0.5, font_size * 0.36)
		draw_string_outline(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 5, Color(Kit.PAPER, 0.85))
		draw_string(font, origin, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Kit.INK if not minor else Kit.INK_SOFT)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _to_px(x: float, z: float) -> Vector2:
	var rect: Rect2 = map.get(&"rect")
	return Vector2((x - rect.position.x) * scale_px, (z - rect.position.y) * scale_px)


func _line(edge: Dictionary) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	for point: Variant in edge.get("pts", []):
		out.append(_to_px(float(point[0]), float(point[2])))
	return out


func _round_ends(line: PackedVector2Array, colour: Color, radius: float) -> void:
	if radius < 2.0:
		return
	draw_circle(line[0], radius, colour)
	draw_circle(line[line.size() - 1], radius, colour)


func _fill(ring: Variant, colour: Color) -> void:
	var flat: Array = ring
	var points: PackedVector2Array = PackedVector2Array()
	for i: int in range(0, flat.size() - 1, 2):
		var p: Vector2 = _to_px(float(flat[i]), float(flat[i + 1]))
		if points.is_empty() or points[points.size() - 1].distance_squared_to(p) > 0.04:
			points.append(p)
	if points.size() > 3 and points[0].distance_squared_to(points[points.size() - 1]) < 0.04:
		points.remove_at(points.size() - 1)
	if points.size() < 3:
		return
	var triangles: PackedInt32Array = Geometry2D.triangulate_polygon(points)
	if triangles.is_empty():
		return
	var colours: PackedColorArray = PackedColorArray()
	colours.resize(points.size())
	colours.fill(colour)
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), triangles, points, colours)
