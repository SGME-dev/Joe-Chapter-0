extends Node
## Demo: a steady plume of smoke, and a puff of smoke every few seconds from somewhere else.

var _time: float = 0.0
var _next_puff: float = 1.0
var _side: float = 1.0


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.45, 0.55, 0.7))

	var camera := Camera4D.new()
	camera.position = Vector4(0.0, 2.2, 6.0, 0.0)
	camera.rendering_engine_name = "Cross-section"
	add_child(camera)
	camera.look_at(Vector4(0.0, 1.5, 0.0, 0.0))
	camera.make_current()

	var floor_mesh := BoxTetraMesh4D.new()
	floor_mesh.size = Vector4(40.0, 1.0, 40.0, 40.0)
	var floor_material := TetraMaterial4D.new()
	floor_material.albedo_color = Color(0.3, 0.32, 0.3)
	var floor_instance := MeshInstance4D.new()
	floor_instance.mesh = floor_mesh
	floor_instance.material_override = floor_material
	floor_instance.position = Vector4(0.0, -0.5, 0.0, 0.0)
	add_child(floor_instance)
	var light := DirectionalLight4D.new()
	add_child(light)
	light.look_at(Vector4(0.3, -1.0, -0.4, 0.2))

	var plume := Smoke4D.new()
	plume.wind = Vector4(0.3, 0.0, 0.0, 0.0)
	add_child(plume)


func _process(delta: float) -> void:
	_time += delta
	if _time >= _next_puff:
		_next_puff = _time + 2.5
		_side = -_side
		var puff := Smoke4D.new()
		puff.one_shot = true
		puff.free_when_done = true
		puff.amount = 30
		puff.lifetime = 2.5
		puff.rise_speed = 0.8
		puff.spread = 0.9
		puff.start_size = 0.2
		puff.end_size = 0.9
		puff.ember = 1.5
		puff.position = Vector4(_side * 2.2, 0.0, 0.0, 0.0)
		add_child(puff)
