extends RefCounted
## Every sound in the game is made here from arithmetic when the game starts. Nothing is
## recorded, sampled or downloaded.
##
## Each function returns a short stream: loops for things that carry on (engine, tyres,
## wind, rain) and one-shots for things that happen once (a knock, an indicator tick).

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


# --- Internals ---------------------------------------------------------------------------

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
