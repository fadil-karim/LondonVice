extends Node3D
## The edge of the map is a police cordon. Every road out is closed: tape across it, and
## on the wider roads a patrol car parked across the way with its light going.
##
## The livery is our own invention: navy with one broad white band. There are hundreds of
## roads out of central London, so a closure is only in the world while the tile of the
## map it stands in is: it is put up when that tile's ground is solid and taken down when
## the tile goes. Which roads get a patrol car is settled when the map is built
## (tools/map/places.py), so it is the same whichever way the player comes.

const BodyKit := preload("res://src/vehicles/body_kit.gd")
const CarVisual := preload("res://src/vehicles/car_visual.gd")
const MapData := preload("res://src/world/map_data.gd")
const TAPE_SHADER := preload("res://src/world/tape.gdshader")

const LAYER_WORLD := 1
const RENDER_LAYER := 2
const NAVY := Color(0.035, 0.060, 0.150)
const WHITE := Color(0.88, 0.89, 0.90)
## How close the player gets before being told the road is closed.
const WARN_DISTANCE := 34.0
## How far in from the tape a patrol car stands.
const CAR_SETBACK := 3.4
## The tape's height above the road, and how far the posts stand up past it.
const TAPE_HEIGHT := 0.98
const POST_ABOVE_TAPE := 0.07
## The tape is where everything stops: what is solid stands right behind it, this deep, and
## reaches this far past the last post at an end where the tape runs its street's whole
## width. Where the map build has said from where to where the tape runs (it stops short of
## a street that is still open, or meets the next tape at a corner), what is solid ends with
## it. The build keeps parked vehicles out of the ground these take up (tools/map/places.py,
## closure_ground, WALL_PAST_TAPE), so change them there too.
const WALL_DEEP := 1.0
const WALL_PAST_POST := 0.4

## Every road out of the map, whether or not its closure is in the world just now.
var exits: Array = []

## The closures that are in the world: tile -> {"holder", "lines", "cars"}. A line is one
## closed road: its tape, the posts holding it and where they run.
var _tiles: Dictionary = {}
var _flash: float = 0.0
var _warned: int = -1
var _poll: float = 0.0
var _car_mesh: ArrayMesh = null
var _hull: ConvexPolygonShape3D = null
var _tape_material: ShaderMaterial = null
var _post_material: StandardMaterial3D = null


func setup(map: RefCounted) -> void:
	exits = map.get(&"exits")
	_tape_material = ShaderMaterial.new()
	_tape_material.shader = TAPE_SHADER
	_post_material = StandardMaterial3D.new()
	_post_material.albedo_color = Color(0.82, 0.83, 0.84)
	_post_material.roughness = 0.7
	_car_mesh = BodyKit.build("estate", true, {"band": true, "beacon": true})
	_hull = ConvexPolygonShape3D.new()
	_hull.points = BodyKit.collision_points("estate")
	_wall_boundary(map.get(&"boundary"), float(map.get(&"wall_out")))


## Closes the roads out that are in one tile of the map. Its ground is solid by now.
func add_tile(key: Vector2i, exits_here: Array) -> void:
	# The new ground may be what a closure next door was waiting for.
	for other: Dictionary in _tiles.values():
		if bool(other["waiting"]):
			_stand(other)
	if _tiles.has(key) or exits_here.is_empty():
		return
	var holder: Node3D = Node3D.new()
	holder.name = "Cordon_%d_%d" % [key.x, key.y]
	add_child(holder)
	var entry: Dictionary = {"holder": holder, "lines": [], "cars": [], "waiting": false, "pending": false}
	_tiles[key] = entry
	for exit: Dictionary in exits_here:
		_close(exit, entry)
	_stand(entry)


## Takes a tile's closures down again.
func remove_tile(key: Vector2i) -> void:
	if not _tiles.has(key):
		return
	((_tiles[key] as Dictionary)["holder"] as Node3D).queue_free()
	_tiles.erase(key)


## Every closed road that is in the world, and every patrol car.
func lines() -> Array:
	var out: Array = []
	for entry: Dictionary in _tiles.values():
		out.append_array(entry["lines"])
	return out


func cars() -> Array:
	var out: Array = []
	for entry: Dictionary in _tiles.values():
		out.append_array(entry["cars"])
	return out


static func _street_width(exit: Dictionary) -> float:
	return maxf(float(exit.get("street_width", exit.get("width", 6.0))), 3.0)


