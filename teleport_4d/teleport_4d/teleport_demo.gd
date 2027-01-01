extends Node
## Demo: a placeholder "Enderman" that teleports between two spots every couple of seconds, with a
## burst where it leaves, a burst where it arrives, and a faint aura that follows it.

const SPOTS := [Vector4(-2.2, 0.0, 0.0, 0.0), Vector4(2.2, 0.0, -0.8, 0.0), Vector4(0.0, 0.0, 1.2, 0.0)]

var _body: Node4D
var _spot: int = 0
var _timer: float = 1.5


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.02, 0.02, 0.04))

	var camera := Camera4D.new()
	camera.position = Vector4(0.0, 1.8, 6.5, 0.0)
	camera.rendering_engine_name = "Cross-section"
	add_child(camera)
	camera.look_at(Vector4(0.0, 1.3, 0.0, 0.0))
	camera.make_current()

	var floor_mesh := BoxTetraMesh4D.new()
	floor_mesh.size = Vector4(40.0, 1.0, 40.0, 40.0)
	var floor_material := TetraMaterial4D.new()
	floor_material.albedo_color = Color(0.16, 0.16, 0.2)
	var floor_instance := MeshInstance4D.new()
	floor_instance.mesh = floor_mesh
	floor_instance.material_override = floor_material
	floor_instance.position = Vector4(0.0, -0.5, 0.0, 0.0)
	add_child(floor_instance)
	var light := DirectionalLight4D.new()
	add_child(light)
	light.look_at(Vector4(0.3, -1.0, -0.4, 0.2))

	# A tall dark box stands in for the Enderman.
	_body = Node4D.new()
	var mesh := BoxTetraMesh4D.new()
	mesh.size = Vector4(0.5, 2.4, 0.5, 0.5)
	var material := TetraMaterial4D.new()
	material.albedo_color = Color(0.04, 0.03, 0.06)
	var instance := MeshInstance4D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.position = Vector4(0.0, 1.2, 0.0, 0.0)
	_body.add_child(instance)
	_body.position = SPOTS[0]
	add_child(_body)

	# A faint aura that stays with it. One-shot is off, so it keeps going.
	var aura := Teleport4D.new()
	aura.one_shot = false
	aura.amount = 40
	aura.lifetime = 1.6
	aura.speed = 0.35
	aura.swirl = 1.0
	aura.particle_size = 0.05
	aura.position = Vector4(0.0, 1.3, 0.0, 0.0)
	_body.add_child(aura)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 2.2
	# Particles at the spot it leaves, and at the spot it arrives.
	var leave := _body.position + Vector4(0.0, 1.3, 0.0, 0.0)
	Teleport4D.burst(self, leave)
	_spot = (_spot + 1) % SPOTS.size()
	_body.position = SPOTS[_spot]
	Teleport4D.burst(self, _body.position + Vector4(0.0, 1.3, 0.0, 0.0))
