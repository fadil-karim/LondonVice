extends RefCounted
## Builds simple, invented vehicle bodies from a handful of measurements.
##
## A body is lofted from cross-sections along its length: each section says how high the
## bonnet, roof or boot is at that point and how wide the vehicle is at the waist and the
## top. Wheel arches are cut by lifting the bottom of the side skin over each axle.
## Parked cars, vans and the stand-in for the player's car all come from here, so none of
## them is anybody else's design.
##
## Every mesh is one surface. A vertex's colour is its base colour and the colour's alpha
## says what it is made of (see the KIND_ values); res://src/vehicles/vehicle_paint.gdshader
## turns that into paint, glass, rubber and lamps. One surface means one draw per vehicle.

const KIND_PAINT := 1.0
## Paint where markings were peeled off: same colour, slightly different sheen.
const KIND_GHOST := 0.95
const KIND_GLASS := 0.9
## A second paint colour for liveries.
const KIND_PAINT_TWO := 0.85
const KIND_TRIM := 0.8
const KIND_RIM := 0.7
const KIND_PLATE := 0.6
const KIND_HEAD := 0.5
const KIND_TAIL := 0.4
const KIND_INDICATOR_LEFT := 0.3
const KIND_INDICATOR_RIGHT := 0.2
const KIND_REVERSE := 0.1
## Roof bar on emergency vehicles; flashes blue.
const KIND_BEACON := 0.05

const COL_GLASS := Color(0.030, 0.040, 0.050)
const COL_TRIM := Color(0.018, 0.018, 0.020)
const COL_TYRE := Color(0.022, 0.022, 0.024)
const COL_RIM := Color(0.50, 0.51, 0.53)
const COL_HEAD := Color(0.80, 0.83, 0.85)
const COL_TAIL := Color(0.30, 0.012, 0.012)
const COL_AMBER := Color(0.62, 0.24, 0.02)
const COL_PLATE_FRONT := Color(0.82, 0.82, 0.80)
const COL_PLATE_REAR := Color(0.78, 0.60, 0.05)
const COL_REVERSE := Color(0.36, 0.37, 0.39)
const COL_BEACON := Color(0.05, 0.12, 0.55)

## Shapes, as control sections from nose to tail. Each row:
## [z, top height, top half-width, waist height, waist half-width, glazed]
## z is metres from the middle of the wheelbase; negative is towards the nose. "glazed"
## is 1 where the skin above the waist is window from this row to the next.
const SHAPES: Dictionary = {
	"saloon": {
		"wheelbase": 2.90, "wheel_radius": 0.34, "wheel_width": 0.235, "floor": 0.19, "mass": 1650.0,
		"pillars": [-0.62, 0.42, 1.42],
		"ghost": [-0.75, 1.55],
		"sections": [
			[-2.33, 0.70, 0.66, 0.56, 0.82, 0],
			[-2.19, 0.76, 0.76, 0.60, 0.91, 0],
			[-1.02, 0.93, 0.80, 0.85, 0.93, 0],
			[-0.92, 0.96, 0.78, 0.88, 0.93, 1],
			[-0.22, 1.43, 0.62, 0.91, 0.93, 1],
			[0.98, 1.44, 0.62, 0.93, 0.93, 1],
			[1.74, 1.00, 0.76, 0.94, 0.92, 0],
			[2.42, 0.95, 0.74, 0.88, 0.90, 0],
			[2.57, 0.86, 0.68, 0.66, 0.83, 0],
		],
	},
	"hatch": {
		"wheelbase": 2.55, "wheel_radius": 0.31, "wheel_width": 0.205, "floor": 0.18, "mass": 1250.0,
		"pillars": [-0.60, 0.35, 1.25],
		"ghost": [],
		"sections": [
			[-2.02, 0.68, 0.62, 0.55, 0.78, 0],
			[-1.89, 0.74, 0.72, 0.59, 0.86, 0],
			[-1.02, 0.94, 0.76, 0.86, 0.88, 0],
			[-0.92, 0.98, 0.74, 0.90, 0.88, 1],
			[-0.28, 1.48, 0.60, 0.93, 0.88, 1],
			[1.30, 1.47, 0.60, 0.96, 0.88, 1],
			[1.84, 1.04, 0.70, 0.96, 0.86, 0],
			[1.96, 0.86, 0.66, 0.66, 0.80, 0],
		],
	},
	"estate": {
		"wheelbase": 2.85, "wheel_radius": 0.34, "wheel_width": 0.225, "floor": 0.19, "mass": 1700.0,
		"pillars": [-0.62, 0.40, 1.40, 2.05],
		"ghost": [],
		"sections": [
			[-2.30, 0.70, 0.66, 0.56, 0.82, 0],
			[-2.16, 0.76, 0.76, 0.60, 0.90, 0],
			[-1.02, 0.94, 0.80, 0.86, 0.92, 0],
			[-0.92, 0.98, 0.78, 0.90, 0.92, 1],
			[-0.24, 1.48, 0.63, 0.93, 0.92, 1],
			[2.02, 1.47, 0.63, 0.96, 0.92, 1],
			[2.47, 1.04, 0.72, 0.96, 0.90, 0],
			[2.56, 0.86, 0.68, 0.66, 0.84, 0],
		],
	},
	"van": {
		"wheelbase": 3.20, "wheel_radius": 0.36, "wheel_width": 0.225, "floor": 0.23, "mass": 2100.0,
		"pillars": [-0.90],
		"ghost": [],
		"sections": [
			[-2.36, 0.80, 0.76, 0.62, 0.91, 0],
			[-2.22, 1.00, 0.85, 0.68, 0.98, 0],
			[-1.62, 1.19, 0.88, 1.09, 0.99, 0],
			[-1.52, 1.23, 0.86, 1.13, 0.99, 1],
			[-1.00, 1.97, 0.80, 1.17, 0.99, 1],
			[-0.22, 2.03, 0.84, 1.19, 0.99, 0],
			[-0.10, 2.03, 0.90, 1.92, 1.00, 0],
			[2.70, 2.03, 0.90, 1.92, 1.00, 0],
			[2.76, 1.97, 0.88, 1.20, 0.99, 0],
		],
	},
}

