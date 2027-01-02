extends Node3D
## The map, a tile at a time. Central London is 266 tiles of 512 m that can be played in
## and a ring of scenery round them; only the few round the player are ever in the world.
##
## The tiles next to the one the player is in are there in full: the ground with its
## kerbs and paint, water, and everything solid. Further off a tile is scenery: its
## buildings and bridges, and the ground drawn from a small picture of itself. Files are
## read and meshes made on worker threads (tile_build.gd); what is solid is put into the
## physics a little each frame, because that can only be done here.

## A tile has everything solid in it now. `facts` has its "parking" slots and "exits".
signal tile_solid(key: Vector2i, facts: Dictionary)
## A tile that was there in full no longer is.
signal tile_dropped(key: Vector2i)

const MapData := preload("res://src/world/map_data.gd")
const Build := preload("res://src/world/tile_build.gd")
const GROUND_SHADER := preload("res://src/world/ground.gdshader")
const FAR_SHADER := preload("res://src/world/far_ground.gdshader")
const WATER_SHADER := preload("res://src/world/water.gdshader")
const BUILDING_MATERIAL := preload("res://src/world/building_material.tres")
const MARKING_MATERIAL := preload("res://src/world/marking_material.tres")

## Tiles this many away from the one the player is in are there in full, and this many
## away as scenery.
const FULL_REACH := 1
const SEEN_REACH := 3
## The player has to be this far into the next tile before the tiles move with them, so
## that somebody going back and forth across an edge loads nothing.
const GRACE := 64.0
## Something that must not fall through the map keeps every tile this near it in full.
const KEEP_REACH := 24.0
## The most time spent in one frame on making things solid, in microseconds.
const SOLID_BUDGET := 2500
## What has left the world is cleared away this many pieces a frame.
const CLEAR_PER_FRAME := 48
const LAYER_WORLD := 1
const NOWHERE := Vector2i(1 << 30, 1 << 30)

var map: MapData = null
## How many tiles are in the world in full, and as scenery or more.
var full_count: int = 0
var seen_count: int = 0
## For the tests and the frame-rate test: the longest this has held one frame up, in
## milliseconds, how many tiles it has read, and how often the player got ahead of it
## and everything had to stop while it caught up.
var worst_ms: float = 0.0
var tiles_read: int = 0
var caught_up: int = 0

var _kit: Dictionary = {}
var _surfaces: PackedStringArray = PackedStringArray()
var _tiles: Dictionary = {}
var _centre: Vector2i = NOWHERE
var _followed: Node3D = null
var _kept: Array[Node3D] = []
var _kept_tiles: Dictionary = {}
var _kept_poll: float = 0.0
var _running: Dictionary = {}
var _finished: Array[Dictionary] = []
## The tiles, nearest first, and whether any of them still has something to be done.
var _order: Array = []
var _busy: bool = false
## Parts of tiles that have left the world and are still to be cleared away.
var _going: Array[Node] = []
var _lock: Mutex = Mutex.new()
var _most_jobs: int = 2
var _mirror: Node3D = null
var _mirror_materials: Dictionary = {}


func setup(map_data: MapData) -> void:
	map = map_data
	_surfaces = map.surfaces
	var ground: ShaderMaterial = ShaderMaterial.new()
	ground.shader = GROUND_SHADER
	ground.set_shader_parameter(&"palette", _palette(map.kind_colours))
	var water: ShaderMaterial = ShaderMaterial.new()
	water.shader = WATER_SHADER
	_kit = {
		"ground": ground, "water": water, "building": BUILDING_MATERIAL, "paint": MARKING_MATERIAL,
		"paint_colours": map.paint_colours, "far_grid": Build.far_grid(),
	}
	_most_jobs = clampi(OS.get_processor_count() - 2, 1, 4)


## The tiles follow this from now on.
func follow(node: Node3D) -> void:
	_followed = node


## The ground stays under this wherever the player goes: a car left behind, say.
func keep(node: Node3D) -> void:
	if not _kept.has(node):
		_kept.append(node)
	_kept_poll = 0.0


