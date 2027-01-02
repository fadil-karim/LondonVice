extends RefCounted
## One tile of the map, made ready for the game: its file read, its meshes made and the
## triangles that are solid picked out.
##
## All of it runs on a worker thread, so nothing here touches the scene. What comes back
## is handed to tiles.gd, which puts it in the world a little at a time. What the arrays
## in a tile file are is in tools/map/tile.py.

const TileFile := preload("res://src/world/tile_file.gd")

## A tile's ground is this many 8 m cells across.
const CELLS := 64
const CELL := 8.0
## Paint lies this far above the road it is on.
const PAINT_LIFT := 0.02
## How a mesh's extra numbers are packed: four small whole numbers, or four real ones.
const PACKED_SMALL: int = Mesh.ARRAY_CUSTOM_RGBA8_SNORM << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
const PACKED_REAL: int = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT


## The parts of the far-off ground that are the same for every tile: where each point is
## on the tile's picture, and how the points join up. Each 8 m cell is two triangles, cut
## from its south-west corner to its north-east one, as the ground itself is.
static func far_grid() -> Dictionary:
	var side: int = CELLS + 1
	var uv: PackedVector2Array = PackedVector2Array()
	uv.resize(side * side)
	for b: int in side:
		for a: int in side:
			uv[b * side + a] = Vector2(float(a) / float(CELLS), 1.0 - float(b) / float(CELLS))
	var index: PackedInt32Array = PackedInt32Array()
	index.resize(CELLS * CELLS * 6)
	var i: int = 0
	for b: int in CELLS:
		for a: int in CELLS:
			var sw: int = b * side + a
			var nw: int = sw + side
			index[i] = sw
			index[i + 1] = nw
			index[i + 2] = nw + 1
			index[i + 3] = sw
			index[i + 4] = nw + 1
			index[i + 5] = sw + 1
			i += 6
	return {"uv": uv, "index": index}


## Reads a tile and makes what was asked for of it. `kit` is what every tile shares: the
## materials, the far grid and the colours of paint. Comes back with "error" set if the
## file could not be read.
static func make(path: String, key: Vector2i, with_scenery: bool, with_full: bool, kit: Dictionary) -> Dictionary:
	var out: Dictionary = {"key": key, "error": ""}
	var file: RefCounted = TileFile.open(path)
	if file == null:
		out["error"] = "cannot read " + path
		return out
	var about: Dictionary = file.get(&"about")
	var data: Variant = file.call(&"json", "data")
	var facts: Dictionary = data if data is Dictionary else {}
	if with_scenery:
		var scenery: Dictionary = {"labels": facts.get("labels", [])}
		_buildings(file, kit["building"], scenery)
		scenery["decks"] = _meshes(file, "d_", kit["ground"])
		scenery["solid_decks"] = _solid(file, "d_")
		_far(file, about, kit["far_grid"], scenery)
		out["scenery"] = scenery
	if with_full and file.call(&"has", "g_pos"):
		var full: Dictionary = {
			"ground": _meshes(file, "g_", kit["ground"]),
			"solid": _solid(file, "g_"),
			"water": _water(file, kit["water"]),
			"paint": _paint(file, kit["paint_colours"], kit["paint"]),
			"parking": facts.get("parking", []),
			"exits": facts.get("exits", []),
		}
		out["full"] = full
	return out


## The ground, or the decks of bridges: one mesh for each 256 m square.
static func _meshes(file: RefCounted, prefix: String, material: Material) -> Array[ArrayMesh]:
	var out: Array[ArrayMesh] = []
	if int(file.call(&"rows", prefix + "pos")) == 0:
		return out
	var pos: PackedByteArray = file.call(&"bytes", prefix + "pos")
	var attr: PackedByteArray = file.call(&"bytes", prefix + "attr")
	var index: PackedByteArray = file.call(&"bytes", prefix + "index")
	var chunks: PackedInt32Array = file.call(&"ints", prefix + "chunks")
	for c: int in range(0, chunks.size(), 6):
		var first: int = chunks[c + 2]
		var points: int = chunks[c + 3]
		var first_index: int = chunks[c + 4]
		var indices: int = chunks[c + 5]
		if points == 0 or indices == 0:
			continue
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pos.slice(first * 12, (first + points) * 12).to_vector3_array()
		# normal east and south, the kind of surface, and whether it faces down: the shader
		# makes the normal and the colour from these
		arrays[Mesh.ARRAY_CUSTOM0] = attr.slice(first * 4, (first + points) * 4)
		arrays[Mesh.ARRAY_INDEX] = index.slice(first_index * 4, (first_index + indices) * 4).to_int32_array()
		var mesh: ArrayMesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, PACKED_SMALL)
		mesh.surface_set_material(0, material)
		out.append(mesh)
	return out