const STEP := 0.11
const RING_POINTS := 8


## One mesh for a whole vehicle body. With `with_wheels` the four wheels are part of it,
## for vehicles that only ever stand still. `options` may hold:
##   "ghost": true   peeled-livery sheen along the doors
##   "beacon": true  a light bar on the roof
##   "band": true    a broad second-colour band along the sides
static func build(shape_name: String, with_wheels: bool = false, options: Dictionary = {}) -> ArrayMesh:
	var shape: Dictionary = SHAPES[shape_name]
	var tool: SurfaceTool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_body(tool, shape, options)
	_add_face(tool, shape)
	if bool(options.get("beacon", false)):
		_add_beacon(tool, shape)
	if with_wheels:
		for spot: Vector3 in wheel_positions(shape_name):
			_add_wheel(tool, Transform3D(Basis.IDENTITY, spot), float(shape["wheel_radius"]), float(shape["wheel_width"]), signf(spot.x))
	return tool.commit()


## A wheel on its own, lying along the X axis, for vehicles whose wheels turn.
## `side` is -1 for a left-hand wheel, +1 for a right-hand one.
static func build_wheel(radius: float, width: float, side: float) -> ArrayMesh:
	var tool: SurfaceTool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_wheel(tool, Transform3D.IDENTITY, radius, width, side)
	return tool.commit()


## A soft dark patch to sit on the road under a vehicle. Vertex alpha is its darkness.
static func build_ground_shade(shape_name: String) -> ArrayMesh:
	var d: Dictionary = dimensions(shape_name)
	var half_w: float = float(d["half_width"])
	var front: float = float(d["front_z"])
	var back: float = float(d["rear_z"])
	var soft: float = 0.38
	var tool: SurfaceTool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var xs: Array[float] = [-half_w - soft * 0.5, -half_w + soft, half_w - soft, half_w + soft * 0.5]
	var zs: Array[float] = [front - soft * 0.5, front + soft, back - soft, back + soft * 0.5]
	for i: int in 3:
		for j: int in 3:
			var corners: Array[Vector3] = [
				Vector3(xs[i], 0.0, zs[j]), Vector3(xs[i + 1], 0.0, zs[j]),
				Vector3(xs[i + 1], 0.0, zs[j + 1]), Vector3(xs[i], 0.0, zs[j + 1])]
			var alphas: Array[float] = []
			for ci: Array in [[i, j], [i + 1, j], [i + 1, j + 1], [i, j + 1]]:
				var inner: bool = (ci[0] == 1 or ci[0] == 2) and (ci[1] == 1 or ci[1] == 2)
				alphas.append(0.62 if inner else 0.0)
			# Seen from above with north up, this order is clockwise.
			for k: int in [0, 1, 2, 0, 2, 3]:
				tool.set_normal(Vector3.UP)
				tool.set_color(Color(0.0, 0.0, 0.0, alphas[k]))
				tool.add_vertex(corners[k])
	return tool.commit()


