@tool
class_name Smoke4D
extends Node4D
## Smoke that rises from this node: soft puffs that drift, swell, get paler and fade away.
##
## Each puff is a 4D ball, so the cross-section renderer shows it as a sphere that grows and
## shrinks as the puff drifts through W, and puffs come and go at the edge of the slice. All of it
## is animated on the GPU. Local +Y is up, which is also the way the smoke rises and is lit from.
##
## With `one_shot` off the node keeps making smoke until you call `stop()`. With `one_shot` on it
## makes a single puff of smoke, like a gunshot or a small explosion. `play()` starts it again.

## Emitted once a one-shot, or a stopped plume, has completely cleared.
signal finished

## Makes less smoke, from nothing to full. This changes how many of the puffs are used, so you can
## turn a plume down smoothly.
@export_range(0.0, 1.0, 0.01) var intensity: float = 1.0:
	set(value):
		intensity = value
		_update_parameters()
## Keep making smoke until stopped. When on, a single puff of smoke is made instead.
@export var one_shot: bool = false:
	set(value):
		one_shot = value
		_update_parameters()
		# In the editor, a plume that never ends is shown running.
		if Engine.is_editor_hint() and is_node_ready() and not _playing and not one_shot:
			play()
## How many puffs there are. More makes thicker smoke, and costs more.
@export_range(1, 200, 1, "or_greater") var amount: int = 36:
	set(value):
		amount = maxi(value, 1)
		_rebuild()
## How round each puff is. 1 is blocky but cheap, 2 is smooth, 3 is very smooth and expensive.
@export_range(1, 3, 1) var quality: int = 2:
	set(value):
		quality = clampi(value, 1, 3)
		_rebuild()
## Seconds a puff lives.
@export_range(0.1, 30.0, 0.1, "or_greater") var lifetime: float = 3.0:
	set(value):
		lifetime = value
		_update_parameters()
## How fast the smoke rises.
@export_range(0.0, 20.0, 0.01, "or_greater") var rise_speed: float = 1.0:
	set(value):
		rise_speed = value
		_update_parameters()
## A steady push on the smoke, such as wind. It is in world directions.
@export var wind: Vector4 = Vector4.ZERO:
	set(value):
		wind = value
		_update_parameters()
## How fast puffs move sideways as they start.
@export_range(0.0, 10.0, 0.01, "or_greater") var spread: float = 0.3:
	set(value):
		spread = value
		_update_parameters()
## How quickly puffs slow down. 0 means they keep their speed.
@export_range(0.0, 10.0, 0.01, "or_greater") var drag: float = 0.4:
	set(value):
		drag = value
		_update_parameters()
## How big the area is that smoke starts from.
@export_range(0.0, 5.0, 0.01, "or_greater") var emit_radius: float = 0.12:
	set(value):
		emit_radius = value
		_update_parameters()
## How far from the visible slice, along W, puffs can start. 0 keeps them all in the slice.
@export_range(0.0, 1.0, 0.01) var w_spread: float = 0.5:
	set(value):
		w_spread = value
		_update_parameters()
## How big a puff is when it starts.
@export_range(0.01, 10.0, 0.01, "or_greater") var start_size: float = 0.15:
	set(value):
		start_size = value
		_update_parameters()
## How big a puff is when it fades out.
@export_range(0.01, 10.0, 0.01, "or_greater") var end_size: float = 0.7:
	set(value):
		end_size = value
		_update_parameters()
## How far the smoke is pushed around by swirls as it ages.
@export_range(0.0, 10.0, 0.01, "or_greater") var turbulence: float = 0.5:
	set(value):
		turbulence = value
		_update_parameters()
## How tight the swirls are. Bigger means smaller swirls.
@export_range(0.05, 20.0, 0.05, "or_greater") var turbulence_scale: float = 1.2:
	set(value):
		turbulence_scale = value
		_update_parameters()
## How lumpy the outline of each puff is.
@export_range(0.0, 1.0, 0.01) var lumpiness: float = 0.35:
	set(value):
		lumpiness = value
		_update_parameters()
## How thick the smoke is. Higher is more solid.
@export_range(0.0, 2.0, 0.01) var density: float = 0.5:
	set(value):
		density = value
		_update_parameters()
## How soft the edge of each puff is. Higher is softer.
@export_range(0.1, 6.0, 0.05) var softness: float = 1.5:
	set(value):
		softness = value
		_update_parameters()
## The colour of the shadowed side of the smoke.
@export var color_dark: Color = Color(0.16, 0.16, 0.18):
	set(value):
		color_dark = value
		_update_parameters()
## The colour of the lit side, and of older smoke.
@export var color_light: Color = Color(0.78, 0.78, 0.8):
	set(value):
		color_light = value
		_update_parameters()
## How much brand-new smoke glows, as from a fire. 0 is none.
@export_range(0.0, 5.0, 0.05) var ember: float = 0.0:
	set(value):
		ember = value
		_update_parameters()
@export var ember_color: Color = Color(1.0, 0.45, 0.08):
	set(value):
		ember_color = value
		_update_parameters()