static func _centre_of(exit: Dictionary) -> Vector3:
	return Vector3(float(exit["x"]), float(exit.get("y", 0.0)), float(exit["z"]))


static func _way_out(exit: Dictionary) -> Vector3:
	return Vector3(float(exit.get("dir_x", 0.0)), 0.0, float(exit.get("dir_z", 1.0))).normalized()


func _process(delta: float) -> void:
	# Blue lights: two quick flashes, a pause, like a real light bar.
	_flash = fmod(_flash + delta, 1.0)
	var on: bool = _flash < 0.07 or (_flash > 0.14 and _flash < 0.21)
	var level: Vector2 = Vector2(0.0, 1.0 if on else 0.04)
	for entry: Dictionary in _tiles.values():
		for car: StaticBody3D in entry["cars"]:
			(car.get_child(1) as MeshInstance3D).set_instance_shader_parameter(&"extra_lamps", level)

	_poll -= delta
	if _poll > 0.0:
		return
	_poll = 0.25
	var camera: Camera3D = get_viewport().get_camera_3d()
	if camera == null:
		return
	var here: Vector3 = camera.global_position
	var nearest: int = -1
	var nearest_distance: float = WARN_DISTANCE
	for i: int in exits.size():
		var exit: Dictionary = exits[i]
		var d: float = Vector2(here.x - float(exit["x"]), here.z - float(exit["z"])).length()
		if d < nearest_distance:
			nearest_distance = d
			nearest = i
	if nearest >= 0 and nearest != _warned:
		Game.say("Road closed. Police cordon.")
	_warned = nearest


func _close(exit: Dictionary, entry: Dictionary) -> void:
	var holder: Node3D = entry["holder"]
	var out: Vector3 = _way_out(exit)
	var at: Vector3 = _centre_of(exit)
	var street: float = _street_width(exit)
	# x runs across the road and -z points out of the map.
	var across: Vector3 = Vector3.UP.cross(-out).normalized()
	var basis: Basis = Basis(across, Vector3.UP, -out)

	# From where to where the tape runs, in metres to the right of the middle of the road
	# for someone looking out of the map.
	var span: Vector2 = MapData.closure_span(exit)
	var half: float = street * 0.5 + MapData.TAPE_PAST_STREET
	var length: float = span.y - span.x
	# Something solid right behind the tape, so nothing gets through whatever it hits. It
	# is no wider than the tape: any wider and it stands, unseen, across the next street
	# along where two meet at the edge of the map. Whatever goes round the end of the tape
	# comes to the wall round the whole map further on.
	# (The map's numbers are written to the centimetre.)
	var past_from: float = WALL_PAST_POST if absf(span.x + half) < 0.02 else 0.0
	var past_to: float = WALL_PAST_POST if absf(span.y - half) < 0.02 else 0.0
	var wall: StaticBody3D = StaticBody3D.new()
	wall.collision_layer = LAYER_WORLD
	wall.set_meta(&"surface", "building")
	var box: BoxShape3D = BoxShape3D.new()
	box.size = Vector3(length + past_from + past_to, 30.0, WALL_DEEP)
	var box_node: CollisionShape3D = CollisionShape3D.new()
	box_node.shape = box
	wall.add_child(box_node)
	# It starts below the road, which may fall away to one side.
	wall.transform = Transform3D(basis, at + across * ((span.x - past_from + span.y + past_to) * 0.5)
			+ out * (WALL_DEEP * 0.5) + Vector3(0.0, 13.0, 0.0))
	holder.add_child(wall)

	# Tape between posts, right across the street.
	var tape: MeshInstance3D = MeshInstance3D.new()
	var strip: QuadMesh = QuadMesh.new()
	strip.size = Vector2(length, 0.085)
	tape.mesh = strip
	tape.material_override = _tape_material
	tape.set_instance_shader_parameter(&"length_m", length)
	tape.transform = Transform3D(basis, at + across * ((span.x + span.y) * 0.5) + Vector3(0.0, TAPE_HEIGHT, 0.0))
	tape.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tape.visibility_range_end = 220.0
	holder.add_child(tape)
	var posts: Array[MeshInstance3D] = []
	var count: int = maxi(2, int(ceil(length / 4.5)) + 1)
	var tall: float = TAPE_HEIGHT + POST_ABOVE_TAPE
	for i: int in count:
		var post: MeshInstance3D = MeshInstance3D.new()
		var cylinder: CylinderMesh = CylinderMesh.new()
		cylinder.top_radius = 0.03
		cylinder.bottom_radius = 0.03
		cylinder.height = tall
		cylinder.radial_segments = 8
		cylinder.rings = 1
		post.mesh = cylinder
		post.material_override = _post_material
		post.position = at + across * lerpf(span.x, span.y, float(i) / float(count - 1)) + Vector3(0.0, tall * 0.5, 0.0)
		post.visibility_range_end = 160.0
		holder.add_child(post)
		posts.append(post)
	(entry["lines"] as Array).append({"tape": tape, "posts": posts, "at": at, "across": across, "out": out,
			"from": span.x, "to": span.y, "wall": wall,
			"road_half": maxf(float(exit.get("width", 6.0)), 3.0) * 0.5, "stood": false})

	if int(exit.get("car", 0)) == 1:
		var car: StaticBody3D = StaticBody3D.new()
		car.collision_layer = LAYER_WORLD
		car.set_meta(&"surface", "building")
		var shape: CollisionShape3D = CollisionShape3D.new()
		shape.shape = _hull
		car.add_child(shape)
		var mesh: MeshInstance3D = MeshInstance3D.new()
		mesh.mesh = _car_mesh
		mesh.material_override = CarVisual.paint_material()
		mesh.layers = RENDER_LAYER
		mesh.set_instance_shader_parameter(&"paint", NAVY)
		mesh.set_instance_shader_parameter(&"paint_two", WHITE)
		mesh.set_instance_shader_parameter(&"lamps", Vector4(0.22, 0.28, 0.0, 0.0))
		mesh.visibility_range_end = 320.0
		car.add_child(mesh)
		for side: float in [-1.0, 1.0]:
			var word: Label3D = Label3D.new()
			word.text = "POLICE"
			word.font_size = 64
			word.pixel_size = 0.0034
			word.modulate = NAVY
			word.outline_size = 0
			word.shaded = false
			word.double_sided = false
			word.position = Vector3(side * 0.925, 0.72, 0.35)
			word.rotation = Vector3(0.0, side * PI * 0.5, 0.0)
			word.visibility_range_end = 60.0
			car.add_child(word)
		# Nose-on to the kerb, a little way in from the tape, slightly off square.
		var yaw: Basis = basis.rotated(Vector3.UP, PI * 0.5 + 0.12)
		car.transform = Transform3D(yaw, at - out * CAR_SETBACK + Vector3(0.0, 0.01, 0.0))
		holder.add_child(car)
		(entry["cars"] as Array).append(car)