## Sizes other code needs: where the wheels go, how big the body is.
static func dimensions(shape_name: String) -> Dictionary:
	var shape: Dictionary = SHAPES[shape_name]
	var sections: Array = shape["sections"]
	var tallest: float = 0.0
	var widest: float = 0.0
	for section: Array in sections:
		tallest = maxf(tallest, float(section[1]))
		widest = maxf(widest, float(section[4]))
	return {
		"front_z": float(sections[0][0]), "rear_z": float(sections[sections.size() - 1][0]),
		"height": tallest, "half_width": widest,
		"wheelbase": float(shape["wheelbase"]), "wheel_radius": float(shape["wheel_radius"]),
		"wheel_width": float(shape["wheel_width"]), "mass": float(shape["mass"]),
		"floor": float(shape["floor"]),
	}


## Hub centres: front left, front right, rear left, rear right.
static func wheel_positions(shape_name: String) -> Array[Vector3]:
	var d: Dictionary = dimensions(shape_name)
	var x: float = float(d["half_width"]) - 0.025 - float(d["wheel_width"]) * 0.5
	var z: float = float(d["wheelbase"]) * 0.5
	var y: float = float(d["wheel_radius"])
	return [Vector3(-x, y, -z), Vector3(x, y, -z), Vector3(-x, y, z), Vector3(x, y, z)]


## Points for a convex collision shape that stands on the ground where the tyres would.
static func collision_points(shape_name: String) -> PackedVector3Array:
	var d: Dictionary = dimensions(shape_name)
	var half_w: float = float(d["half_width"])
	var front: float = float(d["front_z"])
	var back: float = float(d["rear_z"])
	var top: float = float(d["height"])
	var cut: float = 0.3
	var points: PackedVector3Array = PackedVector3Array()
	# Foot: a little smaller than the body, like the patch the four tyres stand on.
	for x: float in [-half_w + 0.12, half_w - 0.12]:
		for z: float in [front + 0.55, back - 0.55]:
			points.append(Vector3(x, 0.0, z))
	for y: float in [0.45, top * 0.66]:
		points.append(Vector3(-half_w + cut, y, front))
		points.append(Vector3(half_w - cut, y, front))
		points.append(Vector3(half_w, y, front + cut))
		points.append(Vector3(half_w, y, back - cut))
		points.append(Vector3(half_w - cut, y, back))
		points.append(Vector3(-half_w + cut, y, back))
		points.append(Vector3(-half_w, y, back - cut))
		points.append(Vector3(-half_w, y, front + cut))
	for x: float in [-half_w + 0.3, half_w - 0.3]:
		for z: float in [front + 1.5, back - 0.9]:
			points.append(Vector3(x, top, z))
	return points


# --- Body --------------------------------------------------------------------------------