## Has everything round a spot in the world before it comes back: for the start of the
## game, and for being put somewhere else. Takes a second or so.
func settle_at(at: Vector3) -> void:
	_move_centre(map.tile_of(at.x, at.z))
	while true:
		_start_jobs(true)
		if _running.is_empty():
			break
		for id: int in _running.keys():
			WorkerThreadPool.wait_for_task_completion(id)
		_running.clear()
		_take_finished()
	for tile: Dictionary in _tiles.values():
		_make_solid(tile, -1)
	_busy = true


## True once the tile under a spot has everything solid in it.
func is_solid_at(at: Vector3) -> bool:
	var tile: Dictionary = _tiles.get(map.tile_of(at.x, at.z), {})
	return not tile.is_empty() and bool(tile["solid"])


## The street names of the tiles that are in the world, for the corner map: tile -> labels.
func labels() -> Dictionary:
	var out: Dictionary = {}
	for key: Vector2i in _tiles:
		var tile: Dictionary = _tiles[key]
		if bool(tile["has_scenery"]):
			out[key] = tile["labels"]
	return out


## Has a second copy of whatever is in the world in full kept under `root`, drawn with
## these materials: "ground", "building" and "water". The corner map looks down on it.
func mirror_into(root: Node3D, materials: Dictionary) -> void:
	_mirror = root
	_mirror_materials = materials
	for tile: Dictionary in _tiles.values():
		_mirror_tile(tile)


func _process(delta: float) -> void:
	if map == null:
		return
	if _followed != null and is_instance_valid(_followed):
		var at: Vector3 = _followed.global_position
		var here: Vector2i = map.tile_of(at.x, at.z)
		if _centre == NOWHERE:
			_move_centre(here)
		elif here != _centre and not map.tile_rect(_centre).grow(GRACE).has_point(Vector2(at.x, at.z)):
			_move_centre(here)
	_kept_poll -= delta
	if _kept_poll <= 0.0:
		_kept_poll = 0.5
		if _kept_changed() and _centre != NOWHERE:
			_move_centre(_centre)
	if _followed != null and is_instance_valid(_followed) and _centre != NOWHERE:
		# Never let the player on to ground that is not there yet: if they have outrun the
		# loading, everything stops for the moment it takes.
		var where: Vector3 = _followed.global_position
		var under: Vector2i = map.tile_of(where.x, where.z)
		if bool(map.tiles.get(under, false)) and not is_solid_at(where):
			caught_up += 1
			settle_at(where)
	if not _going.is_empty():
		_clear_away(CLEAR_PER_FRAME)
	if not _busy:
		return
	var began: int = Time.get_ticks_usec()
	_take_finished()
	_start_jobs(false)
	var until: int = Time.get_ticks_usec() + SOLID_BUDGET
	var left: bool = not _running.is_empty()
	for tile: Dictionary in _order:
		if bool(tile["has_full"]) and not bool(tile["solid"]):
			if Time.get_ticks_usec() < until:
				_make_solid(tile, until)
			left = left or not bool(tile["solid"])
		elif not bool(tile["has_scenery"]) or (int(tile["want"]) >= 2 and not bool(tile["has_full"])):
			left = true
	_busy = left
	worst_ms = maxf(worst_ms, float(Time.get_ticks_usec() - began) / 1000.0)


func _exit_tree() -> void:
	# Nothing is left running on a worker when the world goes.
	for id: int in _running.keys():
		WorkerThreadPool.wait_for_task_completion(id)
	_running.clear()


# --- Which tiles ---------------------------------------------------------------------------

