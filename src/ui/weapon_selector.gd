extends CanvasLayer
## Choosing what to carry: hold the weapons button, point, let go.
##
## It is drawn as a compass card, in the same hand as the corner map: a paper ring marked
## off in degrees, a needle that swings to wherever the stick or the mouse points, and at
## each bearing a plate for one thing that can be carried, with empty hands as one of them.
## The picture on a plate is cut from the weapon's own model. While it is up the world runs
## slowly instead of stopping, and the stick and the mouse point here instead of turning
## the view.

const Kit := preload("res://src/ui/ui_kit.gd")
const WeaponModel := preload("res://src/weapons/weapon_model.gd")
const Bank := preload("res://src/audio/sound_bank.gd")

## How fast the world runs while choosing: a share of its usual speed.
const SLOW := 0.3
## Seconds for the world to slow down, and to come back up to speed.
const EASE := 0.12
const RING_OUTER := 196.0
const RING_INNER := 152.0
const PLATE := Vector2(250.0, 112.0)
const PLATE_GAP := 22.0
## The room on a plate for the picture, and where it starts.
const PICTURE := Rect2(18.0, 12.0, 220.0, 54.0)
## A small weapon is drawn up to this many times larger than the rest, so it can be made out.
const SMALL_GROWS := 1.9
## The plate the needle is on is this much larger than the others.
const CHOSEN_GROWS := 1.06
## The pictures are drawn once, this many times the size they are shown at, with their
## edges smoothed, and kept. A model drawn straight onto the screen has ragged edges.
const PICTURE_DETAIL := 2.0

var arsenal: Node = null

var _face: Control = null
var _open: bool = false
## How far up the card is, from 0 (away) to 1.
var _shown: float = 0.0
## What can be carried: {"weapon": the weapon or null for empty hands, "bearing": radians
## clockwise from straight up} each.
var _choices: Array = []
## The choice the needle is on, or -1 with nothing to choose from.
var _picked: int = -1
var _needle: float = 0.0
## True from when this slowed the world until it has let it back up to speed.
var _slowing: bool = false
var _players: Dictionary = {}
## Where the pictures are drawn and kept, and for each weapon the part of it that is its
## picture and the size that is shown at on an ordinary plate.
var _pictures: SubViewport = null
var _cells: Dictionary = {}
var _pictured: Array = []


func _ready() -> void:
	layer = 12
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_face = Control.new()
	_face.set_anchors_preset(Control.PRESET_FULL_RECT)
	_face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_face.draw.connect(_draw_face)
	add_child(_face)
	# Sound is made from arithmetic; there is no point when nothing can play it.
	if DisplayServer.get_name() != "headless":
		for kind: String in ["open", "point", "take"]:
			var player: AudioStreamPlayer = AudioStreamPlayer.new()
			player.stream = Bank.card(kind)
			player.volume_db = -9.0
			add_child(player)
			_players[kind] = player


func _exit_tree() -> void:
	# Never leave the world slow, or the stick pointing at nothing, behind a card that has gone.
	if _slowing:
		Engine.time_scale = 1.0
		_slowing = false
	if _open:
		Inputs.pointing = false


func is_open() -> bool:
	return _open


## The weapon the needle is on, null for empty hands or with nothing chosen.
func picked() -> RefCounted:
	return (_choices[_picked] as Dictionary)["weapon"] if _picked >= 0 else null


## Brings the card up with the needle on what is in hand.
func open() -> void:
	if _open or arsenal == null:
		return
	_choices.clear()
	var weapons: Array = arsenal.get(&"weapons")
	# Empty hands sit at the bottom, and the weapons go round from there.
	var things: Array = [null]
	things.append_array(weapons)
	for i: int in things.size():
		_choices.append({"weapon": things[i], "bearing": wrapf(PI + TAU * float(i) / float(things.size()), 0.0, TAU)})
	_picked = maxi(things.find(arsenal.call(&"held")), 0)
	_needle = float((_choices[_picked] as Dictionary)["bearing"])
	_draw_pictures(weapons)
	_open = true
	_slowing = true
	Inputs.pointing = true
	visible = true
	_play("open")


