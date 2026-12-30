extends Node
## What the car sounds like: engine, tyres, wind, horn, indicator and knocks.
##
## It listens to nothing but the car's own readouts, so whatever the handling panel
## changes is heard straight away: more revs, more slide, more noise.

const Bank := preload("res://src/audio/sound_bank.gd")

const MPH := 2.23694
const CYLINDERS := 6
## The revs each engine loop was made at. Between two of them, both play, blended.
const ENGINE_RPMS: Array[float] = [850.0, 1900.0, 3400.0, 5200.0, 7000.0]

var car: RigidBody3D = null

var _engine: Array[AudioStreamPlayer] = []
var _squeal: AudioStreamPlayer = null
var _hiss: AudioStreamPlayer = null
var _roll: AudioStreamPlayer = null
var _wind: AudioStreamPlayer = null
var _horn: AudioStreamPlayer = null
var _tick: AudioStreamPlayer = null
var _knock: AudioStreamPlayer = null
var _thump: AudioStreamPlayer = null
var _tone: AudioEffectLowPassFilter = null
var _slide: float = 0.0
var _load: float = 0.0
var _running: float = 1.0
var _was_lit: bool = false
var _was_grounded: int = 4
var _last_compression: PackedFloat32Array = PackedFloat32Array()


func attach(vehicle: RigidBody3D) -> void:
	car = vehicle
	_make_buses()
	for i: int in ENGINE_RPMS.size():
		_engine.append(_player(Bank.engine_loop(ENGINE_RPMS[i], CYLINDERS, 40 + i), &"Engine", true))
	_squeal = _player(Bank.squeal_loop(), &"Tyres", true)
	_hiss = _player(Bank.hiss_loop(), &"Tyres", true)
	_roll = _player(Bank.rumble_loop(0.045, 1), &"Tyres", true)
	_wind = _player(Bank.rumble_loop(0.16, 2), &"Tyres", true)
	_horn = _player(Bank.horn_loop(), &"Master", false)
	_tick = _player(Bank.tick(true), &"Master", false)
	_knock = _player(Bank.knock(true), &"Master", false)
	_knock.max_polyphony = 3
	_thump = _player(Bank.knock(false), &"Master", false)
	_thump.max_polyphony = 3
	car.connect(&"impact", _on_impact)


