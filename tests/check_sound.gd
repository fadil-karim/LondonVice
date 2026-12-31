extends Node
## Nobody can listen to the game on a machine with no speakers, so the generated sounds are
## checked by their numbers: none is silent, none clips, and every loop joins up cleanly
## (no click where the end meets the start).
##
##   godot --headless --path . res://tests/check_sound.tscn

const Bank := preload("res://src/audio/sound_bank.gd")


func _ready() -> void:
	var sounds: Array = [
		["engine at 850 rpm", Bank.engine_loop(850.0, 6, 40)],
		["engine at 1900 rpm", Bank.engine_loop(1900.0, 6, 41)],
		["engine at 3400 rpm", Bank.engine_loop(3400.0, 6, 42)],
		["engine at 5200 rpm", Bank.engine_loop(5200.0, 6, 43)],
		["engine at 7000 rpm", Bank.engine_loop(7000.0, 6, 44)],
		["tyre squeal", Bank.squeal_loop()],
		["tyre hiss", Bank.hiss_loop()],
		["road roll", Bank.rumble_loop(0.045, 1)],
		["wind", Bank.rumble_loop(0.16, 2)],
		["rain", Bank.rain_loop()],
		["horn", Bank.horn_loop()],
		["indicator tick", Bank.tick(true)],
		["indicator tock", Bank.tick(false)],
		["knock", Bank.knock(false)],
		["hard knock", Bank.knock(true)],
		["plate going over", Bank.plate_fall()],
		["landing", Bank.land()],
	]
	for kind: String in ["pistol", "rifle", "shotgun"]:
		for variant: int in 2:
			sounds.append(["%s shot %d" % [kind, variant + 1], Bank.shot(kind, variant)])
	for kind: String in ["dry", "mag_out", "mag_in", "rack", "shell", "draw"]:
		sounds.append(["weapon: %s" % kind, Bank.mechanism(kind)])
	for kind: String in ["brass", "hull"]:
		sounds.append(["case: %s" % kind, Bank.case_ting(kind)])
	for kind: String in ["stone", "metal", "soft", "wood", "steel", "gong"]:
		for variant: int in 2:
			sounds.append(["hit on %s %d" % [kind, variant + 1], Bank.impact(kind, variant)])
	for variant: int in 2:
		sounds.append(["ricochet %d" % (variant + 1), Bank.whine(variant)])
	for kind: String in ["hard", "soft", "wet"]:
		for variant: int in 4:
			sounds.append(["step, %s %d" % [kind, variant + 1], Bank.step(kind, variant)])
	for kind: String in ["open", "point", "take"]:
		sounds.append(["selector: %s" % kind, Bank.card(kind)])
	var failures: int = 0
	print("%-22s %7s %7s %7s %11s  %s" % ["sound", "secs", "peak", "level", "seam", "verdict"])
	for entry: Array in sounds:
		var stream: AudioStreamWAV = entry[1]
		var bytes: PackedByteArray = stream.data
		var count: int = bytes.size() / 2
		var peak: float = 0.0
		var energy: float = 0.0
		var step_energy: float = 0.0
		var biggest_step: float = 0.0
		var previous: float = 0.0
		for i: int in count:
			var sample: float = float(bytes.decode_s16(i * 2)) / 32768.0
			peak = maxf(peak, absf(sample))
			energy += sample * sample
			if i > 0:
				step_energy += (sample - previous) * (sample - previous)
				biggest_step = maxf(biggest_step, absf(sample - previous))
			previous = sample
		var level: float = sqrt(energy / float(maxi(count, 1)))
		var typical_step: float = sqrt(step_energy / float(maxi(count - 1, 1)))
		var loops: bool = stream.loop_mode != AudioStreamWAV.LOOP_DISABLED
		# The jump from the last sample back to the first. A click is a jump the sound does
		# not make anywhere else: bigger than the sharpest edge inside the loop, and well
		# above the usual jump between neighbours.
		var first: float = float(bytes.decode_s16(0)) / 32768.0
		var jump: float = absf(first - previous)
		var seam: float = jump / maxf(typical_step, 0.000001)
		var against_sharpest: float = jump / maxf(biggest_step, 0.000001)
		var problems: PackedStringArray = PackedStringArray()
		if level < 0.01:
			problems.append("too quiet")
		# A one-shot must die away by itself: one that stops dead clicks.
		if not loops and absf(previous) > 0.02:
			problems.append("ends with a click")
		if peak >= 0.999:
			problems.append("clips")
		if loops and seam > 6.0 and against_sharpest > 1.05:
			problems.append("clicks at the loop")
		if not problems.is_empty():
			failures += 1
		print("%-22s %7.2f %7.3f %7.3f %11s  %s" % [entry[0], float(count) / float(stream.mix_rate), peak, level, ("%.1fx/%.2f" % [seam, against_sharpest]) if loops else "-", "ok" if problems.is_empty() else ", ".join(problems)])
	print("\nSOUNDS OK" if failures == 0 else "\n%d SOUNDS FAILED" % failures)
	get_tree().quit(0 if failures == 0 else 1)
