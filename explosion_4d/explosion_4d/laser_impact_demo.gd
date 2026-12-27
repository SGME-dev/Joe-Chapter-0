extends Node
## Demo: a laser beam burning a floor. The beam sweeps slowly, so the spot drags across the floor.

var _impact: LaserImpact4D
var _beam: MeshInstance4D
var _time: float = 0.0
const SOURCE := Vector4(-3.0, 4.5, -2.0, 0.0)


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.02, 0.022, 0.035))

	var camera := Camera4D.new()
	camera.position = Vector4(0.0, 2.6, 5.0, 0.0)
	camera.rendering_engine_name = "Cross-section"
	add_child(camera)
	camera.look_at(Vector4(0.0, 0.2, 0.0, 0.0))
	camera.make_current()

	var floor_mesh := BoxTetraMesh4D.new()
	floor_mesh.size = Vector4(40.0, 1.0, 40.0, 40.0)
	var floor_material := TetraMaterial4D.new()
	floor_material.albedo_color = Color(0.27, 0.26, 0.28)
	var floor_instance := MeshInstance4D.new()
	floor_instance.mesh = floor_mesh
	floor_instance.material_override = floor_material
	floor_instance.position = Vector4(0.0, -0.5, 0.0, 0.0)
	add_child(floor_instance)

	var light := DirectionalLight4D.new()
	add_child(light)
	light.look_at(Vector4(0.3, -1.0, -0.4, 0.2))

	_impact = LaserImpact4D.new()
	add_child(_impact)

	var beam_mesh := BoxTetraMesh4D.new()
	beam_mesh.size = Vector4(0.03, 0.03, 1.0, 0.03)
	var beam_material := TetraMaterial4D.new()
	beam_material.albedo_color = Color(1.0, 0.25, 0.1)
	beam_material.albedo_color *= 4.0
	_beam = MeshInstance4D.new()
	_beam.mesh = beam_mesh
	_beam.material_override = beam_material
	add_child(_beam)


func _process(delta: float) -> void:
	_time += delta
	var hit := Vector4(sin(_time * 0.5) * 1.2, 0.0, cos(_time * 0.37) * 0.6, 0.0)
	_impact.position = hit
	var length := SOURCE.distance_to(hit)
	_beam.position = (SOURCE + hit) * 0.5
	_beam.scale = Vector4(1.0, 1.0, length, 1.0)
	_beam.look_at(hit)