## What is solid of the ground or the decks: for each 64 m square and each kind of surface
## in it, the triangles, three points each. Comes back as [surface number, points] pairs.
static func _solid(file: RefCounted, prefix: String) -> Array:
	var out: Array = []
	if int(file.call(&"rows", prefix + "solid")) == 0:
		return out
	var pos: PackedVector3Array = file.call(&"points", prefix + "pos")
	var index: PackedInt32Array = file.call(&"ints", prefix + "index")
	var chunks: PackedInt32Array = file.call(&"ints", prefix + "chunks")
	var solid: PackedInt32Array = file.call(&"ints", prefix + "solid")
	for s: int in range(0, solid.size(), 6):
		var chunk: int = solid[s] * 6
		var first: int = chunks[chunk + 2]
		var at: int = chunks[chunk + 4] + solid[s + 4] * 3
		var count: int = solid[s + 5] * 3
		if count == 0:
			continue
		var faces: PackedVector3Array = PackedVector3Array()
		faces.resize(count)
		for k: int in count:
			faces[k] = pos[first + index[at + k]]
		out.append([solid[s + 3], faces])
	return out


static func _water(file: RefCounted, material: Material) -> ArrayMesh:
	if int(file.call(&"rows", "w_pos")) == 0 or int(file.call(&"rows", "w_index")) == 0:
		return null
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = file.call(&"points", "w_pos")
	arrays[Mesh.ARRAY_INDEX] = file.call(&"ints", "w_index")
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh


## Road paint. Lines come as the points along their middle and a width, and are laid out
## here as ribbons; arrows, crossings and the like come as triangles already.
static func _paint(file: RefCounted, colours: PackedColorArray, material: Material) -> ArrayMesh:
	var line_pts: PackedVector3Array = file.call(&"points", "m_line_pts")
	var line_n: PackedInt32Array = file.call(&"ints", "m_line_n")
	var line_w: PackedFloat32Array = file.call(&"floats", "m_line_w")
	var line_c: PackedByteArray = file.call(&"bytes", "m_line_c")
	var tri_pts: PackedVector3Array = file.call(&"points", "m_tri_pts")
	var tri_c: PackedByteArray = file.call(&"bytes", "m_tri_c")
	var points: int = tri_pts.size()
	var indices: int = tri_pts.size()
	for n: int in line_n:
		points += n * 2
		indices += maxi(n - 1, 0) * 6
	if indices == 0:
		return null
	var verts: PackedVector3Array = PackedVector3Array()
	verts.resize(points)
	var tint: PackedColorArray = PackedColorArray()
	tint.resize(points)
	var index: PackedInt32Array = PackedInt32Array()
	index.resize(indices)
	var lift: Vector3 = Vector3(0.0, PAINT_LIFT, 0.0)
	var v: int = 0
	var i: int = 0
	var p: int = 0
	for l: int in line_n.size():
		var n: int = line_n[l]
		var half: float = line_w[l] * 0.5
		var colour: Color = colours[mini(line_c[l], colours.size() - 1)]
		for k: int in n:
			var here: Vector3 = line_pts[p + k]
			var before: Vector2 = Vector2.ZERO
			var after: Vector2 = Vector2.ZERO
			if k > 0:
				var a: Vector3 = line_pts[p + k - 1]
				before = Vector2(here.x - a.x, here.z - a.z).normalized()
			if k < n - 1:
				var b: Vector3 = line_pts[p + k + 1]
				after = Vector2(b.x - here.x, b.z - here.z).normalized()
			if k == 0:
				before = after
			if k == n - 1:
				after = before
			# To the left of the way the line runs, before this point and after it. At a
			# bend the ribbon's edge is where the two meet, within reason.
			var left_before: Vector2 = Vector2(before.y, -before.x)
			var side: Vector2 = left_before + Vector2(after.y, -after.x)
			var length: float = side.length()
			if length < 1.0e-6:
				side = left_before
			else:
				side /= length
				side /= clampf(side.dot(left_before), 0.35, 1.0)
			var off: Vector3 = Vector3(side.x * half, 0.0, side.y * half)
			verts[v] = here + off + lift
			verts[v + 1] = here - off + lift
			tint[v] = colour
			tint[v + 1] = colour
			if k < n - 1:
				index[i] = v
				index[i + 1] = v + 2
				index[i + 2] = v + 3
				index[i + 3] = v
				index[i + 4] = v + 3
				index[i + 5] = v + 1
				i += 6
			v += 2
		p += n
	for k: int in tri_pts.size():
		verts[v] = tri_pts[k] + lift
		@warning_ignore("integer_division")
		tint[v] = colours[mini(tri_c[k / 3], colours.size() - 1)]
		index[i] = v
		v += 1
		i += 1
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = tint
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh


