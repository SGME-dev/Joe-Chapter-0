@tool
class_name Explosion4D
extends Node4D
## A 4D explosion: a billowing fireball plus flying tetrahedral shards.
##
## Call `play()` to set it off. With `one_shot` on it plays once; with it off it keeps going.
## In the editor, press the Play button, or drag `progress` to scrub through the blast.

## Emitted when a one-shot explosion has finished.
signal finished

## Size of the blast.
@export var radius: float = 3.0:
	set(value):
		radius = value
		_update_scale()
## Seconds the blast lasts.
@export_range(0.1, 10.0, 0.05, "or_greater") var duration: float = 1.8
## Play once and stop. When off, the explosion repeats with a new shape each time.
@export var one_shot: bool = true:
	set(value):
		one_shot = value
		# In the editor, an explosion that repeats is shown repeating.
		if Engine.is_editor_hint() and is_node_ready() and not one_shot and not _playing:
			play()
## Play as soon as the node enters the tree (game only).
@export var autoplay: bool = true
## Remove the node when a one-shot explosion ends (game only).
@export var free_when_done: bool = true
## Plays the explosion in the editor.
@export_tool_button("Play") var _play_button: Callable = play
## Editor only: how far through the explosion to show while it isn't playing.
@export_range(0.0, 1.0, 0.001) var progress: float = 0.3:
	set(value):
		progress = value
		if not _playing:
			_apply(progress)

const SHADER: Shader = preload("explosion_4d.gdshader")

# Meshes are unit sized and shared by every explosion.
static var _meshes: Dictionary = {}

var _materials: Array[ShaderMaterial] = []
var _instances: Array[MeshInstance4D] = []
var _time: float = 0.0
var _playing: bool = false


func _ready() -> void:
	# These child nodes are internal and have no owner, so the editor doesn't save them.
	_add_layer(3, false) # 8192 tetrahedra: fireball.
	_add_layer(1, true) # 128 tetrahedra: shards.
	_apply(progress)
	set_process(false)
	if Engine.is_editor_hint():
		FxUtil4D.use_cross_section_in_editor.call_deferred()
		if not one_shot:
			play()
	elif autoplay:
		play()


## Starts the explosion from the beginning, with a new random shape.
func play() -> void:
	_set_seed(randf() * 50.0)
	_time = 0.0
	_playing = true
	_apply(0.0)
	set_process(true)


## Stops the explosion. Nothing is shown afterwards (in the editor, the `progress` pose returns).
func stop() -> void:
	_playing = false
	set_process(false)
	_apply(progress if Engine.is_editor_hint() else 1.0)


func is_playing() -> bool:
	return _playing


func _process(delta: float) -> void:
	_time += delta
	var t: float = _time / duration
	if t < 1.0:
		_apply(t)
		return
	_apply(1.0)
	if not one_shot:
		# Linger a moment on the empty end so repeats read as separate blasts.
		if t >= 1.25:
			play()
		return
	_playing = false
	set_process(false)
	finished.emit()
	if Engine.is_editor_hint():
		_apply(progress)
	elif free_when_done:
		queue_free()


func _set_seed(value: float) -> void:
	for material in _materials:
		material.set_shader_parameter(&"seed", value)


func _apply(value: float) -> void:
	for material in _materials:
		material.set_shader_parameter(&"progress", value)


func _update_scale() -> void:
	for instance in _instances:
		# The mesh has radius 1, so the node's scale sets the size.
		instance.scale = Vector4.ONE * radius


func _add_layer(subdivisions: int, shards: bool) -> void:
	if not _meshes.has(subdivisions):
		_meshes[subdivisions] = _make_glome(subdivisions)
	var material_4d := FxUtil4D.make_material(SHADER)
	var material: ShaderMaterial = material_4d.get_cross_section_material_3d()
	material.set_shader_parameter(&"shard_mode", shards)
	material.set_shader_parameter(&"progress", progress)
	_materials.append(material)

	var instance := MeshInstance4D.new()
	instance.mesh = _meshes[subdivisions]
	instance.material_override = material_4d
	_instances.append(instance)
	_update_scale()
	# No owner is set, so these stay out of the saved scene.
	add_child(instance, false, Node.INTERNAL_MODE_FRONT)


## A tetrahedral 3-sphere (the surface of a 4D ball) as a poly mesh.
static func _make_glome(subdivisions: int) -> ArrayPolyMesh4D:
	return FxUtil4D.make_glome(subdivisions)