static func _add_body(tool: SurfaceTool, shape: Dictionary, options: Dictionary) -> void:
	var sections: Array = shape["sections"]
	var floor_y: float = float(shape["floor"])
	var axle: float = float(shape["wheelbase"]) * 0.5
	var radius: float = float(shape["wheel_radius"])
	var arch: float = radius + 0.085
	var pillars: Array = shape["pillars"]
	var ghost: Array = shape["ghost"] if bool(options.get("ghost", false)) else []
	var band: bool = bool(options.get("band", false))

	# Stations along the length: evenly spaced, plus every control section and the ends of
	# each wheel arch so creases and arches land where they were drawn.
	var stations: Array[float] = []
	var z_front: float = float(sections[0][0])
	var z_back: float = float(sections[sections.size() - 1][0])
	var z: float = z_front
	while z < z_back - 0.001:
		stations.append(z)
		z += STEP
	stations.append(z_back)
	for section: Array in sections:
		stations.append(float(section[0]))
	for centre: float in [-axle, axle]:
		stations.append(centre - arch)
		stations.append(centre + arch)
		stations.append(centre)
	stations.sort()
	var unique: Array[float] = []
	for value: float in stations:
		if value < z_front - 1.0e-4 or value > z_back + 1.0e-4:
			continue
		if unique.is_empty() or value - unique[unique.size() - 1] > 0.03:
			unique.append(value)
		elif _is_control(sections, value):
			unique[unique.size() - 1] = value

	var rings: Array = []
	var glazed: Array[bool] = []
	for station: float in unique:
		var s: Array = _sample(sections, station)
		var top_y: float = s[0]
		var top_w: float = s[1]
		var waist_y: float = s[2]
		var waist_w: float = s[3]
		var sill_y: float = floor_y + 0.07
		var in_arch: bool = false
		for centre: float in [-axle, axle]:
			var d: float = absf(station - centre)
			if d < arch - 0.005:
				in_arch = true
				sill_y = maxf(sill_y, radius + sqrt(arch * arch - d * d) - 0.02)
		sill_y = minf(sill_y, waist_y - 0.05)
		var mid_y: float = lerpf(sill_y, waist_y, 0.5)
		# Inside an arch the underside steps up and inwards to make a wheel well.
		var well_x: float = waist_w * (0.60 if in_arch else 0.90)
		var well_y: float = sill_y if in_arch else floor_y
		rings.append(PackedVector3Array([
			Vector3(0.0, floor_y, station),
			Vector3(well_x, well_y, station),
			Vector3(waist_w * 0.985, sill_y, station),
			Vector3(waist_w, mid_y, station),
			Vector3(waist_w * 0.975, waist_y, station),
			Vector3(top_w, top_y - 0.035, station),
			Vector3(top_w * 0.62, top_y, station),
			Vector3(0.0, top_y + 0.012, station),
		]))
		glazed.append(bool(s[4]))

	var ring_count: int = rings.size()
	var segments: int = RING_POINTS - 1
	# Normals: each strip is smooth along the length and creased against its neighbours.
	var normals: Array = []
	for i: int in ring_count:
		var row: PackedVector3Array = PackedVector3Array()
		row.resize(segments)
		normals.append(row)
	for i: int in ring_count - 1:
		for j: int in segments:
			var a: Vector3 = rings[i][j]
			var b: Vector3 = rings[i][j + 1]
			var c: Vector3 = rings[i + 1][j]
			var n: Vector3 = (b - a).cross(c - a)
			if n.length_squared() > 1.0e-12:
				n = n.normalized()
				normals[i][j] += n
				normals[i + 1][j] += n
	for i: int in ring_count:
		for j: int in segments:
			var n: Vector3 = normals[i][j]
			normals[i][j] = n.normalized() if n.length_squared() > 1.0e-10 else Vector3.UP

	var paint: Color = Color(1.0, 1.0, 1.0, KIND_PAINT)
	for i: int in ring_count - 1:
		var mid_z: float = (float(rings[i][0].z) + float(rings[i + 1][0].z)) * 0.5
		var top_rising: bool = absf(float(rings[i + 1][7].y) - float(rings[i][7].y)) > 0.03
		var at_pillar: bool = false
		for pillar: Variant in pillars:
			at_pillar = at_pillar or (float(pillar) >= float(rings[i][0].z) and float(pillar) < float(rings[i + 1][0].z))
		var in_ghost: bool = ghost.size() == 2 and mid_z > float(ghost[0]) and mid_z < float(ghost[1])
		for j: int in segments:
			var colour: Color = paint
			if j <= 1:
				colour = Color(COL_TRIM, KIND_TRIM)
			elif j == 3 and in_ghost:
				colour = Color(1.0, 1.0, 1.0, KIND_GHOST)
			elif j == 3 and band:
				colour = Color(1.0, 1.0, 1.0, KIND_PAINT_TWO)
			elif j == 4 and glazed[i]:
				colour = Color(COL_TRIM, KIND_TRIM) if at_pillar else Color(COL_GLASS, KIND_GLASS)
			elif j >= 5 and glazed[i] and top_rising:
				colour = Color(COL_GLASS, KIND_GLASS)
			for mirror: float in [1.0, -1.0]:
				var flip: Vector3 = Vector3(mirror, 1.0, 1.0)
				var a: Vector3 = rings[i][j] * flip
				var b: Vector3 = rings[i][j + 1] * flip
				var c: Vector3 = rings[i + 1][j + 1] * flip
				var d: Vector3 = rings[i + 1][j] * flip
				var na: Vector3 = normals[i][j] * flip
				var nd: Vector3 = normals[i + 1][j] * flip
				if mirror > 0.0:
					_quad(tool, colour, a, d, c, b, na, nd, nd, na)
				else:
					_quad(tool, colour, a, b, c, d, na, na, nd, nd)
	# Nose and tail.
	for cap: int in [0, ring_count - 1]:
		var ring: PackedVector3Array = rings[cap]
		var outward: Vector3 = Vector3(0.0, 0.0, -1.0 if cap == 0 else 1.0)
		var centre: Vector3 = Vector3(0.0, (ring[0].y + ring[7].y) * 0.5, ring[0].z)
		for j: int in segments:
			for mirror: float in [1.0, -1.0]:
				var flip: Vector3 = Vector3(mirror, 1.0, 1.0)
				var a: Vector3 = ring[j] * flip
				var b: Vector3 = ring[j + 1] * flip
				if (cap == 0) == (mirror > 0.0):
					_tri(tool, paint, centre, a, b, outward)
				else:
					_tri(tool, paint, centre, b, a, outward)