## Puts the card away. With `take`, what the needle was on is taken in hand.
func close(take: bool) -> void:
	if not _open:
		return
	_open = false
	Inputs.pointing = false
	if take and _picked >= 0 and arsenal != null:
		var weapon: RefCounted = picked()
		if weapon != arsenal.call(&"held"):
			arsenal.call(&"take", weapon)
			_play("take")


func _process(delta: float) -> void:
	if not _open and not _slowing and _shown <= 0.0:
		return
	# A pause takes the card away, and the choice with it.
	if _open and get_tree().paused:
		close(false)
	# The card itself keeps to the clock on the wall, however slowly the world is running.
	var real: float = delta / maxf(Engine.time_scale, 0.05)
	if _slowing:
		var want: float = SLOW if _open else 1.0
		Engine.time_scale = want if get_tree().paused else move_toward(Engine.time_scale, want, real / EASE * (1.0 - SLOW))
		if not _open and is_equal_approx(Engine.time_scale, 1.0):
			Engine.time_scale = 1.0
			_slowing = false
	_shown = move_toward(_shown, 1.0 if _open else 0.0, real / 0.09)
	visible = _shown > 0.0
	if _open:
		var at: Vector2 = Inputs.point()
		if at != Vector2.ZERO:
			var bearing: float = wrapf(atan2(at.x, -at.y), 0.0, TAU)
			var nearest: int = _picked
			var least: float = INF
			for i: int in _choices.size():
				var off: float = absf(angle_difference(bearing, float((_choices[i] as Dictionary)["bearing"])))
				if off < least:
					least = off
					nearest = i
			if nearest != _picked:
				_picked = nearest
				_play("point")
		if _picked >= 0:
			_needle = lerp_angle(_needle, float((_choices[_picked] as Dictionary)["bearing"]), 1.0 - exp(-22.0 * real))
	_face.queue_redraw()


func _play(kind: String) -> void:
	if _players.has(kind):
		(_players[kind] as AudioStreamPlayer).play()


## Draws the picture of each weapon, cut from its own model, into a small picture of its
## own that the plates then show. They are laid out once and drawn again each time the card
## comes up, which costs nothing and means they are never stale.
func _draw_pictures(weapons: Array) -> void:
	var keys: Array = weapons.map(func(weapon: RefCounted) -> String: return str(weapon.get(&"key")))
	if _pictures != null and keys == _pictured:
		_pictures.render_target_update_mode = SubViewport.UPDATE_ONCE
		return
	if _pictures != null:
		_pictures.queue_free()
	_pictured = keys
	_cells.clear()
	_pictures = SubViewport.new()
	_pictures.transparent_bg = true
	_pictures.disable_3d = true
	_pictures.msaa_2d = Viewport.MSAA_4X
	_pictures.render_target_update_mode = SubViewport.UPDATE_ONCE
	# One scale for all of them, so a rifle is drawn longer than a pistol as it is.
	var common: float = INF
	for key: String in keys:
		var box: Rect2 = WeaponModel.outline(key)["rect"]
		if box.size.x > 0.0 and box.size.y > 0.0:
			common = minf(common, minf(PICTURE.size.x / box.size.x, PICTURE.size.y / box.size.y))
	var detail: float = PICTURE_DETAIL * CHOSEN_GROWS
	var edge: float = 4.0
	var down: float = 0.0
	var across: float = 1.0
	for key: String in keys:
		var shape: Dictionary = WeaponModel.outline(key)
		var box: Rect2 = shape["rect"]
		if box.size.x <= 0.0 or box.size.y <= 0.0:
			continue
		# To the scale of the others, or as large as there is room for if that is small.
		var scale: float = minf(minf(PICTURE.size.x / box.size.x, PICTURE.size.y / box.size.y), common * SMALL_GROWS)
		var cell: Rect2 = Rect2(0.0, down, ceilf(box.size.x * scale * detail) + edge * 2.0, ceilf(box.size.y * scale * detail) + edge * 2.0)
		var picture: MeshInstance2D = MeshInstance2D.new()
		picture.mesh = shape["mesh"]
		picture.scale = Vector2.ONE * scale * detail
		picture.position = cell.position + Vector2(edge, edge) - box.position * scale * detail
		_pictures.add_child(picture)
		_cells[key] = {"part": cell, "size": cell.size / detail}
		down += cell.size.y
		across = maxf(across, cell.size.x)
	_pictures.size = Vector2i(int(across), maxi(int(down), 1))
	add_child(_pictures)


