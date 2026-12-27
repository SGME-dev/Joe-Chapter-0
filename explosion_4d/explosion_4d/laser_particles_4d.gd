@tool
class_name LaserParticles4D
extends Node4D
## A burst or stream of laser bolts flying out in every direction of 4D space.
##
## Each bolt is a thin needle that is placed and animated entirely on the GPU. Only the part of 4D
## space that the camera slices through is visible, so bolts flicker in and out of view as they
## drift along W. Call `play()` to fire. With `one_shot` on it fires once; with it off it keeps going.

## Emitted when a one-shot burst has finished.
signal finished

## How many bolts there are.
@export_range(1, 3000, 1, "or_greater") var amount: int = 160:
	set(value):
		amount = maxi(value, 1)
		_rebuild()
## Seconds each bolt lives.
@export_range(0.05, 10.0, 0.05, "or_greater") var lifetime: float = 0.9:
	set(value):
		lifetime = value
		_update_parameters()
## Fire once and stop. When off, bolts keep being fired.
@export var one_shot: bool = true:
	set(value):
		one_shot = value
		_update_parameters()
		# In the editor, a stream that never stops is shown running.
		if Engine.is_editor_hint() and is_node_ready() and not one_shot and not _playing:
			play()
## 1 fires every bolt at the same instant. 0 spreads them evenly over the lifetime.
@export_range(0.0, 1.0, 0.01) var explosiveness: float = 0.9:
	set(value):
		explosiveness = value
		_update_parameters()
## How far a bolt flies before it fades away.
@export_range(0.1, 100.0, 0.1, "or_greater") var distance: float = 9.0:
	set(value):
		distance = value
		_update_parameters()
## How far from the centre the bolts start.
@export_range(0.0, 50.0, 0.1, "or_greater") var start_radius: float = 0.3:
	set(value):
		start_radius = value
		_update_parameters()
## How much the bolts differ in speed. 0 means they all fly at the same speed.
@export_range(0.0, 1.0, 0.01) var speed_random: float = 0.4:
	set(value):
		speed_random = value
		_update_parameters()
## How long each bolt is.
@export_range(0.05, 20.0, 0.05, "or_greater") var bolt_length: float = 1.4:
	set(value):
		bolt_length = value
		_update_parameters()
## How wide each bolt is.
@export_range(0.005, 1.0, 0.005, "or_greater") var bolt_width: float = 0.05:
	set(value):
		bolt_width = value
		_update_parameters()
## How far a bolt can be from the visible slice and still be seen. Bigger shows more bolts, for longer.
@export_range(0.01, 5.0, 0.01, "or_greater") var w_thickness: float = 0.35:
	set(value):
		w_thickness = value
		_update_parameters()
## How much the bolts fly along W. 0 keeps them all in the visible slice, 1 is a full 4D burst.
@export_range(0.0, 1.0, 0.01) var w_spread: float = 0.2:
	set(value):
		w_spread = value
		_update_parameters()
## The front of each bolt.
@export var color_head: Color = Color(1.0, 0.95, 0.95):
	set(value):
		color_head = value
		_update_parameters()
## The trailing end of each bolt.
@export var color_tail: Color = Color(1.0, 0.08, 0.12):
	set(value):
		color_tail = value
		_update_parameters()
## How much each bolt's colour is randomly shifted.
@export_range(0.0, 1.0, 0.01) var color_variation: float = 0.0:
	set(value):
		color_variation = value
		_update_parameters()
## Brightness. Anything above 1 blooms if the environment has glow turned on.
@export_range(0.0, 20.0, 0.1, "or_greater") var glow: float = 1.8:
	set(value):
		glow = value
		_update_parameters()
## Fire as soon as the node enters the tree (game only).
@export var autoplay: bool = true
## Remove the node when a one-shot burst ends (game only).
@export var free_when_done: bool = true
## Fires the bolts in the editor.
@export_tool_button("Play") var _play_button: Callable = play
## Editor only: how far through the burst to show while it isn't playing.
@export_range(0.0, 1.0, 0.001) var preview_progress: float = 0.35:
	set(value):
		preview_progress = value
		if not _playing:
			_apply_age(preview_progress * _total_duration())

