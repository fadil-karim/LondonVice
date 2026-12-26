extends Node3D
## A flat proving ground for measuring handling: a wide tarmac plane, a kerb, and a ramp.

const KERB_HEIGHT := 0.125


func _ready() -> void:
	_add_box(Vector3(0.0, -0.5, 0.0), Vector3(6000.0, 1.0, 6000.0), "road", Basis.IDENTITY)
	# A raised pavement off to one side, with a chamfered kerb like the map's.
	var kerb_x: float = 400.0
	_add_box(Vector3(kerb_x + 50.0, KERB_HEIGHT - 0.5, 0.0), Vector3(100.0, 1.0, 400.0), "pavement", Basis.IDENTITY)
	var chamfer: Basis = Basis(Vector3.FORWARD, deg_to_rad(-55.0))
	_add_box(Vector3(kerb_x - 0.02, KERB_HEIGHT - 0.11, 0.0), Vector3(0.2, 0.1, 400.0), "pavement", chamfer)
	# A hill: eight degrees, climbing towards -Z, far from everything else.
	var slope: Basis = Basis(Vector3.RIGHT, deg_to_rad(8.0))
	_add_box(Vector3(-600.0, -0.5, 0.0) + slope * Vector3(0.0, 0.0, -100.0), Vector3(40.0, 1.0, 200.0), "road", slope)


func _add_box(at: Vector3, size: Vector3, surface: String, basis: Basis) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.set_meta("surface", surface)
	var shape: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	body.transform = Transform3D(basis, at)
	add_child(body)
	var mesh: MeshInstance3D = MeshInstance3D.new()
	var box_mesh: BoxMesh = BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	var material: StandardMaterial3D = StandardMaterial3D.new()
	material.albedo_color = Color(0.25, 0.26, 0.27) if surface == "road" else Color(0.55, 0.54, 0.5)
	mesh.material_override = material
	body.add_child(mesh)