# --- Drawing -----------------------------------------------------------------------------

func _draw_face() -> void:
	if _shown <= 0.0 or _choices.is_empty():
		return
	var up: float = smoothstep(0.0, 1.0, _shown)
	var mid: Vector2 = (_face.size * 0.5).round()
	var font: Font = ThemeDB.fallback_font
	_face.draw_rect(Rect2(Vector2.ZERO, _face.size), Color(0.02, 0.03, 0.04, 0.42 * up))
	# The card comes up from slightly small.
	_face.draw_set_transform(mid, 0.0, Vector2.ONE * lerpf(0.9, 1.0, up))
	var paper: Color = Color(Kit.PAPER, up)
	var ink: Color = Color(Kit.INK, up)
	_face.draw_arc(Vector2.ZERO, (RING_OUTER + RING_INNER) * 0.5, 0.0, TAU, 144, paper, RING_OUTER - RING_INNER, true)
	_face.draw_arc(Vector2.ZERO, RING_OUTER, 0.0, TAU, 144, ink, 2.0, true)
	_face.draw_arc(Vector2.ZERO, RING_INNER, 0.0, TAU, 144, ink, 2.0, true)
	for step: int in 72:
		var way: Vector2 = _way(deg_to_rad(float(step) * 5.0))
		var reach: float = 20.0 if step % 18 == 0 else (13.0 if step % 6 == 0 else 7.0)
		_face.draw_line(way * (RING_INNER + 5.0), way * (RING_INNER + 5.0 + reach), ink if step % 6 == 0 else Color(Kit.INK, 0.55 * up), 2.0 if step % 6 == 0 else 1.0, true)
	for i: int in _choices.size():
		_draw_plate(i, font, up)
	# The needle: one end in the accent colour on what is chosen, the other in ink.
	var along: Vector2 = _way(_needle)
	var across: Vector2 = Vector2(-along.y, along.x)
	var tip: Vector2 = along * (RING_INNER - 12.0)
	var tail: Vector2 = -along * 52.0
	var half: float = 10.0
	_face.draw_colored_polygon(PackedVector2Array([along * (RING_INNER - 6.0), across * (half + 3.0), -along * 58.0, -across * (half + 3.0)]), paper)
	_face.draw_colored_polygon(PackedVector2Array([tip, across * half, -across * half]), Color(Kit.ACCENT, up))
	_face.draw_colored_polygon(PackedVector2Array([tail, across * half, -across * half]), ink)
	_face.draw_circle(Vector2.ZERO, 6.5, paper)
	_face.draw_circle(Vector2.ZERO, 3.0, ink)
	_face.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# How to use it, under the card, in whatever the player has in their hands.
	var with_what: String = "Move the mouse" if Inputs.device == Inputs.DEVICE_KEYS else _look_name()
	var words: String = "%s to choose.  Let go of %s to take it." % [with_what, Inputs.prompt(&"weapon_select")]
	var width: float = font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_BODY).x
	var pill: Rect2 = Rect2(mid.x - width * 0.5 - 16.0, mid.y + RING_OUTER + PLATE_GAP + PLATE.y + 26.0, width + 32.0, 36.0)
	_face.draw_style_box(Kit.flat(Color(Kit.SLATE, Kit.SLATE.a * up), 4, 0), pill)
	_face.draw_string(font, Vector2(pill.position.x + 16.0, pill.position.y + 24.0), words, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_BODY, Color(Kit.TEXT, up))


