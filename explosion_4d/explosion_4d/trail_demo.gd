extends Node
## Demo: a comet flying through 4D with an additive billboard trail, and a second node sweeping back
## and forth, leaving a local-aligned trail like a sword slash.

var _comet: Node4D
var _blade: Node4D
var _time: float = 0.0


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.01, 0.012, 0.03))
	var camera := Camera4D.new()
	camera.position = Vector4(0.0, 0.0, 8.0, 0.0)
	camera.rendering_engine_name = "Cross-section"
	add_child(camera)
	camera.make_current()

	add_child(DirectionalLight4D.new())

	_comet = _make_emitter(Color(1.0, 0.6, 0.2))
	var comet_trail := Trail4D.new()
	comet_trail.material_mode = Trail4D.MaterialMode.ADDITIVE
	comet_trail.color = Color(1.0, 0.55, 0.15)
	comet_trail.brightness = 2.5
	comet_trail.width = 0.35
	comet_trail.lifetime = 1.4
	comet_trail.w_thickness = 2.6
	_comet.add_child(comet_trail)

	_blade = _make_emitter(Color(0.4, 0.9, 1.0))
	var slash := Trail4D.new()
	slash.mesh_alignment = Trail4D.MeshAlignment.LOCAL
	slash.width_axis = Trail4D.Axis.Y
	slash.thickness_axis = Trail4D.Axis.W
	slash.width = 0.9
	slash.w_thickness = 2.0
	slash.lifetime = 1.1
	slash.color = Color(0.4, 0.85, 1.0, 0.8)
	slash.brightness = 1.5
	_blade.add_child(slash)


func _make_emitter(tint: Color) -> Node4D:
	var node := Node4D.new()
	var mesh := BoxTetraMesh4D.new()
	mesh.size = Vector4.ONE * 0.25
	var material := TetraMaterial4D.new()
	material.albedo_color = tint
	var instance := MeshInstance4D.new()
	instance.mesh = mesh
	instance.material_override = material
	node.add_child(instance)
	add_child(node)
	return node


func _process(delta: float) -> void:
	_time += delta
	_comet.position = Vector4(
			sin(_time * 0.9) * 2.6, cos(_time * 1.3) * 1.3, sin(_time * 0.7 + 1.0) * 1.2, cos(_time * 1.1) * 0.7)
	_blade.position = Vector4(sin(_time * 1.6) * 3.0, 0.0, -1.5 + cos(_time * 0.8) * 0.5, sin(_time * 0.5) * 0.4)