## Lamps, plates and grilles, set just proud of the flat nose and tail.
static func _add_face(tool: SurfaceTool, shape: Dictionary) -> void:
	var sections: Array = shape["sections"]
	var first: Array = sections[0]
	var last: Array = sections[sections.size() - 1]
	var proud: float = 0.012

	# Nose, facing -Z.
	var z: float = float(first[0]) - proud
	var top: float = float(first[1]) - 0.035
	var waist: float = float(first[3])
	var top_w: float = float(first[2])
	var lamp_hi: float = top - 0.02
	var lamp_lo: float = maxf(waist - 0.01, lamp_hi - 0.11)
	for side: float in [-1.0, 1.0]:
		_panel(tool, Color(COL_HEAD, KIND_HEAD), side * (top_w - 0.33), side * (top_w - 0.03), lamp_lo, lamp_hi, z, -1.0)
		var amber: float = KIND_INDICATOR_LEFT if side < 0.0 else KIND_INDICATOR_RIGHT
		_panel(tool, Color(COL_AMBER, amber), side * (top_w - 0.16), side * (top_w + 0.06), lamp_lo - 0.075, lamp_lo - 0.02, z, -1.0)
	_panel(tool, Color(COL_TRIM, KIND_TRIM), -(top_w - 0.38), top_w - 0.38, lamp_lo + 0.005, lamp_hi - 0.01, z, -1.0)
	var floor_y: float = float(shape["floor"])
	_panel(tool, Color(COL_TRIM, KIND_TRIM), -0.56, 0.56, floor_y + 0.03, floor_y + 0.10, z, -1.0)
	_panel(tool, Color(COL_PLATE_FRONT, KIND_PLATE), -0.26, 0.26, floor_y + 0.13, floor_y + 0.24, z - 0.004, -1.0)

	# Tail, facing +Z.
	z = float(last[0]) + proud
	top = float(last[1]) - 0.035
	waist = float(last[3])
	top_w = float(last[2])
	lamp_hi = top - 0.02
	lamp_lo = maxf(waist + 0.02, lamp_hi - 0.13)
	for side: float in [-1.0, 1.0]:
		_panel(tool, Color(COL_TAIL, KIND_TAIL), side * (top_w - 0.30), side * (top_w - 0.02), lamp_lo, lamp_hi, z, 1.0)
		var amber: float = KIND_INDICATOR_LEFT if side < 0.0 else KIND_INDICATOR_RIGHT
		_panel(tool, Color(COL_AMBER, amber), side * (top_w - 0.14), side * (top_w + 0.07), lamp_lo - 0.07, lamp_lo - 0.015, z, 1.0)
		_panel(tool, Color(COL_REVERSE, KIND_REVERSE), side * (top_w - 0.42), side * (top_w - 0.32), lamp_lo, lamp_hi, z, 1.0)
	_panel(tool, Color(COL_PLATE_REAR, KIND_PLATE), -0.26, 0.26, waist - 0.19, waist - 0.08, z + 0.004, 1.0)
	_panel(tool, Color(COL_TRIM, KIND_TRIM), -0.60, 0.60, floor_y + 0.03, floor_y + 0.12, z, 1.0)