const SHADER: Shader = preload("laser_particles_4d.gdshader")

# Meshes are shared by every emitter with the same amount.
static var _meshes: Dictionary = {}

var _material: ShaderMaterial
var _instance: MeshInstance4D
var _age: float = 0.0
var _playing: bool = false
var _extent: float = 1.0


func _ready() -> void:
	var material_4d := FxUtil4D.make_material(SHADER)
	_material = material_4d.get_cross_section_material_3d()
	_instance = MeshInstance4D.new()
	_instance.material_override = material_4d
	# This child is internal and has no owner, so the editor doesn't save it.
	add_child(_instance, false, Node.INTERNAL_MODE_FRONT)
	_rebuild()
	set_process(false)
	# Before the first play(), the editor shows the `preview_progress` pose and a game shows nothing.
	_apply_age(preview_progress * _total_duration() if Engine.is_editor_hint() else -1.0)
	if Engine.is_editor_hint():
		FxUtil4D.use_cross_section_in_editor.call_deferred()
		if not one_shot:
			play()
	elif autoplay:
		play()


## Fires the bolts from the start, in new random directions.
func play() -> void:
	_material.set_shader_parameter(&"seed", randf() * 50.0)
	_age = 0.0
	_playing = true
	_update_parameters()
	_apply_age(0.0)
	set_process(true)


## Stops firing. Nothing is shown afterwards (in the editor, the `preview_progress` pose returns).
func stop() -> void:
	_playing = false
	set_process(false)
	_update_parameters()
	_apply_age(preview_progress * _total_duration() if Engine.is_editor_hint() else -1.0)


func is_playing() -> bool:
	return _playing


func _process(delta: float) -> void:
	_age += delta
	_apply_age(_age)
	if one_shot and _age >= _total_duration():
		_playing = false
		set_process(false)
		_update_parameters()
		finished.emit()
		if Engine.is_editor_hint():
			_apply_age(preview_progress * _total_duration())
		elif free_when_done:
			queue_free()


# From the first bolt leaving to the last one fading out.
func _total_duration() -> float:
	return lifetime * (1.0 + (1.0 - explosiveness))


func _apply_age(value: float) -> void:
	if _material != null:
		_material.set_shader_parameter(&"age", value)


func _rebuild() -> void:
	if _instance == null:
		return
	if not _meshes.has(amount):
		_meshes[amount] = _make_needles(amount)
	_instance.mesh = _meshes[amount]
	_update_parameters()


# Sizes in the shader are fractions of `_extent`, which is the radius of the mesh as it is scaled
# into the scene. Keeping the mesh as large as the area the bolts fly over is what lets godot-4d
# cull the effect correctly.
func _update_parameters() -> void:
	if _material == null:
		return
	_extent = (start_radius + distance) * 1.15 + 0.5
	_instance.scale = Vector4.ONE * _extent
	_material.set_shader_parameter(&"lifetime", lifetime)
	_material.set_shader_parameter(&"burst_spread", 1.0 - explosiveness)
	_material.set_shader_parameter(&"repeat", _playing and not one_shot)
	_material.set_shader_parameter(&"start_radius", start_radius / _extent)
	_material.set_shader_parameter(&"travel", distance / _extent)
	_material.set_shader_parameter(&"speed_random", speed_random)
	_material.set_shader_parameter(&"bolt_length", bolt_length / _extent)
	_material.set_shader_parameter(&"bolt_width", bolt_width / _extent)
	_material.set_shader_parameter(&"w_width", w_thickness / _extent)
	_material.set_shader_parameter(&"w_spread", w_spread)
	_material.set_shader_parameter(&"glow", glow)
	_material.set_shader_parameter(&"color_head", color_head)
	_material.set_shader_parameter(&"color_tail", color_tail)
	_material.set_shader_parameter(&"color_variation", color_variation)


## A field of tiny needles, one per lattice point. See FxUtil4D.make_needles.
static func _make_needles(count: int) -> ArrayPolyMesh4D:
	return FxUtil4D.make_needles(count)