func _move_centre(centre: Vector2i) -> void:
	_centre = centre
	_kept_changed()
	var wanted: Dictionary = {}
	for dj: int in range(-SEEN_REACH, SEEN_REACH + 1):
		for di: int in range(-SEEN_REACH, SEEN_REACH + 1):
			var key: Vector2i = centre + Vector2i(di, dj)
			if not map.tiles.has(key):
				continue
			var near: bool = maxi(absi(di), absi(dj)) <= FULL_REACH
			wanted[key] = 2 if near and bool(map.tiles[key]) else 1
	for key: Vector2i in _kept_tiles:
		if map.tiles.has(key):
			wanted[key] = 2 if bool(map.tiles[key]) else 1
	for key: Vector2i in _tiles.keys():
		if not wanted.has(key):
			_drop(_tiles[key])
			_tiles.erase(key)
	for key: Vector2i in wanted:
		if not _tiles.has(key):
			_tiles[key] = _new_tile(key)
		var tile: Dictionary = _tiles[key]
		tile["want"] = wanted[key]
		if int(tile["want"]) < 2 and bool(tile["has_full"]):
			_drop_full(tile)
	_order = _tiles.values()
	_order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _distance(a["key"]) < _distance(b["key"]))
	_busy = true
	_count()


## Which tiles the things that must not fall are in. True if that has changed.
func _kept_changed() -> bool:
	var now: Dictionary = {}
	for node: Node3D in _kept:
		if not is_instance_valid(node) or not node.is_inside_tree():
			continue
		var at: Vector3 = node.global_position
		for corner: Vector2 in [Vector2(-1.0, -1.0), Vector2(1.0, -1.0), Vector2(-1.0, 1.0), Vector2(1.0, 1.0)]:
			now[map.tile_of(at.x + corner.x * KEEP_REACH, at.z + corner.y * KEEP_REACH)] = true
	var changed: bool = now.size() != _kept_tiles.size()
	if not changed:
		for key: Vector2i in now:
			if not _kept_tiles.has(key):
				changed = true
				break
	_kept_tiles = now
	return changed


func _new_tile(key: Vector2i) -> Dictionary:
	return {
		"key": key, "want": 0, "loading": false, "task": -1, "has_scenery": false, "has_full": false, "solid": false,
		"scenery": null, "far": null, "full": null, "mirror": null, "labels": [], "facts": {},
		"solid_buildings": [], "solid_decks": [], "waiting": [], "meshes": {},
	}


func _distance(key: Vector2i) -> int:
	if _kept_tiles.has(key):
		return 0
	return maxi(absi(key.x - _centre.x), absi(key.y - _centre.y))


func _count() -> void:
	full_count = 0
	seen_count = 0
	for tile: Dictionary in _tiles.values():
		if bool(tile["has_full"]):
			full_count += 1
		if bool(tile["has_scenery"]):
			seen_count += 1


# --- Reading and making, on the workers ------------------------------------------------------

func _start_jobs(all_at_once: bool) -> void:
	if not all_at_once and _running.size() >= _most_jobs:
		return
	for tile: Dictionary in _order:
		if bool(tile["loading"]):
			continue
		var with_scenery: bool = not bool(tile["has_scenery"])
		var with_full: bool = int(tile["want"]) >= 2 and not bool(tile["has_full"])
		if not with_scenery and not with_full:
			continue
		tile["loading"] = true
		var key: Vector2i = tile["key"]
		var id: int = WorkerThreadPool.add_task(_work.bind(MapData.tile_path(key), key, with_scenery, with_full), false, "map tile")
		_running[id] = key
		tile["task"] = id
		if not all_at_once and _running.size() >= _most_jobs:
			return


## Runs on a worker.
func _work(path: String, key: Vector2i, with_scenery: bool, with_full: bool) -> void:
	var made: Dictionary = Build.make(path, key, with_scenery, with_full, _kit)
	made["task"] = WorkerThreadPool.get_caller_task_id()
	_lock.lock()
	_finished.append(made)
	_lock.unlock()