static func _add_beacon(tool: SurfaceTool, shape: Dictionary) -> void:
	var sections: Array = shape["sections"]
	var best: Array = sections[0]
	for section: Array in sections:
		if float(section[1]) > float(best[1]) + 0.005:
			best = section
	var y: float = float(best[1]) + 0.012
	var z: float = float(best[0]) + 0.35
	var half: float = float(best[2]) * 0.62 - 0.04
	_box(tool, Color(COL_BEACON, KIND_BEACON), Vector3(-half, y, z - 0.09), Vector3(half, y + 0.085, z + 0.09))


## A flat rectangle on a plane of constant z, facing along `facing` (-1 or +1 in z).
static func _panel(tool: SurfaceTool, colour: Color, x0: float, x1: float, y0: float, y1: float, z: float, facing: float) -> void:
	var lo: float = minf(x0, x1)
	var hi: float = maxf(x0, x1)
	var n: Vector3 = Vector3(0.0, 0.0, facing)
	_flat_quad(tool, colour, Vector3(lo, y0, z), Vector3(hi, y0, z), Vector3(hi, y1, z), Vector3(lo, y1, z), n)


static func _box(tool: SurfaceTool, colour: Color, lo: Vector3, hi: Vector3) -> void:
	var p: Array[Vector3] = [
		Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z),
		Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]
	_flat_quad(tool, colour, p[1], p[0], p[3], p[2], Vector3(0, 0, -1))
	_flat_quad(tool, colour, p[4], p[5], p[6], p[7], Vector3(0, 0, 1))
	_flat_quad(tool, colour, p[0], p[4], p[7], p[3], Vector3(-1, 0, 0))
	_flat_quad(tool, colour, p[5], p[1], p[2], p[6], Vector3(1, 0, 0))
	_flat_quad(tool, colour, p[3], p[7], p[6], p[2], Vector3(0, 1, 0))
	_flat_quad(tool, colour, p[0], p[1], p[5], p[4], Vector3(0, -1, 0))


## Adds a flat quad wound to face `n`, whichever way round its corners were given.
static func _flat_quad(tool: SurfaceTool, colour: Color, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3) -> void:
	# Godot's front faces run clockwise, which is the opposite of the right-hand rule.
	if (b - a).cross(c - a).dot(n) > 0.0:
		_quad(tool, colour, a, d, c, b, n, n, n, n)
	else:
		_quad(tool, colour, a, b, c, d, n, n, n, n)


# --- Wheel -------------------------------------------------------------------------------