## Stands a tile's patrol cars and tape posts on the ground that is really under them, and
## runs each tape along its road. Until now everything stood level at the height of the
## middle of the road, which is only right where the road is level too. Waits a moment
## first, for the physics to know about the ground and about what was just put up.
##
## A closure near the edge of its tile can reach over ground that is not in the world yet.
## What could not be stood is left as it was and the tile marked as waiting, and it is
## stood again when the next tile's ground arrives.
func _stand(entry: Dictionary) -> void:
	if bool(entry["pending"]):
		return
	entry["pending"] = true
	var holder: Node3D = entry["holder"]
	await get_tree().physics_frame
	await get_tree().physics_frame
	entry["pending"] = false
	if not is_instance_valid(holder) or holder.is_queued_for_deletion():
		return
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	var waiting: bool = false
	var wheels: Array[Vector3] = BodyKit.wheel_positions("estate")
	for car: StaticBody3D in entry["cars"]:
		if bool(car.get_meta(&"stood", false)):
			continue
		var on_ground: Transform3D = MapData.stand_on_ground(space, car.global_transform, wheels)
		if on_ground == car.global_transform:
			waiting = true                # a wheel is over ground that is not there yet
			continue
		on_ground.origin += on_ground.basis.y * 0.01
		car.global_transform = on_ground
		car.reset_physics_interpolation()
		car.set_meta(&"stood", true)
	for line: Dictionary in entry["lines"]:
		if not bool(line["stood"]):
			line["stood"] = _stand_line(space, line)
			waiting = waiting or not bool(line["stood"])
	entry["waiting"] = waiting


