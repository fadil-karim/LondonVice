extends Node
## Session state shared across scenes: the weather, the hour, and what each kind of
## ground does to grip.

signal wetness_changed(value: float)
signal hour_changed(value: float)

## How wet the roads are: 0 dry, 1 soaked.
var wetness: float = 0.0: set = set_wetness
## Hour of the day, 0 to 24.
var hour: float = 15.0: set = set_hour

## Grip of each kind of ground when dry, relative to dry tarmac, and how much of a
## vehicle's wet-weather loss applies to it (grass loses more than tarmac does).
const SURFACES: Dictionary = {
	&"road": {"dry": 1.0, "wet_share": 1.0},
	&"pavement": {"dry": 0.96, "wet_share": 1.1},
	&"paving": {"dry": 0.96, "wet_share": 1.1},
	&"grass": {"dry": 0.62, "wet_share": 1.5},
	&"building": {"dry": 0.9, "wet_share": 1.0},
}


func set_wetness(value: float) -> void:
	wetness = clampf(value, 0.0, 1.0)
	RenderingServer.global_shader_parameter_set(&"wetness", wetness)
	wetness_changed.emit(wetness)


func set_hour(value: float) -> void:
	hour = fposmod(value, 24.0)
	hour_changed.emit(hour)


## Grip multiplier for a tyre on `surface`. `wet_grip` is the share of dry grip that the
## tyre keeps on a soaked road, from the vehicle's handling file.
func surface_grip(surface: StringName, wet_grip: float) -> float:
	var entry: Dictionary = SURFACES.get(surface, SURFACES[&"road"])
	var loss: float = clampf((1.0 - wet_grip) * float(entry["wet_share"]), 0.0, 0.9)
	return float(entry["dry"]) * (1.0 - loss * wetness)
