extends RefCounted
## Every tunable number of a weapon: where it shows in the handling panel, its range, its
## default and what it does. Each weapon keeps its own values in res://handling/<key>.json.
##
## The three test weapons are our own designs by invented makers. Their numbers start from
## what their class of firearm does in the real world: a 9 mm service pistol, a 7.62 mm
## rifle and a semi-automatic 12-bore.

const PISTOL := "pistol"
const RIFLE := "rifle"
const SHOTGUN := "shotgun"
const KEYS: Array[String] = [PISTOL, RIFLE, SHOTGUN]

## What each one is called. Invented makers, invented models.
const TITLES: Dictionary = {
	PISTOL: "Arlberg P9",
	RIFLE: "Volkhov 762",
	SHOTGUN: "Corvara S12",
}

## A line for the panel saying what kind of thing it is.
const KINDS: Dictionary = {
	PISTOL: "9 mm pistol, 17 rounds",
	RIFLE: "7.62 mm rifle, 30 rounds",
	SHOTGUN: "12-bore semi-automatic, 7 shells",
}

## Starting values, in the order pistol, rifle, shotgun.
const DEFAULTS: Dictionary = {
	"rounds_per_minute": [420.0, 600.0, 240.0],
	"automatic": [0.0, 1.0, 0.0],
	"muzzle_velocity": [375.0, 715.0, 400.0],
	"bullet_mass": [8.0, 7.9, 3.5],
	"pellets": [1.0, 1.0, 9.0],
	"speed_kept": [0.84, 0.86, 0.46],
	"zero_range": [25.0, 100.0, 25.0],
	"reach": [400.0, 1200.0, 160.0],
	"magazine": [17.0, 30.0, 7.0],
	"plus_one": [1.0, 1.0, 1.0],
	"shell_by_shell": [0.0, 0.0, 1.0],
	"reload_time": [1.75, 2.6, 0.52],
	"reload_empty_extra": [0.35, 0.6, 0.45],
	"draw_time": [0.35, 0.55, 0.55],
	"raise_time": [0.16, 0.22, 0.22],
	"spread_aimed": [0.20, 0.14, 0.30],
	"spread_hip": [1.6, 2.4, 2.0],
	"spread_moving": [1.0, 1.6, 1.2],
	"pellet_spread": [0.0, 0.0, 1.5],
	"bloom": [0.35, 0.28, 0.6],
	"bloom_max": [2.2, 3.2, 2.0],
	"bloom_recovery": [7.0, 5.0, 6.0],
	"kick_up": [1.1, 0.34, 3.2],
	"kick_side": [0.35, 0.22, 0.8],
	"kick_recovery": [9.0, 8.0, 10.0],
	"kick_settles": [0.85, 0.7, 0.9],
	"shake": [0.22, 0.18, 0.5],
}


