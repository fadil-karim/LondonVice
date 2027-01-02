extends Node
## What being on foot sounds like: footsteps on whatever is underfoot, landing from a jump,
## and everything the weapon in hand does. Every sound is generated in `sound_bank.gd`.

const Bank := preload("res://src/audio/sound_bank.gd")

const SHOT_TAKES := 3
const STEP_TAKES := 4

var walker: CharacterBody3D = null
var arsenal: Node = null
var impacts: Node = null

# Each is a few players taken in turn, so one sound does not cut the last one off.
var _steps: Array[AudioStreamPlayer] = []
var _splash: Array[AudioStreamPlayer] = []
var _shots: Array[AudioStreamPlayer] = []
var _handling: Array[AudioStreamPlayer] = []
var _turn: int = 0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _last_step: int = -1


## `landings` is the node that plays sounds out in the world (Impacts); cases use it.
func attach(body: CharacterBody3D, carried: Node, weapon_view: Node, landings: Node) -> void:
	walker = body
	arsenal = carried
	impacts = landings
	_rng.seed = 0x46_41
	_steps = _players(4)
	_splash = _players(3)
	_shots = _players(8)
	_handling = _players(4)
	walker.connect(&"stepped", _on_step)
	walker.connect(&"landed", _on_landed)
	walker.connect(&"jumped", _on_jumped)
	arsenal.connect(&"shot", _on_shot)
	arsenal.connect(&"dry_fired", func(_weapon: RefCounted) -> void: _handle("dry", 0.9))
	arsenal.connect(&"reload_stage", _on_reload_stage)
	arsenal.connect(&"switched", func(weapon: RefCounted) -> void:
		if weapon != null:
			_handle("draw", 0.8))
	if weapon_view != null:
		weapon_view.connect(&"case_landed", _on_case)
	# Made now, so the first shot does not have to wait for its own sound.
	for key: String in ["pistol", "rifle", "shotgun"]:
		for take: int in SHOT_TAKES:
			Bank.shot(key, take)


func _on_step(_foot: int, ground: StringName, strength: float) -> void:
	var kind: String = "soft" if ground == &"grass" else ("wet" if ground == &"shallows" or ground == &"deep" else "hard")
	var take: int = _rng.randi_range(0, STEP_TAKES - 1)
	if take == _last_step:
		take = (take + 1) % STEP_TAKES
	_last_step = take
	_play(_steps, Bank.step(kind, take), lerpf(0.3, 1.0, strength), _rng.randf_range(0.94, 1.07))
	if Game.wetness > 0.05:
		_play(_splash, Bank.step("wet", take), Game.wetness * lerpf(0.4, 1.0, strength), _rng.randf_range(0.9, 1.1))


func _on_landed(drop_speed: float) -> void:
	if drop_speed > 1.2:
		_play(_steps, Bank.land(), clampf(drop_speed / 5.0, 0.25, 1.0), _rng.randf_range(0.95, 1.05))


func _on_jumped() -> void:
	_play(_steps, Bank.step("hard", _rng.randi_range(0, STEP_TAKES - 1)), 0.5, 1.15)


func _on_shot(weapon: RefCounted, _muzzle: Vector3, _direction: Vector3) -> void:
	_play(_shots, Bank.shot(str(weapon.get(&"key")), _rng.randi_range(0, SHOT_TAKES - 1)), 1.0, _rng.randf_range(0.97, 1.03))


func _on_reload_stage(_weapon: RefCounted, stage: StringName) -> void:
	match stage:
		&"mag_out":
			_handle("mag_out", 0.9)
		&"mag_in":
			_handle("mag_in", 1.0)
		&"rack":
			_handle("rack", 1.0)
		&"shell":
			_handle("shell", 0.9)


func _on_case(kind: StringName, at: Vector3) -> void:
	if impacts == null:
		return
	if kind == &"magazine":
		impacts.call(&"sound_at", Bank.mechanism("mag_in"), at, 0.6, 0.78)
	else:
		impacts.call(&"sound_at", Bank.case_ting("hull" if kind == &"hull" else "brass"), at, 0.7, _rng.randf_range(0.92, 1.1))


func _handle(kind: String, loudness: float) -> void:
	_play(_handling, Bank.mechanism(kind), loudness, _rng.randf_range(0.97, 1.04))


func _play(pool: Array[AudioStreamPlayer], stream: AudioStream, loudness: float, pitch: float) -> void:
	_turn += 1
	var player: AudioStreamPlayer = pool[_turn % pool.size()]
	player.stream = stream
	player.volume_linear = clampf(loudness, 0.0, 1.0)
	player.pitch_scale = pitch
	player.play()


func _players(count: int) -> Array[AudioStreamPlayer]:
	var pool: Array[AudioStreamPlayer] = []
	for i: int in count:
		var player: AudioStreamPlayer = AudioStreamPlayer.new()
		add_child(player)
		pool.append(player)
	return pool