## The ground as it is drawn from too far off to be drawn in full: the 8 m grid of
## heights, with a small picture of the ground laid over it.
static func _far(file: RefCounted, about: Dictionary, grid: Dictionary, out: Dictionary) -> void:
	var heights: PackedFloat32Array = file.call(&"floats", "heights_far" if bool(file.call(&"has", "heights_far")) else "heights")
	var side: int = CELLS + 1
	if heights.size() != side * side:
		return
	var x0: float = float(about["x0"])
	var z_south: float = float(about["z0"]) + float(about["size"])
	var verts: PackedVector3Array = PackedVector3Array()
	verts.resize(side * side)
	var normals: PackedVector3Array = PackedVector3Array()
	normals.resize(side * side)
	for b: int in side:
		var row: int = b * side
		var north: int = mini(b + 1, CELLS) * side
		var south: int = maxi(b - 1, 0) * side
		var z: float = z_south - float(b) * CELL
		for a: int in side:
			verts[row + a] = Vector3(x0 + float(a) * CELL, heights[row + a], z)
			var east: int = mini(a + 1, CELLS)
			var west: int = maxi(a - 1, 0)
			var rise_east: float = (heights[row + east] - heights[row + west]) / (float(east - west) * CELL)
			var rise_north: float = (heights[north + a] - heights[south + a]) / (float(mini(b + 1, CELLS) - maxi(b - 1, 0)) * CELL)
			normals[row + a] = Vector3(-rise_east, 1.0, rise_north).normalized()
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = grid["uv"]
	arrays[Mesh.ARRAY_INDEX] = grid["index"]
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	out["far"] = mesh
	var picture: PackedByteArray = file.call(&"bytes", "far")
	var across: int = roundi(sqrt(float(picture.size()) / 3.0))
	if across > 0 and across * across * 3 == picture.size():
		var image: Image = Image.create_from_data(across, across, false, Image.FORMAT_RGB8, picture)
		image.generate_mipmaps()
		out["far_picture"] = image