static func entries(key: String) -> Array:
	var i: int = maxi(KEYS.find(key), 0)
	return [
		# --- Fire ---------------------------------------------------------------
		_f(i, "rounds_per_minute", "Fire", "Rate of fire", "/min", 30.0, 1200.0, 5.0,
			"How many rounds a minute it can fire. For a weapon that fires once per pull this is the fastest it can be worked."),
		_b(i, "automatic", "Fire", "Fires while the trigger is held",
			"On: it keeps firing until the trigger is let go. Off: one round for each pull."),
		_f(i, "muzzle_velocity", "Fire", "Muzzle velocity", "m/s", 100.0, 1200.0, 5.0,
			"Speed of the round as it leaves the barrel. Sets time of flight, drop and how hard it hits."),
		_f(i, "bullet_mass", "Fire", "Weight of each projectile", "g", 0.5, 40.0, 0.1,
			"Weight of one bullet, or of one pellet for a shotgun. With the speed it sets the energy of a hit."),
		_f(i, "pellets", "Fire", "Projectiles per round", "", 1.0, 16.0, 1.0,
			"One for a bullet. A shotgun shell throws several pellets at once."),
		_f(i, "speed_kept", "Fire", "Speed left at 100 m", "share", 0.15, 1.0, 0.01,
			"Share of its speed a projectile still has after 100 metres. Round pellets shed speed far sooner than a bullet."),
		_f(i, "zero_range", "Fire", "Sighted in at", "m", 5.0, 300.0, 5.0,
			"The range at which a shot lands exactly on the aiming mark. Nearer it lands a touch high, further it drops."),
		_f(i, "reach", "Fire", "Furthest a shot flies", "m", 30.0, 2000.0, 10.0,
			"Beyond this the shot is forgotten."),

		# --- Magazine -----------------------------------------------------------
		_f(i, "magazine", "Magazine", "Rounds in the magazine", "", 1.0, 100.0, 1.0,
			"How many rounds the magazine or tube holds."),
		_b(i, "plus_one", "Magazine", "One more in the chamber",
			"On: reloading before it runs dry leaves a round in the chamber as well as a full magazine."),
		_b(i, "shell_by_shell", "Magazine", "Loaded one round at a time",
			"On: each round is pushed in by hand, and loading can be broken off to fire. Off: the whole magazine is swapped."),
		_f(i, "reload_time", "Magazine", "Time to reload", "s", 0.2, 6.0, 0.01,
			"Time to swap the magazine, or to push in one shell for a weapon loaded round by round."),
		_f(i, "reload_empty_extra", "Magazine", "Extra time from empty", "s", 0.0, 2.0, 0.01,
			"Added when it has run dry and the first round has to be chambered by hand."),
		_f(i, "draw_time", "Magazine", "Time to draw", "s", 0.1, 2.0, 0.01,
			"Time to bring it out when changing weapon."),
		_f(i, "raise_time", "Magazine", "Time to bring it up", "s", 0.05, 1.0, 0.01,
			"Time from carrying it to having it on aim. The first shot waits for this."),

		# --- Accuracy -----------------------------------------------------------
		_f(i, "spread_aimed", "Accuracy", "Spread, aimed", "deg", 0.0, 4.0, 0.01,
			"Width of the cone the shots fall in when aiming and standing still. One degree is 44 cm across at 25 metres."),
		_f(i, "spread_hip", "Accuracy", "Spread, not aimed", "deg", 0.0, 10.0, 0.05,
			"Width of the cone when firing without aiming."),
		_f(i, "spread_moving", "Accuracy", "Added while moving", "deg", 0.0, 8.0, 0.05,
			"Extra spread at a full jog. Less is added at lower speeds."),
		_f(i, "pellet_spread", "Accuracy", "Width of the pattern", "deg", 0.0, 12.0, 0.05,
			"For a shotgun: the cone the pellets of one shell open out into. 1.5 degrees is about 40 cm across at 15 metres."),
		_f(i, "bloom", "Accuracy", "Added by each shot", "deg", 0.0, 3.0, 0.01,
			"Extra spread added by every shot fired, until it has had time to settle."),
		_f(i, "bloom_max", "Accuracy", "Most that shots can add", "deg", 0.0, 10.0, 0.05,
			"Limit on the spread that firing quickly can build up."),
		_f(i, "bloom_recovery", "Accuracy", "Settling", "deg/s", 0.5, 40.0, 0.5,
			"How fast the spread added by firing goes away again."),

		# --- Recoil -------------------------------------------------------------
		_f(i, "kick_up", "Recoil", "Kick upwards", "deg", 0.0, 10.0, 0.05,
			"How far each shot throws the aim upwards."),
		_f(i, "kick_side", "Recoil", "Kick sideways", "deg", 0.0, 5.0, 0.05,
			"The most each shot can throw the aim to either side."),
		_f(i, "kick_recovery", "Recoil", "Coming back down", "deg/s", 1.0, 60.0, 0.5,
			"How fast the aim settles back after firing."),
		_f(i, "kick_settles", "Recoil", "Share that comes back", "share", 0.0, 1.0, 0.01,
			"Share of the kick that settles back by itself. The rest has to be pulled down by hand."),
		_f(i, "shake", "Recoil", "Shake of the picture", "", 0.0, 1.0, 0.01,
			"How hard each shot shakes the camera."),
	]


static func title(key: String) -> String:
	return str(TITLES.get(key, key))


static func _f(i: int, key: String, group: String, label: String, unit: String, lo: float, hi: float, step: float, tip: String) -> Dictionary:
	return {"key": key, "group": group, "label": label, "unit": unit, "min": lo, "max": hi, "step": step, "default": float((DEFAULTS[key] as Array)[i]), "tip": tip, "type": "float"}


static func _b(i: int, key: String, group: String, label: String, tip: String) -> Dictionary:
	return {"key": key, "group": group, "label": label, "unit": "", "min": 0.0, "max": 1.0, "step": 1.0, "default": float((DEFAULTS[key] as Array)[i]), "tip": tip, "type": "bool"}