## Runs one tape along the road under it and stands its posts on the ground. False where
## some of that ground is not in the world yet.
func _stand_line(space: PhysicsDirectSpaceState3D, line: Dictionary) -> bool:
	var posts: Array[MeshInstance3D] = line["posts"]
	var at: Vector3 = line["at"]
	var across: Vector3 = line["across"]
	var whole: bool = true
	# The tape follows the road: its line is the road's own from kerb to kerb, carried on
	# straight to either side, whatever the ground does there. Beyond the kerbs a post may
	# be up a bank or down a ramp, and a tape run through those would hang over the road
	# at the wrong height.
	var reach: float = float(line["road_half"]) * 0.8
	var n: float = 0.0
	var sum_x: float = 0.0
	var sum_y: float = 0.0
	var sum_xx: float = 0.0
	var sum_xy: float = 0.0
	for offset: float in [-reach, 0.0, reach]:
		var road_y: float = MapData.ground_near(space, at + across * offset, 2.0, 8.0)
		if is_nan(road_y):
			whole = false
			continue
		n += 1.0
		sum_x += offset
		sum_y += road_y
		sum_xx += offset * offset
		sum_xy += offset * road_y
	var level: float = at.y
	var lean: float = 0.0
	if n > 0.0:
		var spread: float = n * sum_xx - sum_x * sum_x
		lean = (n * sum_xy - sum_x * sum_y) / spread if spread > 0.01 else 0.0
		level = (sum_y - lean * sum_x) / n
	for post: MeshInstance3D in posts:
		var offset: float = (post.global_position - at).dot(across)
		var line_y: float = level + lean * offset
		var foot: Vector3 = Vector3(post.global_position.x, line_y, post.global_position.z)
		# Looked for from a little above the road's line first, so that under a bridge it is
		# the street that is found, and from well above it where that finds nothing: a bank.
		var floor_y: float = MapData.ground_near(space, foot, 2.5, 8.0)
		if is_nan(floor_y):
			floor_y = MapData.ground_near(space, foot, 14.0, 8.0)
		# A post with nothing under it is not drawn: its ground is not in the world yet, or
		# it is out past the edge of a bridge.
		post.visible = not is_nan(floor_y)
		if is_nan(floor_y):
			whole = false
			floor_y = line_y
		var top: float = line_y + TAPE_HEIGHT + POST_ABOVE_TAPE
		var tall: float = maxf(top - floor_y, 0.3)
		(post.mesh as CylinderMesh).height = tall
		post.global_position = Vector3(foot.x, top - tall * 0.5, foot.z)
		post.reset_physics_interpolation()
	var from: Vector3 = at + across * float(line["from"])
	var to: Vector3 = at + across * float(line["to"])
	from.y = level + lean * float(line["from"]) + TAPE_HEIGHT
	to.y = level + lean * float(line["to"]) + TAPE_HEIGHT
	var run: Vector3 = (to - from).normalized()
	var face: Vector3 = -(line["out"] as Vector3)
	var tape: MeshInstance3D = line["tape"]
	tape.global_transform = Transform3D(Basis(run, face.cross(run), face), (from + to) * 0.5)
	tape.reset_physics_interpolation()
	return whole


## A wall round the whole playable area, its near face this far outside the edge: for
## whoever finds a gap between buildings, follows a footpath out or walks round the end of
## a tape. The map build says how far (tools/map/places.py, wall_out): behind every closure.
func _wall_boundary(corners: Array, out: float) -> void:
	if corners.size() < 3:
		return
	var centre: Vector2 = Vector2.ZERO
	for corner: Array in corners:
		centre += Vector2(float(corner[0]), float(corner[1]))
	centre /= float(corners.size())
	for i: int in corners.size():
		var a: Vector2 = Vector2(float(corners[i][0]), float(corners[i][1]))
		var b: Vector2 = Vector2(float(corners[(i + 1) % corners.size()][0]), float(corners[(i + 1) % corners.size()][1]))
		var mid: Vector2 = (a + b) * 0.5
		var along: Vector2 = (b - a).normalized()
		var outward: Vector2 = Vector2(-along.y, along.x)
		if outward.dot(mid - centre) < 0.0:
			outward = -outward
		var wall: StaticBody3D = StaticBody3D.new()
		wall.collision_layer = LAYER_WORLD
		wall.set_meta(&"surface", "building")
		# Tall enough for the highest ground there is, and for anything thrown at it.
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(a.distance_to(b) + 2.0 * out + 4.0, 400.0, 2.0)
		var node: CollisionShape3D = CollisionShape3D.new()
		node.shape = box
		wall.add_child(node)
		var z_axis: Vector3 = Vector3(outward.x, 0.0, outward.y)
		var x_axis: Vector3 = Vector3.UP.cross(z_axis).normalized()
		var place: Vector2 = mid + outward * (out + 1.0)
		wall.transform = Transform3D(Basis(x_axis, Vector3.UP, z_axis), Vector3(place.x, 100.0, place.y))
		add_child(wall)
