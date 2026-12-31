extends RefCounted
## Every sound in the game is made here from arithmetic when the game starts. Nothing is
## recorded, sampled or downloaded.
##
## Each function returns a short stream: loops for things that carry on (engine, tyres,
## wind, rain) and one-shots for things that happen once (a knock, an indicator tick, a
## gunshot, a footstep).

const RATE := 22050

static var _cache: Dictionary = {}


## One engine loop: the exhaust note of a `cylinders`-cylinder four-stroke at `rpm`.
##
## Each cylinder firing is a short ringing pulse, as a pipe rings when struck. The pulses
## ring at the same pitches whatever the revs; only how often they come changes, which is
## what makes an engine sound like one thing speeding up. Cylinders are not quite equal,
## so the note has some gravel in it.
static func engine_loop(rpm: float, cylinders: int, seed_value: int) -> AudioStreamWAV:
	var key: String = "engine_%d_%d_%d" % [roundi(rpm), cylinders, seed_value]
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var wanted_cycle: float = float(RATE) * 120.0 / rpm
	var cycles: int = clampi(roundi(0.7 * float(RATE) / wanted_cycle), 4, 64)
	var length: int = roundi(wanted_cycle * float(cycles))
	# A whole number of engine cycles fills the loop exactly, so it repeats without a join.
	var cycle: float = float(length) / float(cycles)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(length)
	# How much each cylinder contributes, fixed for the engine.
	var strength: PackedFloat32Array = PackedFloat32Array()
	for c: int in cylinders:
		strength.append(1.0 + rng.randf_range(-0.22, 0.22))
	var pulse: int = mini(roundi(0.034 * float(RATE)), length)
	var two_pi_over_rate: float = TAU / float(RATE)
	for k: int in cycles:
		for c: int in cylinders:
			var start: int = roundi((float(k) + float(c) / float(cylinders)) * cycle)
			var amp: float = strength[c] * (1.0 + rng.randf_range(-0.10, 0.10))
			for i: int in pulse:
				var t: float = float(i)
				var ring: float = sin(t * two_pi_over_rate * 96.0) * exp(-t / (0.0105 * RATE))
				ring += 0.55 * sin(t * two_pi_over_rate * 233.0 + 0.6) * exp(-t / (0.0060 * RATE))
				ring += 0.30 * sin(t * two_pi_over_rate * 610.0 + 1.1) * exp(-t / (0.0032 * RATE))
				ring += 0.14 * sin(t * two_pi_over_rate * 1420.0) * exp(-t / (0.0016 * RATE))
				var at: int = (start + i) % length
				buffer[at] += ring * amp
	# Breath: hiss that swells with each firing, for intake and mechanical noise.
	var breath: PackedFloat32Array = _soften(_noise(length, rng), 0.32)
	var firing: float = TAU * float(cylinders) / cycle
	for i: int in length:
		buffer[i] += breath[i] * (0.10 + 0.10 * (0.5 + 0.5 * sin(float(i) * firing)))
	var stream: AudioStreamWAV = _to_stream(buffer, true, 0.80)
	_cache[key] = stream
	return stream


## Tyres sliding on a dry road: a howl with a hard edge.
static func squeal_loop() -> AudioStreamWAV:
	if _cache.has("squeal"):
		return _cache["squeal"]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 77
	var length: int = RATE
	var noise: PackedFloat32Array = _noise(length, rng)
	var buffer: PackedFloat32Array = _resonate(noise, 1050.0, 0.9975)
	var second: PackedFloat32Array = _resonate(noise, 1720.0, 0.9965)
	var third: PackedFloat32Array = _resonate(noise, 2480.0, 0.995)
	for i: int in length:
		# A slow waver, as the slide catches and lets go.
		var waver: float = 0.78 + 0.22 * sin(float(i) * TAU * 3.0 / float(length)) * sin(float(i) * TAU * 7.0 / float(length))
		buffer[i] = (buffer[i] + 0.6 * second[i] + 0.3 * third[i]) * waver
	var stream: AudioStreamWAV = _to_stream(buffer, true, 0.7)
	_cache["squeal"] = stream
	return stream