static func _add_wheel(tool: SurfaceTool, at: Transform3D, radius: float, width: float, side: float) -> void:
	var steps: int = 20
	var half: float = width * 0.5
	var rim_r: float = radius * 0.64
	var shoulder: float = radius * 0.965
	var tyre: Color = Color(COL_TYRE, KIND_TRIM)
	var rim: Color = Color(COL_RIM, KIND_RIM)
	var gap: Color = Color(COL_TRIM, KIND_TRIM)
	var basis: Basis = at.basis
	for i: int in steps:
		var a0: float = TAU * float(i) / float(steps)
		var a1: float = TAU * float(i + 1) / float(steps)
		var p0: Vector3 = Vector3(0.0, cos(a0), sin(a0))
		var p1: Vector3 = Vector3(0.0, cos(a1), sin(a1))
		var left: Vector3 = Vector3(-half * 0.8, 0.0, 0.0)
		var right: Vector3 = Vector3(half * 0.8, 0.0, 0.0)
		# Tread.
		_quad(tool, tyre, at * (p0 * radius + left), at * (p0 * radius + right), at * (p1 * radius + right), at * (p1 * radius + left), basis * p0, basis * p0, basis * p1, basis * p1)
		for face: float in [-1.0, 1.0]:
			var x: Vector3 = Vector3(face * half, 0.0, 0.0)
			var n: Vector3 = Vector3(face, 0.0, 0.0)
			var n0: Vector3 = (p0 + n * 0.8).normalized()
			var n1: Vector3 = (p1 + n * 0.8).normalized()
			# The outward face is dished in; the inward face is left flat and dark.
			var outer: bool = face == side
			var dish: Vector3 = x * (0.62 if outer else 1.0)
			var spoke: bool = outer and (i % 4) < 2
			var face_colour: Color = rim if spoke else gap
			var lip_colour: Color = rim if outer else gap
			if face > 0.0:
				# Shoulder, sidewall, rim lip, then the face of the wheel.
				_quad(tool, tyre, at * (p0 * radius + x * 0.8), at * (p0 * shoulder + x), at * (p1 * shoulder + x), at * (p1 * radius + x * 0.8), basis * p0, basis * n0, basis * n1, basis * p1)
				_quad(tool, tyre, at * (p0 * rim_r + x), at * (p1 * rim_r + x), at * (p1 * shoulder + x), at * (p0 * shoulder + x), basis * n, basis * n, basis * n, basis * n)
				_quad(tool, lip_colour, at * (p0 * rim_r + dish), at * (p1 * rim_r + dish), at * (p1 * rim_r + x), at * (p0 * rim_r + x), basis * -p0, basis * -p1, basis * -p1, basis * -p0)
				_tri(tool, face_colour, at * dish, at * (p1 * rim_r + dish), at * (p0 * rim_r + dish), basis * n)
			else:
				_quad(tool, tyre, at * (p0 * radius + x * 0.8), at * (p1 * radius + x * 0.8), at * (p1 * shoulder + x), at * (p0 * shoulder + x), basis * p0, basis * p1, basis * n1, basis * n0)
				_quad(tool, tyre, at * (p0 * rim_r + x), at * (p0 * shoulder + x), at * (p1 * shoulder + x), at * (p1 * rim_r + x), basis * n, basis * n, basis * n, basis * n)
				_quad(tool, lip_colour, at * (p0 * rim_r + dish), at * (p0 * rim_r + x), at * (p1 * rim_r + x), at * (p1 * rim_r + dish), basis * -p0, basis * -p0, basis * -p1, basis * -p1)
				_tri(tool, face_colour, at * dish, at * (p0 * rim_r + dish), at * (p1 * rim_r + dish), basis * n)


# --- Helpers -----------------------------------------------------------------------------

static func _is_control(sections: Array, z: float) -> bool:
	for section: Array in sections:
		if absf(float(section[0]) - z) < 1.0e-4:
			return true
	return false


static func _sample(sections: Array, z: float) -> Array:
	var count: int = sections.size()
	if z <= float(sections[0][0]):
		return [sections[0][1], sections[0][2], sections[0][3], sections[0][4], sections[0][5]]
	for i: int in range(1, count):
		var z1: float = float(sections[i][0])
		if z <= z1 + 1.0e-5:
			var z0: float = float(sections[i - 1][0])
			var t: float = clampf((z - z0) / maxf(z1 - z0, 1.0e-5), 0.0, 1.0)
			# Round the corners of the nose and tail when seen from above.
			var eased: float = t
			if i == 1:
				eased = sqrt(t)
			elif i == count - 1:
				eased = t * t
			return [
				lerpf(float(sections[i - 1][1]), float(sections[i][1]), t),
				lerpf(float(sections[i - 1][2]), float(sections[i][2]), eased),
				lerpf(float(sections[i - 1][3]), float(sections[i][3]), t),
				lerpf(float(sections[i - 1][4]), float(sections[i][4]), eased),
				sections[i - 1][5] if z < z1 - 1.0e-5 else sections[i][5],
			]
	var last: Array = sections[count - 1]
	return [last[1], last[2], last[3], last[4], last[5]]


static func _quad(tool: SurfaceTool, colour: Color, a: Vector3, b: Vector3, c: Vector3, d: Vector3, na: Vector3, nb: Vector3, nc: Vector3, nd: Vector3) -> void:
	tool.set_color(colour)
	tool.set_normal(na)
	tool.add_vertex(a)
	tool.set_normal(nb)
	tool.add_vertex(b)
	tool.set_normal(nc)
	tool.add_vertex(c)
	tool.set_normal(na)
	tool.add_vertex(a)
	tool.set_normal(nc)
	tool.add_vertex(c)
	tool.set_normal(nd)
	tool.add_vertex(d)


static func _tri(tool: SurfaceTool, colour: Color, a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
	tool.set_color(colour)
	tool.set_normal(n)
	tool.add_vertex(a)
	tool.add_vertex(b)
	tool.add_vertex(c)
