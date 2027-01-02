extends RefCounted
## Finds a way through the streets from one point to another, as a line to follow.
##
## It prefers ordinary roads driven the legal way. Pedestrian streets, service ways,
## streets barely wider than a car and going the wrong way up a one-way street are allowed
## but count as much longer, so a route always exists and is sensible when it can be. It
## works on the road network as map_data.gd holds it: plain arrays, a hundred thousand
## streets of them.

const MapData := preload("res://src/world/map_data.gd")

const PEDESTRIAN_COST := 2.5
const WRONG_WAY_COST := 8.0
## Yards, delivery ways and car park aisles: a driver going somewhere keeps off them.
const SERVICE_COST := 3.0
## A street narrower than this is a squeeze for a car, and counts as that much longer.
const NARROW := 4.2
const NARROW_COST := 2.0
## A junction this far above or below the height asked for is passed over for a nearer
## one on the level: the street under a bridge, not the bridge.
const LEVEL := 3.0

var _map: MapData = null
var _service: int = -1
# 1 for each junction that two or more proper roads meet at: somewhere a route can start,
# end or be made to pass through.
var _on_a_road: PackedByteArray = PackedByteArray()
# The junctions still to be looked at, cheapest first: a heap of [cost so far + distance
# still to go, junction].
var _heap_cost: PackedFloat32Array = PackedFloat32Array()
var _heap_node: PackedInt32Array = PackedInt32Array()


func setup(map: RefCounted) -> void:
	_map = map
	_service = _map.classes.find("service")
	var link_at: PackedInt32Array = _map.link_at
	var link_edge: PackedInt32Array = _map.link_edge
	var edge_info: PackedInt32Array = _map.edge_info
	_on_a_road.resize(_map.node_pos.size())
	for node: int in _on_a_road.size():
		var roads: int = 0
		for l: int in range(link_at[node], link_at[node + 1]):
			var edge: int = link_edge[l]
			if edge_info[edge * 4] == MapData.KIND_ROAD and edge_info[edge * 4 + 2] != _service:
				roads += 1
		_on_a_road[node] = 1 if roads >= 2 else 0


## The junction nearest to `at` that is on a proper road: not a footpath, a pedestrian
## square, a service yard or the end of a dead end.
func nearest_node(at: Vector3) -> int:
	var best: int = -1
	var best_distance: float = INF
	var pos: PackedVector3Array = _map.node_pos
	for i: int in pos.size():
		if _on_a_road[i] == 0:
			continue
		var p: Vector3 = pos[i]
		var dx: float = p.x - at.x
		var dz: float = p.z - at.z
		var d: float = dx * dx + dz * dz
		if d >= best_distance:
			continue
		var off_level: float = maxf(absf(p.y - at.y) - LEVEL, 0.0) * 4.0
		d += off_level * off_level
		if d < best_distance:
			best_distance = d
			best = i
	return best


## A line of points along the streets from near `from` to near `to`, or empty if there is
## no way. Points are a few metres apart at most, so curves are followed closely.
func find(from: Vector3, to: Vector3) -> PackedVector3Array:
	var start: int = nearest_node(from)
	var goal: int = nearest_node(to)
	if start < 0 or goal < 0:
		return PackedVector3Array()
	var pos: PackedVector3Array = _map.node_pos
	var edge_ab: PackedInt32Array = _map.edge_ab
	var edge_info: PackedInt32Array = _map.edge_info
	var edge_len: PackedFloat32Array = _map.edge_len
	var edge_width: PackedFloat32Array = _map.edge_width
	var link_at: PackedInt32Array = _map.link_at
	var link_edge: PackedInt32Array = _map.link_edge
	var count: int = pos.size()
	var cost: PackedFloat32Array = PackedFloat32Array()
	cost.resize(count)
	cost.fill(INF)
	var came_edge: PackedInt32Array = PackedInt32Array()
	came_edge.resize(count)
	came_edge.fill(-1)
	var done: PackedByteArray = PackedByteArray()
	done.resize(count)
	var target: Vector3 = pos[goal]
	cost[start] = 0.0
	_heap_cost.clear()
	_heap_node.clear()
	_push(pos[start].distance_to(target), start)
	while not _heap_node.is_empty():
		var here: int = _pop()
		if done[here] == 1:
			continue
		done[here] = 1
		if here == goal:
			break
		for l: int in range(link_at[here], link_at[here + 1]):
			var edge: int = link_edge[l]
			var forward: bool = edge_ab[edge * 2] == here
			var next: int = edge_ab[edge * 2 + 1] if forward else edge_ab[edge * 2]
			if done[next] == 1:
				continue
			var step: float = edge_len[edge]
			if edge_info[edge * 4] != MapData.KIND_ROAD:
				step *= PEDESTRIAN_COST
			if edge_info[edge * 4 + 2] == _service:
				step *= SERVICE_COST
			if edge_width[edge] < NARROW:
				step *= NARROW_COST
			if edge_info[edge * 4 + 1] == 1 and not forward:
				step *= WRONG_WAY_COST
			var so_far: float = cost[here] + step
			if so_far < cost[next]:
				cost[next] = so_far
				came_edge[next] = edge
				_push(so_far + pos[next].distance_to(target), next)
	if came_edge[goal] < 0 and goal != start:
		return PackedVector3Array()

	# Walk back from the goal collecting each street's points the right way round.
	var legs: Array[PackedVector3Array] = []
	var at: int = goal
	while at != start:
		var edge: int = came_edge[at]
		var points: PackedVector3Array = _map.edge_points(edge)
		var forward: bool = edge_ab[edge * 2 + 1] == at
		if not forward:
			points.reverse()
		legs.append(points)
		at = edge_ab[edge * 2] if forward else edge_ab[edge * 2 + 1]
	legs.reverse()
	var line: PackedVector3Array = PackedVector3Array()
	for points: PackedVector3Array in legs:
		for point: Vector3 in points:
			if line.is_empty() or line[line.size() - 1].distance_to(point) > 0.05:
				line.append(point)
	return _fill_in(line, 4.0)


