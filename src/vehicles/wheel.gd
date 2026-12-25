extends RefCounted
## One wheel of a car or motorbike: where it sits, what it is doing, what the road is
## doing to it. The vehicle owns the maths; this holds the state between ticks.

# --- Fixed layout -------------------------------------------------------------------

## Hub position at rest in the vehicle's local space (origin on the ground).
var rest_local: Vector3 = Vector3.ZERO
## -1 for a left wheel, +1 for a right wheel, 0 on a motorbike.
var side: float = 0.0
## 0 front axle, 1 rear axle.
var axle: int = 0
var radius: float = 0.34
var steered: bool = false
var driven: bool = false
var has_handbrake: bool = false
## Spin inertia of the wheel and tyre alone, kg m^2.
var inertia: float = 1.4
## Load this wheel carries with the vehicle standing level, N.
var static_load: float = 4000.0

# --- Suspension ---------------------------------------------------------------------

## Travel from rest in metres: positive is compressed, negative is hanging.
var compression: float = 0.0
var compression_prev: float = 0.0
var in_contact: bool = false
## Seconds since the wheel last touched the ground.
var air_time: float = 0.0
## Force pressing the tyre into the road this tick, N.
var load: float = 0.0
## Road normal and the point under the tyre, in world space.
var normal: Vector3 = Vector3.UP
var contact_point: Vector3 = Vector3.ZERO
var surface: StringName = &"road"
## Grip multiplier of whatever the tyre is standing on (1.0 is dry tarmac).
var surface_grip: float = 1.0

# --- Rolling ------------------------------------------------------------------------

## Spin speed in rad/s; positive rolls the vehicle forward.
var spin: float = 0.0
## Accumulated spin angle for the visual wheel, radians.
var spin_angle: float = 0.0
## Steering angle of this wheel in radians; positive turns right.
var steer_angle: float = 0.0
## Tread stretch between the road and the rim, metres: x along the wheel, y across it.
var stretch: Vector2 = Vector2.ZERO
## Tyre forces on the vehicle this tick, N: along the wheel and across it.
var force_long: float = 0.0
var force_side: float = 0.0
## Slip figures for readouts and sound: ratio along the wheel, angle across it (radians),
## and the two combined in units of "slip at peak grip".
var slip_ratio: float = 0.0
var slip_angle: float = 0.0
var slip_total: float = 0.0
## Torque currently sent to this wheel by the engine and brakes, N m.
var drive_torque: float = 0.0
var brake_torque: float = 0.0
## Share of brake torque the anti-lock system is letting through, 0..1.
var abs_release: float = 1.0
## Drag from the engine on a driven wheel with the throttle closed, N m.
var engine_drag: float = 0.0
## Spin inertia including the share of the engine turning with this wheel, kg m^2.
var spin_inertia: float = 1.4
## Rolling direction and the direction to the wheel's right, along the road, world space.
var roll_dir: Vector3 = Vector3.FORWARD
var side_dir: Vector3 = Vector3.RIGHT

# --- Wear ---------------------------------------------------------------------------

## Knocked-out alignment in radians; positive toes the wheel to the right.
var toe_offset: float = 0.0

# --- Visual -------------------------------------------------------------------------

var visual: Node3D = null


func reset_motion() -> void:
	compression = 0.0
	compression_prev = 0.0
	in_contact = false
	air_time = 0.0
	load = 0.0
	spin = 0.0
	stretch = Vector2.ZERO
	force_long = 0.0
	force_side = 0.0
	slip_ratio = 0.0
	slip_angle = 0.0
	slip_total = 0.0
	drive_torque = 0.0
	brake_torque = 0.0
	abs_release = 1.0
