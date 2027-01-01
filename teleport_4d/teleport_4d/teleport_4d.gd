@tool
class_name Teleport4D
extends Node4D
## The purple particles an Enderman gives off when it teleports, in 4D.
##
## Lots of small tumbling cubes start inside a box around this node, scatter, swirl around the middle
## and shrink away. Each cube is really a tesseract (a 4D cube), so it is sliced into a cube that
## grows and shrinks as it drifts through W, and particles come and go at the edge of the slice.
## All of it is animated on the GPU.
##
## With `one_shot` on (the default) it makes one burst, so put a node where something leaves and
## another where it arrives, or use `Teleport4D.burst()`. With `one_shot` off it keeps shimmering
## around the node, like the particles that follow an Enderman around, until you call `stop()`.

## Emitted once a burst, or a stopped aura, has completely faded.
signal finished

## Makes fewer particles, from nothing to full. This changes how many of them are used.
@export_range(0.0, 1.0, 0.01) var intensity: float = 1.0:
	set(value):
		intensity = value
		_update_parameters()
## Make a single burst. When off, particles keep appearing until stopped.
@export var one_shot: bool = true:
	set(value):
		one_shot = value
		_update_parameters()
		# In the editor, an aura that never ends is shown running.
		if Engine.is_editor_hint() and is_node_ready() and not _playing and not one_shot:
			play()
## How many particles there are.
@export_range(1, 1000, 1, "or_greater") var amount: int = 128:
	set(value):
		amount = maxi(value, 1)
		_rebuild()
## Seconds a particle lives.
@export_range(0.05, 10.0, 0.05, "or_greater") var lifetime: float = 1.1:
	set(value):
		lifetime = value
		_update_parameters()
## The size of the box that particles start in. The default is about the size of an Enderman.
@export var volume_size: Vector4 = Vector4(0.8, 2.6, 0.8, 0.5):
	set(value):
		volume_size = value
		_update_parameters()
## How fast particles scatter.
@export_range(0.0, 20.0, 0.05, "or_greater") var speed: float = 1.6:
	set(value):
		speed = value
		_update_parameters()
## How much particles head for the middle instead of scattering. 1 pulls them all in, like the
## particles an Enderman gathers before it leaves.
@export_range(0.0, 1.0, 0.01) var inward: float = 0.0:
	set(value):
		inward = value
		_update_parameters()
## How fast particles circle the middle, in radians a second.
@export_range(-20.0, 20.0, 0.1, "or_greater", "or_less") var swirl: float = 2.5:
	set(value):
		swirl = value
		_update_parameters()
## How big a cube is.
@export_range(0.005, 2.0, 0.005, "or_greater") var particle_size: float = 0.07:
	set(value):
		particle_size = value
		_update_parameters()
## How much cubes differ in size.
@export_range(0.0, 1.0, 0.01) var size_random: float = 0.6:
	set(value):
		size_random = value
		_update_parameters()
## How fast cubes spin.
@export_range(0.0, 20.0, 0.1, "or_greater") var tumble: float = 3.0:
	set(value):
		tumble = value
		_update_parameters()
## How much cubes flicker.
@export_range(0.0, 1.0, 0.01) var twinkle: float = 0.35:
	set(value):
		twinkle = value
		_update_parameters()
## How much longer cubes are along W. A longer cube stays visible for longer as it drifts through
## the slice. 1 makes true tesseracts, which are only seen while the slice is close to them.
@export_range(1.0, 10.0, 0.1, "or_greater") var w_stretch: float = 2.5:
	set(value):
		w_stretch = value
		_update_parameters()
## The colour of the brightest cubes.
@export var color_bright: Color = Color(0.9, 0.3, 1.0):
	set(value):
		color_bright = value
		_update_parameters()
## The colour of the darkest cubes. Each cube gets a random colour between the two.
@export var color_dark: Color = Color(0.32, 0.04, 0.5):
	set(value):
		color_dark = value
		_update_parameters()
## Brightness. Anything above 1 blooms if the environment has glow turned on.
@export_range(0.0, 20.0, 0.1, "or_greater") var glow: float = 1.4:
	set(value):
		glow = value
		_update_parameters()
## Start as soon as the node enters the tree (game only).
@export var autoplay: bool = true
## Remove the node once everything has faded (game only).
@export var free_when_done: bool = false
## Starts the particles in the editor.
@export_tool_button("Play") var _play_button: Callable = play

const SHADER: Shader = preload("teleport_4d.gdshader")

