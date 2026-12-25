extends SceneTree
## Writes each vehicle's handling file from its schema defaults.
##
##   godot --headless --script res://tools/godot/write_handling_defaults.gd
##
## Use it when a vehicle is first added. It refuses to overwrite a file that exists
## unless run with `-- --force`, because that file is where tuning lives.

const Handling := preload("res://src/vehicles/handling.gd")
const VEHICLES: Array = [
	{"schema": preload("res://src/vehicles/car_schema.gd"), "name": "Calder Warden"},
]


func _init() -> void:
	var force: bool = OS.get_cmdline_user_args().has("--force")
	for vehicle: Dictionary in VEHICLES:
		var schema: GDScript = vehicle["schema"]
		var key: String = schema.get("VEHICLE")
		var path: String = Handling.project_path(key)
		if FileAccess.file_exists(path) and not force:
			print("%s exists; left alone." % path)
			continue
		var entries: Array = schema.call(&"entries")
		var written: String = Handling.save_values(key, entries, Handling.defaults(entries), vehicle["name"])
		print("wrote %s" % written)
	quit(0)