## One plate: the picture of the thing, its name under it and how many rounds are in it.
func _draw_plate(index: int, font: Font, up: float) -> void:
	var choice: Dictionary = _choices[index]
	var weapon: RefCounted = choice["weapon"]
	var way: Vector2 = _way(float(choice["bearing"]))
	var chosen: bool = index == _picked
	# Far enough out along its bearing to clear the ring whichever way it lies.
	var out: float = RING_OUTER + PLATE_GAP + absf(way.x) * PLATE.x * 0.5 + absf(way.y) * PLATE.y * 0.5
	var size: Vector2 = PLATE * (CHOSEN_GROWS if chosen else 1.0)
	var corner: Vector2 = (way * out - size * 0.5).round()
	var paper: Color = Color(Kit.PAPER if chosen else Kit.PAPER_DIM, up * (1.0 if chosen else 0.9))
	var ink: Color = Color(Kit.INK, up)
	var soft: Color = Color(Kit.INK, 0.62 * up)
	_face.draw_style_box(Kit.flat(paper, 3, 0), Rect2(corner, size))
	_face.draw_rect(Rect2(corner, Vector2(7.0, size.y)), Color(Kit.ACCENT, up if chosen else 0.55 * up))
	if chosen:
		_face.draw_rect(Rect2(corner, size).grow(1.5), Color(Kit.ACCENT, up), false, 3.0)
		# A mark on the ring where the needle has settled.
		var side: Vector2 = Vector2(-way.y, way.x)
		_face.draw_colored_polygon(PackedVector2Array([way * (RING_OUTER - 4.0), way * (RING_OUTER + 12.0) + side * 9.0, way * (RING_OUTER + 12.0) - side * 9.0]), Color(Kit.ACCENT, up))
	var grow: float = size.x / PLATE.x
	var room: Rect2 = Rect2(corner + PICTURE.position * grow, PICTURE.size * grow)
	var title: String = "Empty hands"
	var note: String = ""
	if weapon != null:
		title = str(weapon.get(&"title"))
		note = "%d of %d" % [int(weapon.call(&"ready_rounds")), int(weapon.call(&"capacity"))]
		var cell: Dictionary = _cells.get(str(weapon.get(&"key")), {})
		if not cell.is_empty() and _pictures != null:
			var shown: Vector2 = (cell["size"] as Vector2) * grow
			_face.draw_texture_rect_region(_pictures.get_texture(), Rect2(room.get_center() - shown * 0.5, shown), cell["part"], ink)
	else:
		# Nothing to draw for nothing carried: a dashed rule where a picture would be.
		_face.draw_dashed_line(Vector2(room.position.x + 30.0, room.get_center().y), Vector2(room.end.x - 30.0, room.get_center().y), soft, 2.0, 9.0)
	var line: float = corner.y + size.y - 18.0 * grow
	_face.draw_string(font, Vector2(corner.x + 18.0 * grow, line), title.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.SIZE_BODY, ink)
	if not note.is_empty():
		_face.draw_string(font, Vector2(corner.x, line), note, HORIZONTAL_ALIGNMENT_RIGHT, size.x - 14.0 * grow, Kit.SIZE_SMALL, soft)
	if arsenal != null and weapon == arsenal.call(&"held"):
		# A tab standing up from the plate, as on a card in a filing drawer.
		var words: String = "IN HAND"
		var wide: float = font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 16.0
		var tab: Rect2 = Rect2(corner.x + size.x - wide - 10.0, corner.y - 19.0, wide, 20.0)
		_face.draw_style_box(Kit.flat(Color(Kit.ACCENT, up), 3, 0), tab)
		_face.draw_string(font, Vector2(tab.position.x + 8.0, tab.position.y + 14.0), words, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(Kit.PAPER, up))


## The direction a bearing points on the screen: 0 is straight up, and it turns clockwise.
func _way(bearing: float) -> Vector2:
	return Vector2(sin(bearing), -cos(bearing))


## Which stick points here: the one that looks around.
func _look_name() -> String:
	var name: String = Inputs.prompt(&"look_right")
	for stem: String in ["Right stick", "Left stick"]:
		if name.begins_with(stem):
			return stem
	return name
