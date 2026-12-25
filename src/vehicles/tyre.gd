extends RefCounted
## Tyre force curves shared by every wheeled vehicle.
##
## Slip is normalised so that 1.0 is the slip at which the tyre makes its best grip.
## Below 1.0 the force rises along `rise`; beyond it grip fades along `falloff` towards
## the sliding level. Keeping both gentle is what lets a slide be caught.


## Force as a share of peak for normalised slip 0..1.
## `shape` is the slope at zero slip: 1.5 is soft and progressive, 3.0 builds force early
## and then holds a long flat top before the peak.
static func rise(slip: float, shape: float) -> float:
	var s: float = clampf(slip, 0.0, 1.0)
	return s * (shape + s * ((3.0 - 2.0 * shape) + s * (shape - 2.0)))


## Grip multiplier once the tyre is past its peak (normalised slip above 1).
## `slide_grip` is the share of peak grip left in a full slide; `onset` is how many
## multiples of peak slip it takes to get most of the way there.
static func falloff(slip: float, slide_grip: float, onset: float) -> float:
	if slip <= 1.0:
		return 1.0
	return 1.0 - (1.0 - slide_grip) * (1.0 - exp(-(slip - 1.0) / maxf(onset, 0.05)))


## Friction falls a little as a tyre is loaded harder. Returns the multiplier for a tyre
## carrying `load` when it is rated around `nominal_load`.
static func load_factor(load: float, nominal_load: float, sensitivity: float) -> float:
	if nominal_load <= 0.0:
		return 1.0
	return clampf(1.0 - sensitivity * (load / nominal_load - 1.0), 0.6, 1.0 + sensitivity)