## Hiss: tyres on a wet road, or scrubbing rather than howling.
static func hiss_loop() -> AudioStreamWAV:
	if _cache.has("hiss"):
		return _cache["hiss"]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 78
	var length: int = RATE
	var noise: PackedFloat32Array = _noise(length, rng)
	var low: PackedFloat32Array = _soften(noise, 0.18)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(length)
	for i: int in length:
		buffer[i] = noise[i] - low[i]
	var stream: AudioStreamWAV = _to_stream(buffer, true, 0.6)
	_cache["hiss"] = stream
	return stream


## A steady low rumble: tyres rolling, and the air going past.
static func rumble_loop(brightness: float, seed_value: int) -> AudioStreamWAV:
	var key: String = "rumble_%d" % seed_value
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var length: int = RATE * 2
	var buffer: PackedFloat32Array = _soften(_soften(_noise(length, rng), brightness), brightness)
	var stream: AudioStreamWAV = _to_stream(buffer, true, 0.8)
	_cache[key] = stream
	return stream


## Rain on the street: hiss with a patter of single drops.
static func rain_loop() -> AudioStreamWAV:
	if _cache.has("rain"):
		return _cache["rain"]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 91
	var length: int = RATE * 3
	var noise: PackedFloat32Array = _noise(length, rng)
	var low: PackedFloat32Array = _soften(noise, 0.10)
	var mid: PackedFloat32Array = _soften(noise, 0.55)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(length)
	for i: int in length:
		buffer[i] = (mid[i] - low[i]) * 0.5
	for drop: int in 420:
		var start: int = rng.randi_range(0, length - 1)
		var amp: float = rng.randf_range(0.15, 0.6)
		var pitch: float = rng.randf_range(1800.0, 5200.0)
		for i: int in 110:
			var at: int = (start + i) % length
			buffer[at] += amp * sin(float(i) * TAU * pitch / float(RATE)) * exp(-float(i) / 18.0)
	var stream: AudioStreamWAV = _to_stream(buffer, true, 0.6)
	_cache["rain"] = stream
	return stream


## The horn: two notes a little apart, which is what makes a car horn sound like one.
static func horn_loop() -> AudioStreamWAV:
	if _cache.has("horn"):
		return _cache["horn"]
	# Both notes fit a whole number of times, so the loop has no click.
	var length: int = roundi(float(RATE) * 0.25)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(length)
	for i: int in length:
		var t: float = float(i) / float(length)
		var value: float = 0.0
		for note: Array in [[102.0, 1.0], [128.0, 0.85]]:
			var cycles: float = note[0]
			for harmonic: int in range(1, 8):
				value += float(note[1]) / float(harmonic) * sin(t * TAU * cycles * float(harmonic) + float(harmonic) * 0.7)
		buffer[i] = value
	var stream: AudioStreamWAV = _to_stream(buffer, true, 0.55)
	_cache["horn"] = stream
	return stream


## The click of the indicator relay. `high` picks the "tick" of the pair, low the "tock".
static func tick(high: bool) -> AudioStreamWAV:
	var key: String = "tick_high" if high else "tick_low"
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 5 if high else 6
	var length: int = roundi(float(RATE) * 0.05)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(length)
	var pitch: float = 2300.0 if high else 1700.0
	for i: int in length:
		var fade: float = exp(-float(i) / 70.0)
		buffer[i] = (sin(float(i) * TAU * pitch / float(RATE)) * 0.7 + rng.randf_range(-0.5, 0.5)) * fade
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.5)
	_cache[key] = stream
	return stream