func _take_finished() -> void:
	_lock.lock()
	var ready: Array[Dictionary] = _finished
	_finished = []
	_lock.unlock()
	for made: Dictionary in ready:
		var id: int = made["task"]
		if _running.has(id):
			WorkerThreadPool.wait_for_task_completion(id)
			_running.erase(id)
		var tile: Dictionary = _tiles.get(made["key"], {})
		if tile.is_empty() or int(tile["task"]) != id:
			continue                      # the player has gone somewhere else meanwhile
		tile["loading"] = false
		tile["task"] = -1
		tiles_read += 1
		if str(made["error"]) != "":
			push_warning(str(made["error"]))
			tile["has_scenery"] = true    # nothing to be had: do not ask again
			tile["want"] = mini(int(tile["want"]), 1)
			continue
		if made.has("scenery") and not bool(tile["has_scenery"]):
			_add_scenery(tile, made["scenery"])
		# A tile wanted in full only after this was asked for is asked for again next time round.
		if made.has("full") and int(tile["want"]) >= 2 and not bool(tile["has_full"]):
			_add_full(tile, made["full"])
	if not ready.is_empty():
		_busy = true
		_count()


# --- Into the world --------------------------------------------------------------------------

func _add_scenery(tile: Dictionary, made: Dictionary) -> void:
	var key: Vector2i = tile["key"]
	var holder: Node3D = Node3D.new()
	holder.name = "Seen_%d_%d" % [key.x, key.y]
	var buildings: Array[ArrayMesh] = made["buildings"]
	for mesh: ArrayMesh in buildings:
		holder.add_child(_instance(mesh, true))
	var decks: Array[ArrayMesh] = made["decks"]
	for mesh: ArrayMesh in decks:
		holder.add_child(_instance(mesh, true))
	if made.has("far"):
		var far: MeshInstance3D = _instance(made["far"], false)
		var material: ShaderMaterial = ShaderMaterial.new()
		material.shader = FAR_SHADER
		if made.has("far_picture"):
			material.set_shader_parameter(&"picture", ImageTexture.create_from_image(made["far_picture"]))
		far.material_override = material
		far.visible = not bool(tile["has_full"])
		holder.add_child(far)
		tile["far"] = far
	add_child(holder)
	tile["scenery"] = holder
	tile["has_scenery"] = true
	tile["labels"] = made["labels"]
	tile["solid_buildings"] = made["solid_buildings"]
	tile["solid_decks"] = made["solid_decks"]
	tile["meshes"] = {"buildings": buildings, "decks": decks}


func _add_full(tile: Dictionary, made: Dictionary) -> void:
	var key: Vector2i = tile["key"]
	var holder: Node3D = Node3D.new()
	holder.name = "Full_%d_%d" % [key.x, key.y]
	var ground: Array[ArrayMesh] = made["ground"]
	for mesh: ArrayMesh in ground:
		holder.add_child(_instance(mesh, true))
	if made["water"] != null:
		holder.add_child(_instance(made["water"], false))
	if made["paint"] != null:
		holder.add_child(_instance(made["paint"], false))
	add_child(holder)
	tile["full"] = holder
	tile["has_full"] = true
	tile["solid"] = false
	tile["facts"] = {"parking": made["parking"], "exits": made["exits"]}
	if tile["far"] != null:
		(tile["far"] as MeshInstance3D).visible = false
	# What is solid, nearest the ground first: the ground, the bridges, then the buildings.
	var waiting: Array = []
	for piece: Array in made["solid"]:
		waiting.append([_surface_name(int(piece[0])), piece[1]])
	for piece: Array in tile["solid_decks"]:
		waiting.append([_surface_name(int(piece[0])), piece[1]])
	for faces: PackedVector3Array in tile["solid_buildings"]:
		waiting.append(["building", faces])
	tile["waiting"] = waiting
	(tile["meshes"] as Dictionary)["ground"] = ground
	(tile["meshes"] as Dictionary)["water"] = made["water"]
	_mirror_tile(tile)


func _surface_name(number: int) -> String:
	return _surfaces[number] if number >= 0 and number < _surfaces.size() else "road"


static func _instance(mesh: Mesh, shadows: bool) -> MeshInstance3D:
	var node: MeshInstance3D = MeshInstance3D.new()
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


