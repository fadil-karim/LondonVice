extends RefCounted
## Loads and saves a vehicle's handling file.
##
## Every vehicle keeps its numbers in one JSON file under res://handling/. A schema (an
## array of dictionaries, one per value) describes each number: where it lives in the
## debug panel, its range and what it does. Values missing from the file fall back to the
## schema default, so an old file keeps working when a value is added.
##
## Saving from the editor writes straight back into the project. An exported build cannot
## write inside its own package, so it saves to user://handling/ and reads that copy first.

const FORMAT := 1


static func project_path(vehicle: String) -> String:
	return "res://handling/%s.json" % vehicle


static func user_path(vehicle: String) -> String:
	return "user://handling/%s.json" % vehicle


## True when a save lands in the project folder rather than the user folder.
static func saves_into_project() -> bool:
	return OS.has_feature("editor")


static func defaults(schema: Array) -> Dictionary:
	var out: Dictionary = {}
	for entry: Dictionary in schema:
		out[entry["key"]] = _copy(entry["default"])
	return out


## Returns the values for a vehicle: schema defaults, overlaid by the project file,
## overlaid by the user's saved copy when there is one.
static func load_values(vehicle: String, schema: Array, use_user_copy: bool = true) -> Dictionary:
	var values: Dictionary = defaults(schema)
	_overlay(values, schema, _read(project_path(vehicle)))
	if use_user_copy and not saves_into_project():
		_overlay(values, schema, _read(user_path(vehicle)))
	return values


## Writes the values and returns the path that was written, or "" on failure.
static func save_values(vehicle: String, schema: Array, values: Dictionary, display_name: String = "") -> String:
	var path: String = project_path(vehicle) if saves_into_project() else user_path(vehicle)
	if not saves_into_project():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://handling"))
	var ordered: Dictionary = {}
	for entry: Dictionary in schema:
		var key: String = entry["key"]
		ordered[key] = _tidy(values.get(key, entry["default"]), entry)
	var doc: Dictionary = {
		"vehicle": vehicle,
		"name": display_name,
		"format": FORMAT,
		"values": ordered,
	}
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("Could not write handling file %s (error %d)" % [path, FileAccess.get_open_error()])
		return ""
	file.store_string(JSON.stringify(doc, "\t", false) + "\n")
	file.close()
	return path


## Removes the user's saved copy so the project file applies again.
static func clear_user_copy(vehicle: String) -> void:
	var path: String = user_path(vehicle)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


static func display_name(vehicle: String) -> String:
	var doc: Dictionary = _read_doc(project_path(vehicle))
	return str(doc.get("name", vehicle))


static func _read(path: String) -> Dictionary:
	var doc: Dictionary = _read_doc(path)
	var values: Variant = doc.get("values", {})
	return values if values is Dictionary else {}


static func _read_doc(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var text: String = FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return parsed
	push_warning("Handling file %s is not valid JSON; using defaults." % path)
	return {}


static func _overlay(values: Dictionary, schema: Array, loaded: Dictionary) -> void:
	for entry: Dictionary in schema:
		var key: String = entry["key"]
		if not loaded.has(key):
			continue
		var raw: Variant = loaded[key]
		if entry.get("type", "float") == "array":
			if raw is Array:
				values[key] = _copy(raw)
		elif raw is float or raw is int:
			var v: float = float(raw)
			if entry.has("min"):
				v = clampf(v, float(entry["min"]), float(entry["max"]))
			values[key] = v


static func _tidy(value: Variant, entry: Dictionary) -> Variant:
	if value is Array:
		return value
	var v: float = float(value)
	var step: float = float(entry.get("step", 0.0))
	if step > 0.0:
		v = snappedf(v, step)
	# Whole numbers are written without a trailing ".0" so the file stays readable.
	if is_equal_approx(v, roundf(v)) and absf(v) < 1.0e9:
		return int(roundf(v))
	return v


static func _copy(value: Variant) -> Variant:
	if value is Array:
		return (value as Array).duplicate(true)
	return value
