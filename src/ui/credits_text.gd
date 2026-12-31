extends RefCounted
## The credits and licence notices shown from the pause menu.
##
## The map credits are required by the licences of the data. The engine notices are
## required by the licences of Godot and of the libraries built into it; the engine hands
## us those texts itself, so they always match the engine the game was built with.

const REPORT := "res://map_data/built/report.json"


static func full_text() -> String:
	var lines: PackedStringArray = PackedStringArray()
	lines.append("LONDONVICE (working title)")
	lines.append("An original game. The vehicles, weapons, makes, badges, shop fronts, signs and police markings in it are invented, and any likeness to real products or organisations is not intended. Street names and building outlines are real.")
	lines.append("")
	lines.append("MAP DATA")
	lines.append("Streets and building outlines: © OpenStreetMap contributors. The data is available under the Open Database Licence (ODbL) 1.0. See openstreetmap.org/copyright. Names of shops and venues were removed when the data was brought in.")
	if _uses_lidar():
		lines.append("Building heights and the lie of the land: Environment Agency LIDAR Composite 2022, 1 m. © Environment Agency copyright and/or database right 2022. All rights reserved. Contains public sector information licensed under the Open Government Licence v3.0.")
	else:
		lines.append("Building heights in this build are estimated from the number of floors recorded in OpenStreetMap. Surveyed heights (Environment Agency LIDAR, Open Government Licence v3.0) will replace them and will be credited here.")
	lines.append("")
	lines.append("CONTROLLERS")
	lines.append("The game names the buttons of the controller in your hands. PlayStation, DualShock and DualSense are trade marks of Sony Interactive Entertainment; Xbox is a trade mark of Microsoft; Nintendo Switch and Joy-Con are trade marks of Nintendo. They are used only to say which controller is plugged in. The game is not made, licensed or endorsed by any of them.")
	lines.append("Which controller is which is told from a table of USB numbers made from the controller list in SDL, © Valve Corporation, offered under the zlib licence. The table is an altered form of that list.")
	lines.append("")
	lines.append("ENGINE")
	lines.append("This game uses Godot Engine, available under the following licence:")
	lines.append("")
	lines.append(Engine.get_license_text())
	lines.append("")
	lines.append("THIRD-PARTY NOTICES")
	lines.append("Godot Engine includes the following components.")
	lines.append("")
	var licences_used: Dictionary = {}
	for component: Dictionary in Engine.get_copyright_info():
		lines.append(str(component.get("name", "")))
		for part: Dictionary in component.get("parts", []):
			for holder: String in part.get("copyright", []):
				lines.append("    © " + holder)
			var licence: String = str(part.get("license", ""))
			lines.append("    Licence: " + licence)
			for token: String in licence.replace(" and ", " ").replace(" or ", " ").replace("(", " ").replace(")", " ").split(" ", false):
				licences_used[token] = true
		lines.append("")
	lines.append("LICENCE TEXTS")
	var texts: Dictionary = Engine.get_license_info()
	var names: Array = texts.keys()
	names.sort()
	for licence_name: String in names:
		if not licences_used.has(licence_name):
			continue
		lines.append("")
		lines.append("---- " + licence_name + " ----")
		lines.append(str(texts[licence_name]))
	return "\n".join(lines)


static func _uses_lidar() -> bool:
	if not FileAccess.file_exists(REPORT):
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(REPORT))
	if not parsed is Dictionary:
		return false
	var heights: Dictionary = (parsed as Dictionary).get("heights", {})
	return int((heights.get("by_source", {}) as Dictionary).get("lidar", 0)) > 0