## The weapon selector, which is a card of paper: `open` is it sliding up, `point` the
## needle coming to rest on a plate, `take` a soft stamp as the choice is made.
static func card(kind: String) -> AudioStreamWAV:
	var key: String = "card_" + kind
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 700 + kind.hash() % 97
	var seconds: float = {"open": 0.2, "point": 0.06, "take": 0.14}.get(kind, 0.1)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(roundi(float(RATE) * seconds))
	match kind:
		"open":
			_add_scrape(buffer, 0, rng, 0.17, 0.8, 0.42)
			_add_burst(buffer, roundi(float(RATE) * 0.12), rng, 0.25, 0.012, 0.5, 0.6)
		"point":
			_add_burst(buffer, 0, rng, 0.7, 0.004, 0.55, 0.8)
			_add_partials(buffer, 0, [[1450.0, 0.35, 0.006], [2900.0, 0.12, 0.004]], 1.0)
		_:
			_add_thud(buffer, 0, 210.0, 95.0, 0.022, 0.9)
			_add_burst(buffer, 0, rng, 0.45, 0.008, 0.4, 0.5)
	_fade_out(buffer, seconds * 0.4)
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.5)
	_cache[key] = stream
	return stream


## Something hit something: a dull thump, with crunch on top for a hard one.
static func knock(hard: bool) -> AudioStreamWAV:
	var key: String = "knock_hard" if hard else "knock_soft"
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 11 if hard else 12
	var length: int = roundi(float(RATE) * (0.55 if hard else 0.28))
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(length)
	var low: float = 0.0
	for i: int in length:
		var t: float = float(i) / float(RATE)
		# The thump drops in pitch as it dies, like a struck panel.
		var thump: float = sin(TAU * (62.0 * t + 55.0 * (1.0 - exp(-t * 18.0)) / 18.0)) * exp(-t * 16.0)
		low = lerpf(low, rng.randf_range(-1.0, 1.0), 0.35 if hard else 0.12)
		var crunch: float = low * exp(-t * (9.0 if hard else 26.0)) * (1.0 if hard else 0.5)
		buffer[i] = thump + crunch
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.85)
	_cache[key] = stream
	return stream


# --- On foot and weapons -----------------------------------------------------------------

## What makes each weapon's report: how long it lasts, then the crack, the body of the
## blast, the thump underneath and the tail, and the echoes off the street.
const SHOTS: Dictionary = {
	"pistol": {"length": 0.42, "crack": 0.0022, "body": 0.026, "bright": 0.62, "thump": [165.0, 72.0, 0.040, 0.65], "tail": [0.13, 0.15], "echoes": [[0.070, 0.20], [0.128, 0.11]], "drive": 1.5},
	"rifle": {"length": 0.72, "crack": 0.0030, "body": 0.044, "bright": 0.55, "thump": [128.0, 54.0, 0.068, 0.95], "tail": [0.23, 0.22], "echoes": [[0.084, 0.28], [0.171, 0.17], [0.292, 0.09]], "drive": 1.9},
	"shotgun": {"length": 0.92, "crack": 0.0042, "body": 0.068, "bright": 0.40, "thump": [98.0, 40.0, 0.105, 1.25], "tail": [0.30, 0.25], "echoes": [[0.098, 0.30], [0.214, 0.19], [0.352, 0.10]], "drive": 2.2},
}