## The buildings a tile owns: walls and roofs for each 256 m square, made from the tables
## in the file, and the same triangles again for each 128 m square they are solid in.
## What the shader is given at each point is set out at the top of building.gdshader.
static func _buildings(file: RefCounted, material: Material, out: Dictionary) -> void:
	var meshes: Array[ArrayMesh] = []
	var solid: Array[PackedVector3Array] = []
	out["buildings"] = meshes
	out["solid_buildings"] = solid
	if int(file.call(&"rows", "b_units")) == 0:
		return
	var units: PackedFloat32Array = file.call(&"floats", "b_units")
	var spans: PackedInt32Array = file.call(&"ints", "b_spans")
	var cells: PackedInt32Array = file.call(&"ints", "b_cells")
	var walls: PackedFloat32Array = file.call(&"floats", "b_walls")
	var roof_xz: PackedVector2Array = file.call(&"flat_points", "b_roof_xz")
	var roof_tri: PackedInt32Array = file.call(&"ints", "b_roof_tri")
	var chunks: PackedInt32Array = file.call(&"ints", "b_chunks")
	for c: int in range(0, chunks.size(), 4):
		var first: int = chunks[c + 2]
		var last: int = first + chunks[c + 3]
		var points: int = 0
		var indices: int = 0
		for u: int in range(first, last):
			var sides: int = 2 if units[u * 16 + 15] > 0.5 else 1
			points += spans[u * 6 + 1] * 4 + spans[u * 6 + 3] * sides
			indices += spans[u * 6 + 1] * 6 + spans[u * 6 + 5] * 3 * sides
		if indices == 0:
			continue
		var pos: PackedVector3Array = PackedVector3Array()
		pos.resize(points)
		var normal: PackedVector3Array = PackedVector3Array()
		normal.resize(points)
		var uv: PackedVector2Array = PackedVector2Array()
		uv.resize(points)
		var uv2: PackedVector2Array = PackedVector2Array()
		uv2.resize(points)
		var colour: PackedColorArray = PackedColorArray()
		colour.resize(points)
		var custom: PackedFloat32Array = PackedFloat32Array()
		custom.resize(points * 4)
		var index: PackedInt32Array = PackedInt32Array()
		index.resize(indices)
		var v: int = 0
		var i: int = 0
		var u: int = first
		while u < last:
			# The units come sorted by the square they are solid in: one run of them at a time.
			var cell_east: int = cells[u * 2]
			var cell_north: int = cells[u * 2 + 1]
			var run_end: int = u
			var corners: int = 0
			while run_end < last and cells[run_end * 2] == cell_east and cells[run_end * 2 + 1] == cell_north:
				var both: int = 2 if units[run_end * 16 + 15] > 0.5 else 1
				corners += spans[run_end * 6 + 1] * 6 + spans[run_end * 6 + 5] * 3 * both
				run_end += 1
			var faces: PackedVector3Array = PackedVector3Array()
			faces.resize(corners)
			var f: int = 0
			while u < run_end:
				var r: int = u * 16
				var s: int = u * 6
				var base_y: float = units[r]
				var low: float = units[r + 1]
				var top: float = units[r + 2]
				var ground_floor: float = units[r + 5]
				var floor_height: float = units[r + 6]
				var seed_number: float = units[r + 7]
				var wall_colour: Color = Color(units[r + 9], units[r + 10], units[r + 11], units[r + 8])
				var under: bool = units[r + 15] > 0.5
				# How far above the pavement a wall's foot and top are. A part that begins
				# above the street counts its floors from where it begins.
				var foot_v: float = 0.0 if under else low - base_y
				var top_v: float = top - (low if under else base_y)
				var bays: Vector2 = Vector2(units[r + 3], units[r + 4])
				for w: int in range(spans[s] * 7, (spans[s] + spans[s + 1]) * 7, 7):
					var a_low: Vector3 = Vector3(walls[w], low, walls[w + 1])
					var b_low: Vector3 = Vector3(walls[w + 2], low, walls[w + 3])
					var a_top: Vector3 = Vector3(a_low.x, top, a_low.z)
					var b_top: Vector3 = Vector3(b_low.x, top, b_low.z)
					var outward: Vector3 = Vector3(a_low.z - b_low.z, 0.0, b_low.x - a_low.x).normalized()
					pos[v] = a_low
					pos[v + 1] = a_top
					pos[v + 2] = b_top
					pos[v + 3] = b_low
					uv[v] = Vector2(walls[w + 4], foot_v)
					uv[v + 1] = Vector2(walls[w + 4], top_v)
					uv[v + 2] = Vector2(walls[w + 5], top_v)
					uv[v + 3] = Vector2(walls[w + 5], foot_v)
					var kind: float = walls[w + 6]
					for corner: int in 4:
						normal[v + corner] = outward
						uv2[v + corner] = bays
						colour[v + corner] = wall_colour
						var q: int = (v + corner) * 4
						custom[q] = ground_floor
						custom[q + 1] = floor_height
						custom[q + 2] = seed_number
						custom[q + 3] = kind
					index[i] = v
					index[i + 1] = v + 1
					index[i + 2] = v + 2
					index[i + 3] = v
					index[i + 4] = v + 2
					index[i + 5] = v + 3
					faces[f] = a_low
					faces[f + 1] = a_top
					faces[f + 2] = b_top
					faces[f + 3] = a_low
					faces[f + 4] = b_top
					faces[f + 5] = b_low
					v += 4
					i += 6
					f += 6
				# The roof, and for a part that begins above the street its underside too.
				var roof_first: int = spans[s + 2]
				var roof_points: int = spans[s + 3]
				var tri_first: int = spans[s + 4] * 3
				var tri_corners: int = spans[s + 5] * 3
				var roof_colour: Color = Color(units[r + 12], units[r + 13], units[r + 14], 0.0)
				var under_colour: Color = Color(wall_colour.r * 0.7, wall_colour.g * 0.7, wall_colour.b * 0.7, 0.0)
				for side: int in (2 if under else 1):
					var y: float = top if side == 0 else low
					for k: int in roof_points:
						var at: Vector2 = roof_xz[roof_first + k]
						pos[v + k] = Vector3(at.x, y, at.y)
						normal[v + k] = Vector3.UP if side == 0 else Vector3.DOWN
						uv[v + k] = at
						uv2[v + k] = bays
						colour[v + k] = roof_colour if side == 0 else under_colour
						var q: int = (v + k) * 4
						custom[q] = ground_floor
						custom[q + 1] = floor_height
						custom[q + 2] = seed_number
						custom[q + 3] = 2.0 if side == 0 else 3.0
					for k: int in range(0, tri_corners, 3):
						var t0: int = v + roof_tri[tri_first + k]
						var t1: int = v + roof_tri[tri_first + k + (1 if side == 0 else 2)]
						var t2: int = v + roof_tri[tri_first + k + (2 if side == 0 else 1)]
						index[i] = t0
						index[i + 1] = t1
						index[i + 2] = t2
						faces[f] = pos[t0]
						faces[f + 1] = pos[t1]
						faces[f + 2] = pos[t2]
						i += 3
						f += 3
					v += roof_points
				u += 1
			if corners > 0:
				solid.append(faces)
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = pos
		arrays[Mesh.ARRAY_NORMAL] = normal
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		arrays[Mesh.ARRAY_COLOR] = colour
		arrays[Mesh.ARRAY_CUSTOM0] = custom
		arrays[Mesh.ARRAY_INDEX] = index
		var mesh: ArrayMesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, PACKED_REAL)
		mesh.surface_set_material(0, material)
		meshes.append(mesh)
