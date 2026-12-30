extends Node
## Runs every measured test (the car, moving on foot, the weapons, the drawn figure) and
## checks the numbers against the targets.
##
##   godot --headless --fixed-fps 120 res://tests/run_tests.tscn
##
## Add `-- car` (or `foot`, `weapons`, `figure`) to run one of them. Exits 0 when every target is met, 1 otherwise, and
## writes the numbers to res://out/handling_report.json.

const Track := preload("res://src/world/test_track.gd")
const SUITES: Array = [
	preload("res://tests/car_suite.gd"),
	preload("res://tests/foot_suite.gd"),
	preload("res://tests/weapons_suite.gd"),
	preload("res://tests/figure_suite.gd"),
]
const TARGETS_PATH := "res://tests/handling_targets.json"
const REPORT_PATH := "res://out/handling_report.json"


func _ready() -> void:
	add_child(Track.new())
	_run.call_deferred()


func _run() -> void:
	var only: PackedStringArray = OS.get_cmdline_user_args()
	var targets: Dictionary = _load_targets()
	var report: Dictionary = {}
	var failures: int = 0
	for script: GDScript in SUITES:
		var suite: RefCounted = script.new()
		var suite_name: String = suite.call(&"name")
		if not only.is_empty() and not only.has(suite_name):
			continue
		var started: int = Time.get_ticks_msec()
		var results: Dictionary = await suite.call(&"run", self)
		report[suite_name] = results
		failures += _print_results(suite_name, results, targets.get(suite_name, {}), Time.get_ticks_msec() - started)
	Game.wetness = 0.0
	var file: FileAccess = FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "\t") + "\n")
		file.close()
	print("")
	print("ALL TARGETS MET" if failures == 0 else "%d TARGET(S) MISSED" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _load_targets() -> Dictionary:
	if not FileAccess.file_exists(TARGETS_PATH):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(TARGETS_PATH))
	return parsed if parsed is Dictionary else {}


func _print_results(suite_name: String, results: Dictionary, targets: Dictionary, took_ms: int) -> int:
	var failures: int = 0
	print("")
	print("== %s  (%.1f s to run) ==" % [suite_name, took_ms / 1000.0])
	var keys: Array = results.keys()
	for key: String in keys:
		var value: float = float(results[key])
		var line: String = "  %-28s %9.3f" % [key, value]
		if targets.has(key):
			var entry: Dictionary = targets[key]
			var lo: float = float(entry.get("min", -INF))
			var hi: float = float(entry.get("max", INF))
			var ok: bool = value >= lo and value <= hi
			line += "   %s  [%s .. %s]  %s" % ["ok  " if ok else "MISS", _fmt(lo), _fmt(hi), str(entry.get("why", ""))]
			if not ok:
				failures += 1
		print(line)
	for key: String in targets.keys():
		if not results.has(key):
			print("  %-28s   (no result)  MISS" % key)
			failures += 1
	return failures


func _fmt(value: float) -> String:
	if is_inf(value):
		return "-" if value < 0.0 else "+"
	return str(snappedf(value, 0.001))