## One line through several stops in turn, or empty if there is no way between two of
## them. No point is given twice where two legs meet: a corner that has a point doubled at
## it cannot be measured by what follows the line.
func through(stops: Array[Vector3]) -> PackedVector3Array:
	var line: PackedVector3Array = PackedVector3Array()
	for i: int in stops.size() - 1:
		var leg: PackedVector3Array = find(stops[i], stops[i + 1])
		if leg.is_empty():
			return PackedVector3Array()
		for point: Vector3 in leg:
			if line.is_empty() or line[line.size() - 1].distance_to(point) > 0.05:
				line.append(point)
	return line


## The tiles of the map a line passes through or near.
func tiles_along(line: PackedVector3Array, reach: float = 12.0) -> Array[Vector2i]:
	var seen: Dictionary = {}
	for point: Vector3 in line:
		for corner: Vector2 in [Vector2(-1.0, -1.0), Vector2(1.0, -1.0), Vector2(-1.0, 1.0), Vector2(1.0, 1.0)]:
			seen[_map.tile_of(point.x + corner.x * reach, point.z + corner.y * reach)] = true
	var out: Array[Vector2i] = []
	out.assign(seen.keys())
	return out


func _push(value: float, node: int) -> void:
	var i: int = _heap_node.size()
	_heap_cost.append(value)
	_heap_node.append(node)
	while i > 0:
		@warning_ignore("integer_division")
		var parent: int = (i - 1) / 2
		if _heap_cost[parent] <= value:
			break
		_heap_cost[i] = _heap_cost[parent]
		_heap_node[i] = _heap_node[parent]
		i = parent
	_heap_cost[i] = value
	_heap_node[i] = node


func _pop() -> int:
	var top: int = _heap_node[0]
	var last: int = _heap_node.size() - 1
	var value: float = _heap_cost[last]
	var node: int = _heap_node[last]
	_heap_cost.resize(last)
	_heap_node.resize(last)
	if last > 0:
		var i: int = 0
		while true:
			var child: int = i * 2 + 1
			if child >= last:
				break
			if child + 1 < last and _heap_cost[child + 1] < _heap_cost[child]:
				child += 1
			if _heap_cost[child] >= value:
				break
			_heap_cost[i] = _heap_cost[child]
			_heap_node[i] = _heap_node[child]
			i = child
		_heap_cost[i] = value
		_heap_node[i] = node
	return top


## Adds points so that no two are further apart than `spacing`.
static func _fill_in(line: PackedVector3Array, spacing: float) -> PackedVector3Array:
	var out: PackedVector3Array = PackedVector3Array()
	for i: int in line.size():
		if i > 0:
			var gap: float = line[i - 1].distance_to(line[i])
			var extra: int = int(gap / spacing)
			for k: int in range(1, extra + 1):
				out.append(line[i - 1].lerp(line[i], float(k) / float(extra + 1)))
		out.append(line[i])
	return out
