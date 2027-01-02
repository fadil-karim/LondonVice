extends RefCounted
## One file of the built map, opened: a tile of it, or the road network.
##
## The map build writes them (tools/map/tilefile.py): a short header in JSON saying what
## arrays the file holds, then the arrays themselves, packed. Each array comes out here
## in one call with no loop over its numbers, which is what makes a tile quick to load.

const MAGIC := "LVT1"

## What the file says about itself: for a tile, which one and where it lies.
var about: Dictionary = {}

var _sections: Dictionary = {}
var _body: PackedByteArray = PackedByteArray()


## Opens a file. Null if it is missing or is not one of ours.
static func open(path: String) -> RefCounted:
	var data: PackedByteArray = FileAccess.get_file_as_bytes(path)
	if data.size() < 8 or data.slice(0, 4).get_string_from_ascii() != MAGIC:
		return null
	var head_size: int = data.decode_u32(4)
	if data.size() < 8 + head_size:
		return null
	var parsed: Variant = JSON.parse_string(data.slice(8, 8 + head_size).get_string_from_utf8())
	if not parsed is Dictionary:
		return null
	var header: Dictionary = parsed
	var body: PackedByteArray = data.slice(8 + head_size).decompress(int(header.get("raw", 0)), FileAccess.COMPRESSION_ZSTD)
	if body.size() != int(header.get("raw", 0)):
		return null
	var file: RefCounted = new()
	file.set(&"about", header)
	file.call(&"_take", header.get("sections", {}), body)
	return file


func _take(sections: Dictionary, body: PackedByteArray) -> void:
	_sections = sections
	_body = body


func has(section: String) -> bool:
	return _sections.has(section)


## How many rows an array has: its first dimension.
func rows(section: String) -> int:
	var shape: Array = (_sections.get(section, {}) as Dictionary).get("shape", [])
	return int(shape[0]) if not shape.is_empty() else 0


func bytes(section: String) -> PackedByteArray:
	var entry: Dictionary = _sections.get(section, {})
	if entry.is_empty():
		return PackedByteArray()
	var at: int = int(entry["at"])
	return _body.slice(at, at + int(entry["n"]))


func floats(section: String) -> PackedFloat32Array:
	return bytes(section).to_float32_array()


func ints(section: String) -> PackedInt32Array:
	return bytes(section).to_int32_array()


## An array of x, y, z rows as points.
func points(section: String) -> PackedVector3Array:
	return bytes(section).to_vector3_array()


## An array of two-number rows as flat points.
func flat_points(section: String) -> PackedVector2Array:
	return bytes(section).to_vector2_array()


func json(section: String) -> Variant:
	return JSON.parse_string(bytes(section).get_string_from_utf8())