## The report of a weapon: "pistol", "rifle" or "shotgun". `variant` gives another take of
## the same shot, so a string of them does not sound like one recording played over.
static func shot(kind: String, variant: int = 0) -> AudioStreamWAV:
	var key: String = "shot_%s_%d" % [kind, variant]
	if _cache.has(key):
		return _cache[key]
	var recipe: Dictionary = SHOTS.get(kind, SHOTS["pistol"])
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(key)
	var length: int = roundi(float(recipe["length"]) * float(RATE))
	var dry: PackedFloat32Array = PackedFloat32Array()
	dry.resize(length)
	var crack: float = float(recipe["crack"]) * float(RATE)
	var body: float = float(recipe["body"]) * float(RATE) * rng.randf_range(0.92, 1.08)
	var bright: float = recipe["bright"]
	var thump: Array = recipe["thump"]
	var thump_decay: float = float(thump[2]) * float(RATE)
	var tail: Array = recipe["tail"]
	var tail_decay: float = float(tail[0]) * float(RATE)
	var low: float = 0.0
	var dull: float = 0.0
	var phase: float = 0.0
	var settle: float = 0.03 * float(RATE)
	for i: int in length:
		var t: float = float(i)
		var noise: float = rng.randf_range(-1.0, 1.0)
		# The blast starts bright and loses its top as it dies.
		low = lerpf(low, noise, lerpf(0.07, bright, exp(-t / (body * 1.4))))
		dull = lerpf(dull, noise, 0.09)
		phase += TAU * (float(thump[1]) + (float(thump[0]) - float(thump[1])) * exp(-t / settle)) / float(RATE)
		var value: float = noise * exp(-t / crack)
		value += low * 1.3 * exp(-t / body)
		value += sin(phase) * float(thump[3]) * exp(-t / thump_decay)
		value += dull * float(tail[1]) * exp(-t / tail_decay) * minf(t / (0.01 * float(RATE)), 1.0) * 2.4
		dry[i] = value
	# The street answers: the same shot again, later, quieter and duller.
	var buffer: PackedFloat32Array = dry.duplicate()
	var echo: PackedFloat32Array = _soften_once(dry, 0.22)
	for pair: Array in recipe["echoes"]:
		var delay: int = roundi(float(pair[0]) * float(RATE) * rng.randf_range(0.9, 1.1))
		var gain: float = pair[1]
		for i: int in length - delay:
			buffer[i + delay] += echo[i] * gain * 2.2
	var drive: float = recipe["drive"]
	for i: int in length:
		buffer[i] = tanh(buffer[i] * drive)
	_fade_out(buffer, 0.03)
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.93)
	_cache[key] = stream
	return stream


## The small noises of working a weapon: "dry" (a click on an empty chamber), "mag_out",
## "mag_in", "rack" (the slide or bolt run back and let go), "shell" (one pushed into a
## tube) and "draw" (bringing it out).
static func mechanism(kind: String) -> AudioStreamWAV:
	var key: String = "mechanism_" + kind
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(key)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	var level: float = 0.5
	match kind:
		"dry":
			buffer.resize(roundi(0.09 * float(RATE)))
			_add_partials(buffer, 0, [[2450.0, 1.0, 0.005], [930.0, 0.7, 0.009]], 1.0)
			_add_burst(buffer, 0, rng, 0.6, 0.003, 0.8, 0.0)
			level = 0.42
		"mag_out":
			buffer.resize(roundi(0.24 * float(RATE)))
			_add_partials(buffer, 0, [[1650.0, 0.9, 0.007], [640.0, 0.5, 0.010]], 1.0)
			_add_burst(buffer, 0, rng, 0.5, 0.004, 0.7, 0.0)
			_add_scrape(buffer, roundi(0.03 * float(RATE)), rng, 0.085, 0.35, 0.30)
		"mag_in":
			buffer.resize(roundi(0.27 * float(RATE)))
			_add_scrape(buffer, 0, rng, 0.075, 0.30, 0.28)
			var seat: int = roundi(0.085 * float(RATE))
			_add_partials(buffer, seat, [[1120.0, 1.0, 0.011], [410.0, 0.9, 0.016], [2600.0, 0.4, 0.004]], 1.0)
			_add_burst(buffer, seat, rng, 0.8, 0.005, 0.6, 0.0)
			level = 0.6
		"rack":
			buffer.resize(roundi(0.29 * float(RATE)))
			_add_partials(buffer, 0, [[1850.0, 0.8, 0.006], [760.0, 0.5, 0.010]], 1.0)
			_add_burst(buffer, 0, rng, 0.6, 0.004, 0.7, 0.0)
			_add_scrape(buffer, roundi(0.012 * float(RATE)), rng, 0.070, 0.45, 0.25)
			var home: int = roundi(0.118 * float(RATE))
			_add_partials(buffer, home, [[1340.0, 1.0, 0.010], [520.0, 1.0, 0.016], [3100.0, 0.4, 0.004]], 1.0)
			_add_burst(buffer, home, rng, 1.0, 0.006, 0.6, 0.0)
			level = 0.62
		"shell":
			buffer.resize(roundi(0.19 * float(RATE)))
			_add_scrape(buffer, 0, rng, 0.050, 0.28, 0.30)
			var click: int = roundi(0.062 * float(RATE))
			_add_partials(buffer, click, [[2050.0, 0.9, 0.005], [360.0, 0.9, 0.018]], 1.0)
			_add_burst(buffer, click, rng, 0.6, 0.004, 0.6, 0.0)
		_:
			buffer.resize(roundi(0.20 * float(RATE)))
			_add_scrape(buffer, 0, rng, 0.17, 0.16, 0.9)
			level = 0.22
	_fade_out(buffer, 0.008)
	var stream: AudioStreamWAV = _to_stream(buffer, false, level)
	_cache[key] = stream
	return stream