## Puts what is waiting of a tile into the physics, until `until` (a time in microseconds;
## -1 for all of it now). Each piece is a body of its own: a square of road, of pavement,
## a block of buildings.
func _make_solid(tile: Dictionary, until: int) -> void:
	if not bool(tile["has_full"]) or bool(tile["solid"]):
		return
	var waiting: Array = tile["waiting"]
	var holder: Node3D = tile["full"]
	while not waiting.is_empty():
		var piece: Array = waiting.pop_back()
		var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
		shape.set_faces(piece[1])
		var body: StaticBody3D = StaticBody3D.new()
		body.collision_layer = LAYER_WORLD
		body.collision_mask = 0
		body.set_meta(&"surface", piece[0])
		var node: CollisionShape3D = CollisionShape3D.new()
		node.shape = shape
		body.add_child(node)
		holder.add_child(body)
		if until >= 0 and Time.get_ticks_usec() >= until:
			return
	tile["solid"] = true
	tile_solid.emit(tile["key"], tile["facts"])


## Takes what has left the world to pieces, a few pieces at a time: a tile is a couple of
## hundred solid bodies, and three tiles go at once.
func _clear_away(most: int) -> void:
	var left: int = most
	while left > 0 and not _going.is_empty():
		var holder: Node = _going[_going.size() - 1]
		var count: int = holder.get_child_count()
		if count == 0:
			holder.free()
			_going.pop_back()
			continue
		var take: int = mini(count, left)
		for i: int in take:
			holder.get_child(count - 1 - i).free()
		left -= take


func _retire(node: Node) -> void:
	if node is Node3D:
		(node as Node3D).visible = false
	_going.append(node)


## Throws away, now, everything that has left the world and was waiting its turn: for a
## test that jumps about the map faster than anyone can drive.
func tidy() -> void:
	while not _going.is_empty():
		_clear_away(1 << 20)


func _drop_full(tile: Dictionary) -> void:
	if tile["full"] != null:
		_retire(tile["full"])
	if tile["mirror"] != null:
		_retire(tile["mirror"])
	tile["full"] = null
	tile["mirror"] = null
	tile["waiting"] = []
	var was_solid: bool = bool(tile["solid"])
	tile["has_full"] = false
	tile["solid"] = false
	(tile["meshes"] as Dictionary).erase("ground")
	(tile["meshes"] as Dictionary).erase("water")
	if tile["far"] != null:
		(tile["far"] as MeshInstance3D).visible = true
	if was_solid:
		tile_dropped.emit(tile["key"])


func _drop(tile: Dictionary) -> void:
	_drop_full(tile)
	if tile["scenery"] != null:
		_retire(tile["scenery"])
	tile["scenery"] = null
	tile["far"] = null
	tile["has_scenery"] = false


# --- The copy the corner map looks down on -----------------------------------------------------

func _mirror_tile(tile: Dictionary) -> void:
	if _mirror == null or not is_instance_valid(_mirror) or not bool(tile["has_full"]) or tile["mirror"] != null:
		return
	var key: Vector2i = tile["key"]
	var holder: Node3D = Node3D.new()
	holder.name = "Tile_%d_%d" % [key.x, key.y]
	var meshes: Dictionary = tile["meshes"]
	for part: String in ["ground", "decks", "buildings"]:
		var material: Material = _mirror_materials["building" if part == "buildings" else "ground"]
		for mesh: ArrayMesh in meshes.get(part, []):
			var node: MeshInstance3D = _instance(mesh, false)
			node.material_override = material
			holder.add_child(node)
	if meshes.get("water") != null:
		var water: MeshInstance3D = _instance(meshes["water"], false)
		water.material_override = _mirror_materials["water"]
		holder.add_child(water)
	_mirror.add_child(holder)
	tile["mirror"] = holder


static func _palette(colours: PackedColorArray) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	for i: int in 16:
		var c: Color = colours[i] if i < colours.size() else Color(0.5, 0.5, 0.5)
		out.append(Vector3(c.r, c.g, c.b))
	return out
