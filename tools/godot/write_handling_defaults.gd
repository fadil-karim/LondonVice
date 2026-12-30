extends SceneTree
## Writes handling files (the vehicles, moving on foot, each weapon) from their schema
## defaults.
##
##   godot --headless --script res://tools/godot/write_handling_defaults.gd
##
## Use it when something is first added. It leaves a file that exists alone, because that
## file is where tuning lives. To write one again from its defaults, name it:
## `-- --force rifle` (several names may follow --force).

const Handling := preload("res://src/vehicles/handling.gd")
const WeaponSchema := preload("res://src/weapons/weapon_schema.gd")
const VEHICLES: Array = [
	{"schema": preload("res://src/vehicles/car_schema.gd"), "name": "Calder Warden"},
	{"schema": preload("res://src/foot/foot_schema.gd"), "name": "On foot"},
]


func _init() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var forced: PackedStringArray = args.slice(args.find("--force") + 1) if args.has("--force") else PackedStringArray()
	for vehicle: Dictionary in VEHICLES:
		var schema: GDScript = vehicle["schema"]
		_write(schema.get("VEHICLE"), schema.call(&"entries"), vehicle["name"], forced)
	for key: String in WeaponSchema.KEYS:
		_write(key, WeaponSchema.entries(key), WeaponSchema.title(key), forced)
	quit(0)


func _write(key: String, entries: Array, title: String, forced: PackedStringArray) -> void:
	var path: String = Handling.project_path(key)
	if FileAccess.file_exists(path) and not forced.has(key):
		print("%s exists; left alone." % path)
		return
	print("wrote %s" % Handling.save_values(key, entries, Handling.defaults(entries), title))