## A spent case landing: "brass" rings and skips, a shotgun "hull" taps.
static func case_ting(kind: String) -> AudioStreamWAV:
	var key: String = "case_" + kind
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(key)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(roundi(0.34 * float(RATE)))
	var skip: int = roundi(0.105 * float(RATE))
	var again: int = roundi(0.172 * float(RATE))
	if kind == "hull":
		for bounce: Array in [[0, 1.0], [skip, 0.5], [again, 0.25]]:
			_add_partials(buffer, int(bounce[0]), [[880.0, float(bounce[1]), 0.012], [1490.0, 0.6 * float(bounce[1]), 0.008]], 1.0)
			_add_burst(buffer, int(bounce[0]), rng, 0.4 * float(bounce[1]), 0.004, 0.4, 0.0)
	else:
		for bounce: Array in [[0, 1.0, 1.0], [skip, 0.55, 1.07], [again, 0.3, 0.94]]:
			_add_partials(buffer, int(bounce[0]), [[4250.0, float(bounce[1]), 0.040], [6180.0, 0.7 * float(bounce[1]), 0.028], [7900.0, 0.45 * float(bounce[1]), 0.018]], float(bounce[2]))
			_add_burst(buffer, int(bounce[0]), rng, 0.25 * float(bounce[1]), 0.002, 0.9, 1.0)
	_fade_out(buffer, 0.01)
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.32)
	_cache[key] = stream
	return stream


