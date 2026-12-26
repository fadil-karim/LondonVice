extends RefCounted
## Finds a way through the streets from one point to another, as a line to follow.
##
## It prefers ordinary roads driven the legal way. Pedestrian streets and going the wrong
## way up a one-way street are allowed but count as much longer, so a route always exists
## and is sensible when it can be.

const PEDESTRIAN_COST := 2.5
const WRONG_WAY_COST := 8.0

var _nodes: Array = []
var _edges: Array = []
## For each node: an array of [edge index, node at the far end, true if travelling a to b].
var _links: Array = []


func setup(map: RefCounted) -> void:
	_nodes = map.get(&"nodes")
	_edges = map.get(&"edges")
	_links.clear()
	_links.resize(_nodes.size())
	for i: int in _nodes.size():
		_links[i] = []
	for e: int in _edges.size():
		var edge: Dictionary = _edges[e]
		if str(edge.get("kind", "road")) == "footway":
			continue
		var a: int = int(edge["a"])
		var b: int = int(edge["b"])
		(_links[a] as Array).append([e, b, true])
		(_links[b] as Array).append([e, a, false])


## The junction nearest to `at` that is on a proper street: not a footpath, a service
## yard or the end of a dead end.
func nearest_node(at: Vector3) -> int:
	var best: int = -1
	var best_distance: float = INF
	for i: int in _nodes.size():
		var streets: int = 0
		for link: Array in _links[i]:
			var edge: Dictionary = _edges[int(link[0])]
			if str(edge.get("kind", "road")) == "road" and str(edge.get("class", "")) != "service":
				streets += 1
		if streets < 2:
			continue
		var node: Dictionary = _nodes[i]
		var d: float = Vector2(float(node["x"]) - at.x, float(node["z"]) - at.z).length_squared()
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
	var cost: PackedFloat32Array = PackedFloat32Array()
	cost.resize(_nodes.size())
	cost.fill(INF)
	var came_edge: PackedInt32Array = PackedInt32Array()
	came_edge.resize(_nodes.size())
	came_edge.fill(-1)
	var came_node: PackedInt32Array = PackedInt32Array()
	came_node.resize(_nodes.size())
	came_node.fill(-1)
	var done: PackedByteArray = PackedByteArray()
	done.resize(_nodes.size())
	cost[start] = 0.0
	var open: Array[int] = [start]
	while not open.is_empty():
		# Small network: picking the cheapest open junction by looking at them all is fine.
		var pick: int = 0
		for i: int in open.size():
			if cost[open[i]] < cost[open[pick]]:
				pick = i
		var here: int = open[pick]
		open.remove_at(pick)
		if done[here] == 1:
			continue
		done[here] = 1
		if here == goal:
			break
		for link: Array in _links[here]:
			var edge: Dictionary = _edges[int(link[0])]
			var next: int = int(link[1])
			if done[next] == 1:
				continue
			var step: float = _length(edge)
			if str(edge.get("kind", "road")) != "road":
				step *= PEDESTRIAN_COST
			if int(edge.get("oneway", 0)) == 1 and not bool(link[2]):
				step *= WRONG_WAY_COST
			if cost[here] + step < cost[next]:
				cost[next] = cost[here] + step
				came_edge[next] = int(link[0])
				came_node[next] = here
				open.append(next)
	if came_edge[goal] < 0 and goal != start:
		return PackedVector3Array()

	# Walk back from the goal collecting each street's points the right way round.
	var legs: Array = []
	var at: int = goal
	while at != start:
		var edge: Dictionary = _edges[came_edge[at]]
		var pts: Array = (edge["pts"] as Array).duplicate()
		if int(edge["b"]) != at:
			pts.reverse()
		legs.push_front(pts)
		at = came_node[at]
	var line: PackedVector3Array = PackedVector3Array()
	for pts: Array in legs:
		for p: Array in pts:
			var point: Vector3 = Vector3(float(p[0]), float(p[1]), float(p[2]))
			if line.is_empty() or line[line.size() - 1].distance_to(point) > 0.05:
				line.append(point)
	return _fill_in(line, 4.0)


static func _length(edge: Dictionary) -> float:
	var pts: Array = edge["pts"]
	var total: float = 0.0
	for i: int in pts.size() - 1:
		total += Vector2(float(pts[i + 1][0]) - float(pts[i][0]), float(pts[i + 1][2]) - float(pts[i][2])).length()
	return total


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