# Meshes are shared by every teleport with the same amount.
static var _meshes: Dictionary = {}

var _material: ShaderMaterial
var _instance: MeshInstance4D
var _age: float = 0.0
var _stop_age: float = 1.0e9
var _playing: bool = false
var _emitting: bool = false


## Makes a burst at `position` (in world space) under `parent`, which removes itself when done.
## This is the easy way to show a teleport: call it where something leaves and where it arrives.
static func burst(parent: Node, position: Vector4, inward_pull: float = 0.0) -> Teleport4D:
	var effect := Teleport4D.new()
	effect.free_when_done = true
	effect.inward = inward_pull
	parent.add_child(effect)
	effect.global_position = position
	return effect


func _ready() -> void:
	var material_4d := TeleportUtil4D.make_material(SHADER)
	_material = material_4d.get_cross_section_material_3d()
	_instance = MeshInstance4D.new()
	_instance.material_override = material_4d
	# These children are internal and have no owner, so the editor doesn't save them.
	add_child(_instance, false, Node.INTERNAL_MODE_FRONT)
	_rebuild()
	set_process(false)
	_apply_idle()
	if Engine.is_editor_hint():
		TeleportUtil4D.use_cross_section_in_editor.call_deferred()
		if not one_shot:
			play()
	elif autoplay:
		play()


## Starts again from nothing, with new random particles.
func play() -> void:
	_material.set_shader_parameter(&"seed", randf() * 50.0)
	_age = 0.0
	_stop_age = 1.0e9
	_playing = true
	_emitting = true
	_update_parameters()
	_apply_age()
	set_process(true)


## Stops making particles. The ones already in the air finish, and `finished` is emitted after that.
func stop() -> void:
	if not _playing or not _emitting:
		return
	_emitting = false
	_stop_age = _age
	_material.set_shader_parameter(&"stop_time", _stop_age)


## True from `play()` until everything has faded after `stop()` or the end of a burst.
func is_playing() -> bool:
	return _playing


## True while new particles are being made.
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


# A burst starts nearly all of its particles at once. An aura spreads them out over a lifetime.
func _delay_spread() -> float:
	return 0.08 if one_shot else 1.0


func _apply_age() -> void:
	if _material != null:
		_material.set_shader_parameter(&"age", _age)


# Nothing is playing. A game shows nothing, and the editor shows a frozen moment so the node is easy to place.
func _apply_idle() -> void:
	if _material == null:
		return
	_material.set_shader_parameter(&"age", lifetime * 0.25 if Engine.is_editor_hint() else -1.0)
	_material.set_shader_parameter(&"stop_time", 1.0e9)


func _rebuild() -> void:
	if _instance == null:
		return
	if not _meshes.has(amount):
		_meshes[amount] = TeleportUtil4D.make_tesseracts(amount)
	_instance.mesh = _meshes[amount]
	_update_parameters()


# Distances and speeds in the shader are fractions of `_extent`, which is the radius of the mesh as it
# is scaled into the scene. Making it as large as the particles can reach is what lets godot-4d cull
# it correctly.
func _update_parameters() -> void:
	if _material == null:
		return
	var half := volume_size.abs() * 0.5
	var extent := (half.length() + speed * lifetime + particle_size * 3.0 * maxf(w_stretch, 1.0)) * 1.15 + 0.2
	_instance.scale = Vector4.ONE * extent
	_material.set_shader_parameter(&"repeat", not one_shot)
	_material.set_shader_parameter(&"delay_spread", _delay_spread())
	_material.set_shader_parameter(&"intensity", intensity)
	_material.set_shader_parameter(&"lifetime", lifetime)
	_material.set_shader_parameter(&"volume", half / extent)
	_material.set_shader_parameter(&"speed", speed / extent)
	_material.set_shader_parameter(&"inward", inward)
	_material.set_shader_parameter(&"swirl", swirl)
	_material.set_shader_parameter(&"particle_size", particle_size / extent)
	_material.set_shader_parameter(&"size_random", size_random)
	_material.set_shader_parameter(&"tumble", tumble)
	_material.set_shader_parameter(&"twinkle", twinkle)
	_material.set_shader_parameter(&"w_stretch", w_stretch)
	_material.set_shader_parameter(&"color_bright", color_bright)
	_material.set_shader_parameter(&"color_dark", color_dark)
	_material.set_shader_parameter(&"glow", glow)
	if not _playing:
		_apply_idle()