## A shot landing. `kind` is what it hit: "stone" (road, pavement, wall), "metal" (a
## vehicle), "soft" (grass, earth), "wood" (a board), "steel" (a plate, which rings) or
## "gong" (a big hanging plate, which rings lower and longer).
static func impact(kind: String, variant: int = 0) -> AudioStreamWAV:
	var key: String = "impact_%s_%d" % [kind, variant]
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(key)
	var detune: float = rng.randf_range(0.96, 1.04)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	var level: float = 0.6
	match kind:
		"metal":
			buffer.resize(roundi(0.26 * float(RATE)))
			_add_partials(buffer, 0, [[760.0, 1.0, 0.030], [1340.0, 0.8, 0.045], [2150.0, 0.6, 0.032], [3300.0, 0.4, 0.020]], detune)
			_add_thud(buffer, 0, 210.0, 150.0, 0.022, 0.9)
			_add_burst(buffer, 0, rng, 0.9, 0.003, 0.85, 0.5)
		"soft":
			buffer.resize(roundi(0.20 * float(RATE)))
			_add_thud(buffer, 0, 130.0, 78.0, 0.030, 1.0)
			_add_burst(buffer, 0, rng, 1.1, 0.034, 0.10, 0.0)
			level = 0.45
		"wood":
			buffer.resize(roundi(0.17 * float(RATE)))
			_add_partials(buffer, 0, [[420.0, 1.0, 0.022], [780.0, 0.6, 0.016], [1500.0, 0.3, 0.008]], detune)
			_add_burst(buffer, 0, rng, 0.9, 0.005, 0.7, 0.3)
			level = 0.5
		"steel":
			buffer.resize(roundi(0.95 * float(RATE)))
			_add_partials(buffer, 0, [[1180.0, 1.0, 0.42], [1960.0, 0.7, 0.33], [2870.0, 0.5, 0.24], [3650.0, 0.35, 0.18], [5200.0, 0.2, 0.11]], detune)
			_add_burst(buffer, 0, rng, 1.6, 0.003, 0.9, 0.6)
			level = 0.55
		"gong":
			buffer.resize(roundi(1.30 * float(RATE)))
			_add_partials(buffer, 0, [[540.0, 1.0, 0.75], [890.0, 0.75, 0.58], [1310.0, 0.55, 0.42], [1760.0, 0.4, 0.30], [2480.0, 0.25, 0.20]], detune)
			_add_burst(buffer, 0, rng, 1.6, 0.004, 0.8, 0.5)
			level = 0.6
		_:
			# Stone: a sharp crack, a puff of grit, and bits falling after it.
			buffer.resize(roundi(0.27 * float(RATE)))
			_add_burst(buffer, 0, rng, 1.4, 0.006, 0.9, 0.7)
			_add_burst(buffer, 0, rng, 1.0, 0.028, 0.32, 0.8)
			_add_thud(buffer, 0, 190.0, 120.0, 0.014, 0.6)
			for bit: int in 7:
				_add_burst(buffer, roundi(rng.randf_range(0.03, 0.19) * float(RATE)), rng, rng.randf_range(0.08, 0.22), 0.004, 0.8, 0.9)
	_fade_out(buffer, 0.012)
	var stream: AudioStreamWAV = _to_stream(buffer, false, level)
	_cache[key] = stream
	return stream


## A steel plate going over and hitting the ground.
static func plate_fall() -> AudioStreamWAV:
	if _cache.has("plate_fall"):
		return _cache["plate_fall"]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 311
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(roundi(0.66 * float(RATE)))
	for bounce: Array in [[0.0, 1.0], [0.135, 0.45], [0.215, 0.2]]:
		var at: int = roundi(float(bounce[0]) * float(RATE))
		var hard: float = bounce[1]
		_add_partials(buffer, at, [[310.0, hard, 0.20], [520.0, 0.8 * hard, 0.16], [870.0, 0.6 * hard, 0.12], [1400.0, 0.4 * hard, 0.08]], 1.0)
		_add_thud(buffer, at, 120.0, 70.0, 0.030, 1.1 * hard)
		_add_burst(buffer, at, rng, 0.9 * hard, 0.004, 0.7, 0.3)
	_fade_out(buffer, 0.02)
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.6)
	_cache["plate_fall"] = stream
	return stream


## A shot glancing off something hard and singing away.
static func whine(variant: int = 0) -> AudioStreamWAV:
	var key: String = "whine_%d" % variant
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(key)
	var length: int = roundi(0.50 * float(RATE))
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(length)
	var top: float = rng.randf_range(2300.0, 3100.0)
	var fall: float = rng.randf_range(1.8, 2.8)
	var waver: float = rng.randf_range(28.0, 41.0)
	var phase: float = 0.0
	var air: float = 0.0
	for i: int in length:
		var t: float = float(i) / float(RATE)
		var pitch: float = 650.0 + top * exp(-t * fall) + 60.0 * sin(TAU * waver * t)
		phase += TAU * pitch / float(RATE)
		air = lerpf(air, rng.randf_range(-1.0, 1.0), 0.5)
		buffer[i] = (sin(phase) + 0.3 * sin(phase * 2.0) + air * 0.25) * minf(t / 0.004, 1.0) * exp(-t / 0.13)
	_fade_out(buffer, 0.02)
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.3)
	_cache[key] = stream
	return stream


