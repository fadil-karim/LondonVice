extends Node
## Builds the Soho world without a player and reports on what is in it. A quick check
## that parked vehicles stand on the road and stay asleep, and that the cordon is built.
##
##   godot --headless --path . --fixed-fps 120 res://tests/probe_world.tscn

const World := preload("res://src/world/world.gd")


func _ready() -> void:
	var world: Node3D = World.new()
	add_child(world)
	world.call(&"build", false)
	for i: int in 240:
		await get_tree().physics_frame
	var parked: Node3D = world.get(&"parked")
	var awake: int = 0
	var lowest: float = INF
	var highest: float = -INF
	var moved: float = 0.0
	var tilted: int = 0
	for body: Node in parked.get_children():
		var rigid: RigidBody3D = body
		if not rigid.sleeping:
			awake += 1
		lowest = minf(lowest, rigid.global_position.y)
		highest = maxf(highest, rigid.global_position.y)
		moved = maxf(moved, rigid.linear_velocity.length())
		if rigid.global_transform.basis.y.y < 0.995:
			tilted += 1
		if rigid.global_position.y > 0.2 or rigid.global_transform.basis.y.y < 0.995:
			print("  odd one at ", rigid.global_position.snappedf(0.01), " up.y ", snappedf(rigid.global_transform.basis.y.y, 0.001), " street ", (world.get(&"map") as RefCounted).call(&"street_at", rigid.global_position))
	print("parked: ", parked.get_child_count(), " awake after 2 s: ", awake, " lowest y: ", snappedf(lowest, 0.001), " highest y: ", snappedf(highest, 0.001), " fastest: ", snappedf(moved, 0.001), " m/s, tilted: ", tilted)
	var cordon: Node3D = world.get(&"cordon")
	print("cordon nodes: ", cordon.get_child_count(), " exits: ", (cordon.get(&"exits") as Array).size(), " patrol cars: ", (cordon.get(&"_beacons") as Array).size())
	var map: RefCounted = world.get(&"map")
	print("street at spawn: ", map.call(&"street_at", (world.call(&"spawn_transform") as Transform3D).origin))
	get_tree().quit(0)