func _process(delta: float) -> void:
	if car == null or not is_instance_valid(car):
		return
	var rpm: float = float(car.get(&"engine_rpm"))
	var throttle: float = float(car.get(&"throttle_applied"))
	var speed: float = absf(float(car.get(&"forward_speed")))

	# Engine: the two loops either side of the current revs, each sped up or slowed
	# to match. Load (how hard it is working) makes it louder and brighter.
	_load = lerpf(_load, throttle, 1.0 - exp(-10.0 * delta))
	var health: float = float(car.get(&"engine_health"))
	# Left parked with nobody in it, the engine is switched off; it comes back when they return.
	var parked: bool = bool(car.get(&"parked"))
	_running = move_toward(_running, 0.0 if parked else 1.0, delta / (0.5 if parked else 0.35))
	var level: float = lerpf(0.32, 1.0, _load) * _running
	for i: int in _engine.size():
		var here: float = ENGINE_RPMS[i]
		var below: float = ENGINE_RPMS[i - 1] if i > 0 else here
		var above: float = ENGINE_RPMS[i + 1] if i < ENGINE_RPMS.size() - 1 else here
		var share: float = 0.0
		if rpm <= here:
			share = 1.0 if i == 0 else clampf((rpm - below) / (here - below), 0.0, 1.0)
		else:
			share = 1.0 if i == ENGINE_RPMS.size() - 1 else clampf((above - rpm) / (above - here), 0.0, 1.0)
		var player: AudioStreamPlayer = _engine[i]
		player.volume_linear = sqrt(share) * level
		player.pitch_scale = clampf(rpm / here, 0.4, 2.2)
	# A tired engine sounds duller.
	_tone.cutoff_hz = lerpf(900.0, 7000.0, pow(_load, 0.8)) * lerpf(0.6, 1.0, health)

	# Tyres: how far past their grip the hardest-worked tyres are.
	var slide: float = 0.0
	var grounded: int = 0
	var wheels: Array = car.get(&"wheels")
	if _last_compression.size() != wheels.size():
		_last_compression.resize(wheels.size())
	var hardest_hit: float = 0.0
	for i: int in wheels.size():
		var wheel: RefCounted = wheels[i]
		if bool(wheel.get(&"in_contact")):
			grounded += 1
			slide = maxf(slide, float(wheel.get(&"slip_total")))
		var compression: float = float(wheel.get(&"compression"))
		hardest_hit = maxf(hardest_hit, (compression - _last_compression[i]) / maxf(delta, 0.001))
		_last_compression[i] = compression
	var slipping: float = clampf((slide - 0.9) / 1.2, 0.0, 1.0) * clampf(speed / 4.0, 0.0, 1.0)
	_slide = lerpf(_slide, slipping, 1.0 - exp(-(14.0 if slipping > _slide else 6.0) * delta))
	var wet: float = Game.wetness
	_squeal.volume_linear = _slide * (1.0 - wet * 0.85) * 0.55
	_squeal.pitch_scale = lerpf(0.82, 1.08, clampf(speed / 30.0, 0.0, 1.0))
	_hiss.volume_linear = _slide * lerpf(0.18, 0.55, wet) + wet * clampf(speed / 30.0, 0.0, 1.0) * 0.22
	_roll.volume_linear = clampf(speed / 32.0, 0.0, 1.0) * 0.55 * (1.0 if grounded > 0 else 0.0)
	_roll.pitch_scale = lerpf(0.7, 1.5, clampf(speed / 45.0, 0.0, 1.0))
	_wind.volume_linear = pow(clampf(speed / 50.0, 0.0, 1.0), 2.0) * 0.6
	_wind.pitch_scale = lerpf(0.8, 1.4, clampf(speed / 60.0, 0.0, 1.0))

	# A wheel coming down hard, off a kerb or after a jump.
	if hardest_hit > 2.6 or (grounded > _was_grounded and _was_grounded == 0):
		_thump.volume_linear = clampf(hardest_hit / 6.0, 0.25, 1.0)
		_thump.pitch_scale = randf_range(0.85, 1.1)
		_thump.play()
	_was_grounded = grounded

	# Horn while the button is held.
	var horn: bool = bool((car.get(&"controls") as RefCounted).get(&"horn"))
	if horn and not _horn.playing:
		_horn.play()
	elif not horn and _horn.playing:
		_horn.stop()

	# Indicator: tick as the lamp comes on, tock as it goes off.
	var visual: Node = car.get_node_or_null(^"Visual")
	if visual != null and visual.has_method(&"indicator_lit"):
		var lit: bool = visual.call(&"indicator_lit") and int(car.get(&"indicator")) != 0
		if lit != _was_lit:
			_tick.stream = Bank.tick(lit)
			_tick.volume_linear = 0.35
			_tick.play()
		_was_lit = lit


func _on_impact(strength: float, _where: Vector3) -> void:
	var hard: bool = strength > 0.45
	var player: AudioStreamPlayer = _knock if hard else _thump
	player.volume_linear = clampf(0.25 + strength * 0.8, 0.0, 1.0)
	player.pitch_scale = randf_range(0.85, 1.15)
	player.play()


func _player(stream: AudioStream, bus: StringName, start: bool) -> AudioStreamPlayer:
	var player: AudioStreamPlayer = AudioStreamPlayer.new()
	player.stream = stream
	player.bus = bus
	player.volume_linear = 0.0 if start else 1.0
	add_child(player)
	if start:
		player.play()
	return player


## The engine gets a bus of its own so that one filter can open and close its tone.
func _make_buses() -> void:
	for bus_name: String in ["Engine", "Tyres", "World"]:
		if AudioServer.get_bus_index(bus_name) < 0:
			AudioServer.add_bus()
			var index: int = AudioServer.get_bus_count() - 1
			AudioServer.set_bus_name(index, bus_name)
			AudioServer.set_bus_send(index, &"Master")
	var engine_bus: int = AudioServer.get_bus_index(&"Engine")
	AudioServer.set_bus_volume_linear(engine_bus, 0.8)
	if AudioServer.get_bus_effect_count(engine_bus) == 0:
		_tone = AudioEffectLowPassFilter.new()
		_tone.cutoff_hz = 1200.0
		_tone.resonance = 0.6
		AudioServer.add_bus_effect(engine_bus, _tone)
	else:
		_tone = AudioServer.get_bus_effect(engine_bus, 0)