## One footstep. `kind` is "hard" (tarmac, paving), "soft" (grass) or "wet" (the splash
## that goes on top when the ground is wet). A few variants keep a walk from sounding
## like a metronome.
static func step(kind: String, variant: int = 0) -> AudioStreamWAV:
	var key: String = "step_%s_%d" % [kind, variant]
	if _cache.has(key):
		return _cache[key]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash(key)
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(roundi(0.21 * float(RATE)))
	var roll: int = roundi(rng.randf_range(0.055, 0.085) * float(RATE))
	var level: float = 0.34
	match kind:
		"soft":
			_add_thud(buffer, 0, rng.randf_range(105.0, 125.0), 68.0, 0.024, 0.9)
			_add_burst(buffer, 0, rng, 1.0, 0.045, 0.14, 0.3)
			_add_burst(buffer, roll, rng, 0.5, 0.040, 0.20, 0.5)
			level = 0.26
		"wet":
			_add_burst(buffer, 0, rng, 1.0, 0.050, 0.85, 1.0)
			_add_burst(buffer, roll, rng, 0.6, 0.060, 0.7, 1.0)
			level = 0.2
		_:
			# The heel comes down, then the sole rolls onto the ground after it.
			_add_thud(buffer, 0, rng.randf_range(135.0, 165.0), 82.0, 0.016, 0.9)
			_add_burst(buffer, 0, rng, 0.9, rng.randf_range(0.010, 0.016), 0.45, 0.6)
			_add_burst(buffer, roll, rng, 0.45, rng.randf_range(0.022, 0.034), 0.30, 0.7)
	_fade_out(buffer, 0.01)
	var stream: AudioStreamWAV = _to_stream(buffer, false, level)
	_cache[key] = stream
	return stream


## Both feet coming down after a jump or a drop.
static func land() -> AudioStreamWAV:
	if _cache.has("land"):
		return _cache["land"]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 419
	var buffer: PackedFloat32Array = PackedFloat32Array()
	buffer.resize(roundi(0.30 * float(RATE)))
	for foot: Array in [[0.0, 1.0], [0.028, 0.8]]:
		var at: int = roundi(float(foot[0]) * float(RATE))
		_add_thud(buffer, at, 120.0, 62.0, 0.034, 1.2 * float(foot[1]))
		_add_burst(buffer, at, rng, 0.9 * float(foot[1]), 0.030, 0.32, 0.5)
	_fade_out(buffer, 0.015)
	var stream: AudioStreamWAV = _to_stream(buffer, false, 0.5)
	_cache["land"] = stream
	return stream


# --- Internals ---------------------------------------------------------------------------

## Adds the ring of something struck, from sample `start`. Each partial is
## [pitch in Hz, level, seconds to die away].
static func _add_partials(buffer: PackedFloat32Array, start: int, partials: Array, detune: float) -> void:
	for partial: Array in partials:
		var turn: float = TAU * float(partial[0]) * detune / float(RATE)
		var level: float = partial[1]
		var decay: float = float(partial[2]) * float(RATE)
		var count: int = mini(buffer.size() - start, roundi(decay * 7.0))
		for i: int in count:
			buffer[start + i] += level * sin(float(i) * turn) * exp(-float(i) / decay)


## Adds a burst of noise that dies away over `decay` seconds. `brightness` near 1 is a
## hiss and near 0 a dull thud; `thin` (0 to 1) takes the low end back out of it.
static func _add_burst(buffer: PackedFloat32Array, start: int, rng: RandomNumberGenerator, level: float, decay: float, brightness: float, thin: float) -> void:
	var fade: float = decay * float(RATE)
	var count: int = mini(buffer.size() - start, roundi(fade * 7.0))
	var low: float = 0.0
	var lower: float = 0.0
	for i: int in count:
		low = lerpf(low, rng.randf_range(-1.0, 1.0), brightness)
		lower = lerpf(lower, low, 0.08)
		buffer[start + i] += level * (low - lower * thin) * exp(-float(i) / fade)