## Start as soon as the node enters the tree (game only).
@export var autoplay: bool = true
## Remove the node once the smoke has cleared (game only).
@export var free_when_done: bool = false
## Starts the smoke in the editor.
@export_tool_button("Play") var _play_button: Callable = play

const SHADER: Shader = preload("smoke_4d.gdshader")

# Meshes are shared by every smoke with the same amount and quality.
static var _meshes: Dictionary = {}

var _material: ShaderMaterial
var _instance: MeshInstance4D
var _age: float = 0.0
var _stop_age: float = 1.0e9
var _playing: bool = false
var _emitting: bool = false


func _ready() -> void:
	var material_4d := SmokeUtil4D.make_material(SHADER)
	_material = material_4d.get_cross_section_material_3d()
	_instance = MeshInstance4D.new()
	_instance.material_override = material_4d
	# These children are internal and have no owner, so the editor doesn't save them.
	add_child(_instance, false, Node.INTERNAL_MODE_FRONT)
	_rebuild()
	set_process(false)
	_apply_idle()
	if Engine.is_editor_hint():
		SmokeUtil4D.use_cross_section_in_editor.call_deferred()
		if not one_shot:
			play()
	elif autoplay:
		play()


## Starts again from nothing, with new random smoke.
func play() -> void:
	_material.set_shader_parameter(&"seed", randf() * 50.0)
	_age = 0.0
	_stop_age = 1.0e9
	_playing = true
	_emitting = true
	_update_parameters()
	_apply_age()
	set_process(true)


## Stops making smoke. The smoke already in the air drifts away, and `finished` is emitted once it has.
func stop() -> void:
	if not _playing or not _emitting:
		return
	_emitting = false
	_stop_age = _age
	_material.set_shader_parameter(&"stop_time", _stop_age)


## True from `play()` until the smoke has cleared after `stop()` or the end of a one-shot.
func is_playing() -> bool:
	return _playing


## True while new smoke is being made.
func is_emitting() -> bool:
	return _emitting


func _process(delta: float) -> void:
	_age += delta
	if one_shot and _emitting and _age >= lifetime * _delay_spread():
		_emitting = false
		_stop_age = _age
	_apply_age()
	if not _emitting and _age >= _stop_age + lifetime:
		_playing = false
		set_process(false)
		_apply_idle()
		finished.emit()
		if not Engine.is_editor_hint() and free_when_done:
			queue_free()


func _delay_spread() -> float:
	return 0.25 if one_shot else 1.0


func _apply_age() -> void:
	if _material != null:
		_material.set_shader_parameter(&"age", _age)


# Nothing is playing. A game shows nothing, and the editor shows a frozen moment so the node is easy to place.
func _apply_idle() -> void:
	if _material == null:
		return
	_material.set_shader_parameter(&"age", lifetime * 0.7 if Engine.is_editor_hint() else -1.0)
	_material.set_shader_parameter(&"stop_time", 1.0e9)


func _rebuild() -> void:
	if _instance == null:
		return
	var key := Vector2i(amount, quality)
	if not _meshes.has(key):
		_meshes[key] = SmokeUtil4D.make_blobs(amount, quality)
	_instance.mesh = _meshes[key]
	_update_parameters()


# Distances and speeds in the shader are fractions of `_extent`, which is the radius of the mesh as it
# is scaled into the scene. Making it as large as the smoke can spread is what lets godot-4d cull it
# correctly.
func _update_parameters() -> void:
	if _material == null:
		return
	var reach := (rise_speed * 1.3 + spread + wind.length()) * lifetime
	var extent := reach * 1.15 + turbulence * 1.3 + end_size * 1.7 + emit_radius + 0.3
	_instance.scale = Vector4.ONE * extent
	var repeat := not one_shot
	_material.set_shader_parameter(&"repeat", repeat)
	_material.set_shader_parameter(&"delay_spread", _delay_spread())
	_material.set_shader_parameter(&"intensity", intensity)
	_material.set_shader_parameter(&"lifetime", lifetime)
	_material.set_shader_parameter(&"rise_speed", rise_speed / extent)
	_material.set_shader_parameter(&"wind", wind / extent)
	_material.set_shader_parameter(&"spread", spread / extent)
	_material.set_shader_parameter(&"drag", drag)
	_material.set_shader_parameter(&"emit_radius", emit_radius / extent)
	_material.set_shader_parameter(&"w_spread", w_spread)
	_material.set_shader_parameter(&"start_size", start_size / extent)
	_material.set_shader_parameter(&"end_size", end_size / extent)
	_material.set_shader_parameter(&"turbulence", turbulence / extent)
	_material.set_shader_parameter(&"turbulence_scale", turbulence_scale * extent)
	_material.set_shader_parameter(&"lumpiness", lumpiness)
	_material.set_shader_parameter(&"density", density)
	_material.set_shader_parameter(&"softness", softness)
	_material.set_shader_parameter(&"color_dark", color_dark)
	_material.set_shader_parameter(&"color_light", color_light)
	_material.set_shader_parameter(&"ember", ember)
	_material.set_shader_parameter(&"ember_color", ember_color)
	if not _playing:
		_apply_idle()
