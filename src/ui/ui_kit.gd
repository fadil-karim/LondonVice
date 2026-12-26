extends RefCounted
## Colours, sizes and small builders shared by everything drawn on the screen, so the
## plate, the corner map, the menus and the handling panel look like one family.

## Pale paper and dark ink, as in a printed street atlas, with one accent colour.
const PAPER := Color(0.945, 0.929, 0.894)
const PAPER_DIM := Color(0.865, 0.840, 0.790)
const INK := Color(0.105, 0.120, 0.140)
const INK_SOFT := Color(0.105, 0.120, 0.140, 0.62)
const ACCENT := Color(0.890, 0.310, 0.150)
const SLATE := Color(0.070, 0.085, 0.100, 0.93)
const SLATE_LINE := Color(1.0, 1.0, 1.0, 0.10)
const TEXT := Color(0.925, 0.930, 0.935)
const TEXT_DIM := Color(0.925, 0.930, 0.935, 0.58)
const GOOD := Color(0.36, 0.76, 0.48)
const WARN := Color(0.95, 0.70, 0.22)
const BAD := Color(0.93, 0.33, 0.27)

const SIZE_SMALL := 14
const SIZE_BODY := 16
const SIZE_TITLE := 22
const SIZE_PLATE := 30


static func flat(colour: Color, radius: int = 6, margin: int = 12) -> StyleBoxFlat:
	var box: StyleBoxFlat = StyleBoxFlat.new()
	box.bg_color = colour
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(margin)
	return box


static func label(text: String, size: int = SIZE_BODY, colour: Color = TEXT) -> Label:
	var out: Label = Label.new()
	out.text = text
	out.add_theme_font_size_override(&"font_size", size)
	out.add_theme_color_override(&"font_color", colour)
	return out


## A button in the dark menu style. `focusable` false keeps it out of the way of the
## keys and stick that are driving the car.
static func button(text: String, focusable: bool = true) -> Button:
	var out: Button = Button.new()
	out.text = text
	out.add_theme_font_size_override(&"font_size", SIZE_BODY)
	out.add_theme_color_override(&"font_color", TEXT)
	out.add_theme_color_override(&"font_hover_color", Color.WHITE)
	out.add_theme_color_override(&"font_focus_color", Color.WHITE)
	out.add_theme_color_override(&"font_pressed_color", Color.WHITE)
	out.add_theme_stylebox_override(&"normal", _button_box(Color(1, 1, 1, 0.07), Color(1, 1, 1, 0.0)))
	out.add_theme_stylebox_override(&"hover", _button_box(Color(1, 1, 1, 0.14), Color(1, 1, 1, 0.0)))
	out.add_theme_stylebox_override(&"pressed", _button_box(Color(ACCENT, 0.85), Color(1, 1, 1, 0.0)))
	out.add_theme_stylebox_override(&"focus", _button_box(Color(1, 1, 1, 0.0), ACCENT))
	out.add_theme_stylebox_override(&"disabled", _button_box(Color(1, 1, 1, 0.03), Color(1, 1, 1, 0.0)))
	if not focusable:
		out.focus_mode = Control.FOCUS_NONE
	return out


static func _button_box(fill: Color, border: Color) -> StyleBoxFlat:
	var box: StyleBoxFlat = flat(fill, 5, 8)
	box.content_margin_left = 14
	box.content_margin_right = 14
	if border.a > 0.0:
		box.set_border_width_all(2)
		box.border_color = border
		box.draw_center = false
	return box