## Adds a thump whose pitch falls from `from_hz` to `to_hz` as it dies.
static func _add_thud(buffer: PackedFloat32Array, start: int, from_hz: float, to_hz: float, decay: float, level: float) -> void:
	var fade: float = decay * float(RATE)
	var count: int = mini(buffer.size() - start, roundi(fade * 7.0))
	var phase: float = 0.0
	for i: int in count:
		phase += TAU * (to_hz + (from_hz - to_hz) * exp(-float(i) / (fade * 0.6))) / float(RATE)
		buffer[start + i] += level * sin(phase) * exp(-float(i) / fade)


## Adds something sliding on something: noise that swells and dies over `seconds`.
static func _add_scrape(buffer: PackedFloat32Array, start: int, rng: RandomNumberGenerator, seconds: float, level: float, brightness: float) -> void:
	var count: int = mini(buffer.size() - start, roundi(seconds * float(RATE)))
	var low: float = 0.0
	var lower: float = 0.0
	for i: int in count:
		low = lerpf(low, rng.randf_range(-1.0, 1.0), brightness)
		lower = lerpf(lower, low, 0.06)
		buffer[start + i] += level * (low - lower) * sin(PI * float(i) / float(count))


## Brings the last `seconds` of a one-shot down to nothing, so it cannot end on a click.
static func _fade_out(buffer: PackedFloat32Array, seconds: float) -> void:
	var count: int = mini(roundi(seconds * float(RATE)), buffer.size())
	for i: int in count:
		buffer[buffer.size() - 1 - i] *= float(i) / float(count)


## Takes the top off `source` once through, for a sound that is not a loop.
static func _soften_once(source: PackedFloat32Array, amount: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(source.size())
	var value: float = 0.0
	for i: int in source.size():
		value = lerpf(value, source[i], amount)
		out[i] = value
	return out


static func _noise(length: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(length)
	for i: int in length:
		out[i] = rng.randf_range(-1.0, 1.0)
	return out


## Runs `source` through a ringing filter tuned to `pitch`; `ring` near 1 rings longer.
static func _resonate(source: PackedFloat32Array, pitch: float, ring: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(source.size())
	var c1: float = 2.0 * ring * cos(TAU * pitch / float(RATE))
	var c2: float = -ring * ring
	var y1: float = 0.0
	var y2: float = 0.0
	# Twice round, keeping the second lap, so the start of the loop already rings like
	# the end and it repeats without a join.
	for lap: int in 2:
		for i: int in source.size():
			var y: float = source[i] + c1 * y1 + c2 * y2
			y2 = y1
			y1 = y
			out[i] = y
	return out


## Smooths `source` (takes the top off it); `amount` near 0 smooths more. The source is
## treated as a loop: it is run through twice and the second lap kept, so the result
## also repeats without a join.
static func _soften(source: PackedFloat32Array, amount: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(source.size())
	var value: float = 0.0
	for lap: int in 2:
		for i: int in source.size():
			value = lerpf(value, source[i], amount)
			out[i] = value
	return out


static func _to_stream(buffer: PackedFloat32Array, loops: bool, level: float) -> AudioStreamWAV:
	var peak: float = 0.0001
	for value: float in buffer:
		peak = maxf(peak, absf(value))
	var scale: float = level * 32767.0 / peak
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(buffer.size() * 2)
	for i: int in buffer.size():
		bytes.encode_s16(i * 2, clampi(roundi(buffer[i] * scale), -32767, 32767))
	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = false
	stream.data = bytes
	if loops:
		stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
		stream.loop_begin = 0
		stream.loop_end = buffer.size()
	return stream
