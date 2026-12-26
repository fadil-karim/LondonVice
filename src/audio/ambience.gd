extends Node
## The sound of the place rather than the vehicle: for now, rain.

const Bank := preload("res://src/audio/sound_bank.gd")

var _rain: AudioStreamPlayer = null
var _level: float = 0.0


func _ready() -> void:
	_rain = AudioStreamPlayer.new()
	_rain.stream = Bank.rain_loop()
	_rain.volume_linear = 0.0
	add_child(_rain)


func _process(delta: float) -> void:
	_level = move_toward(_level, 1.0 if Game.raining else 0.0, delta / 2.5)
	if _level > 0.001 and not _rain.playing:
		_rain.play()
	elif _level <= 0.001 and _rain.playing:
		_rain.stop()
	_rain.volume_linear = _level * 0.45
