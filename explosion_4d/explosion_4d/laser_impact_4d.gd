@tool
class_name LaserImpact4D
extends Node4D
## The sparks and chips thrown off a floor where a laser is burning it.
##
## Put the node where the beam hits. Its local +Y is the way the surface faces, and local y = 0 is
## the surface. It makes a glowing hot spot, a spray of sparks that bounce and skid, and a few
## chips of floor that tumble through 4D and glow while they are still hot. It does not change the
## floor itself. Everything is animated on the GPU.
##
## `play()` starts it and `stop()` lets it die down. With `one_shot` off it keeps burning until you
## stop it. With `one_shot` on it throws out a single puff, such as for a laser blink or a ricochet.

## Emitted once a one-shot puff, or a stopped burn, has completely died out.
signal finished

## How hard the laser is burning, from nothing to full. Smaller values mean fewer sparks and chips
## and a dimmer spot, so you can ramp this up while a beam charges.
@export_range(0.0, 1.0, 0.01) var intensity: float = 1.0:
	set(value):
		intensity = value
		_update_parameters()
## Keep burning until stopped. When on, a single puff is thrown out instead.
@export var one_shot: bool = false:
	set(value):
		one_shot = value
		_update_parameters()
		# In the editor, a continuous burn is shown running.
		if Engine.is_editor_hint() and is_node_ready() and not _playing:
			_apply_idle()
			if not one_shot:
				play()
## How many sparks there are. More is thicker, and costs more.
@export_range(1, 1000, 1, "or_greater") var spark_amount: int = 150:
	set(value):
		spark_amount = maxi(value, 1)
		_rebuild()
## How many chips of floor there are.
@export_range(0, 300, 1, "or_greater") var chip_amount: int = 24:
	set(value):
		chip_amount = maxi(value, 0)
		_rebuild()
## Seconds a spark lives.
@export_range(0.05, 5.0, 0.05, "or_greater") var spark_lifetime: float = 0.55:
	set(value):
		spark_lifetime = value
		_update_parameters()
## Seconds a chip lives.
@export_range(0.05, 10.0, 0.05, "or_greater") var chip_lifetime: float = 1.6:
	set(value):
		chip_lifetime = value
		_update_parameters()
## How fast the fastest sparks leave the floor.
@export_range(0.1, 50.0, 0.1, "or_greater") var speed: float = 4.0:
	set(value):
		speed = value
		_update_parameters()
## How much the speeds differ. 0 means everything leaves at the same speed.
@export_range(0.0, 1.0, 0.01) var speed_random: float = 0.5:
	set(value):
		speed_random = value
		_update_parameters()
## How hard everything is pulled back down to the floor.
@export_range(0.0, 100.0, 0.1, "or_greater") var gravity: float = 9.8:
	set(value):
		gravity = value
		_update_parameters()
## How much speed is kept when something hits the floor. 0 means it lands and stays.
@export_range(0.0, 1.0, 0.01) var bounce: float = 0.35:
	set(value):
		bounce = value
		_update_parameters()
## How much of its sideways speed something keeps after bouncing. 0 means it stops dead.
@export_range(0.0, 1.0, 0.01) var skid: float = 0.5:
	set(value):
		skid = value
		_update_parameters()
## The lowest angle, in degrees, that things are thrown at. 0 is along the floor.
@export_range(0.0, 90.0, 0.5, "degrees") var min_angle: float = 15.0:
	set(value):
		min_angle = value
		_update_parameters()
## The highest angle, in degrees, that things are thrown at. 90 is straight up.
@export_range(0.0, 90.0, 0.5, "degrees") var max_angle: float = 80.0:
	set(value):
		max_angle = value
		_update_parameters()
## How much of the spray goes along W. 0 keeps it all in the floor's 3D slice, 1 spreads it evenly
## over all three directions along the floor.
@export_range(0.0, 1.0, 0.01) var w_spread: float = 0.35:
	set(value):
		w_spread = value
		_update_parameters()
## How far from the centre of the spot things are thrown from.
@export_range(0.0, 5.0, 0.01, "or_greater") var spawn_radius: float = 0.08:
	set(value):
		spawn_radius = value
		_update_parameters()
## How long a spark's streak is.
@export_range(0.01, 5.0, 0.01, "or_greater") var spark_length: float = 0.35:
	set(value):
		spark_length = value
		_update_parameters()
## How wide a spark's streak is.
@export_range(0.002, 1.0, 0.002, "or_greater") var spark_width: float = 0.012:
	set(value):
		spark_width = value
		_update_parameters()
## How far along W a spark can be from the visible slice and still be seen. Bigger shows more
## sparks, for longer.
@export_range(0.005, 5.0, 0.005, "or_greater") var w_thickness: float = 0.12:
	set(value):
		w_thickness = value
		_update_parameters()
## How big the chips are.
@export_range(0.005, 2.0, 0.005, "or_greater") var chip_size: float = 0.08:
	set(value):
		chip_size = value
		_update_parameters()
## How big the glowing spot on the floor is.
@export_range(0.0, 5.0, 0.01, "or_greater") var spot_radius: float = 0.18:
	set(value):
		spot_radius = value
		_update_parameters()
## A spark's colour when it is newly thrown.
@export var spark_color_hot: Color = Color(1.0, 0.92, 0.65):
	set(value):
		spark_color_hot = value
		_update_parameters()
## A spark's colour once it has cooled. The spot fades towards this as well.
@export var spark_color_cool: Color = Color(1.0, 0.3, 0.03):
	set(value):
		spark_color_cool = value
		_update_parameters()
## What the chips look like when they are cold.
@export var chip_color: Color = Color(0.32, 0.27, 0.24):
	set(value):
		chip_color = value
		_update_parameters()
## Brightness. Anything above 1 blooms if the environment has glow turned on.
@export_range(0.0, 20.0, 0.1, "or_greater") var glow: float = 2.0:
	set(value):
		glow = value
		_update_parameters()
## Start as soon as the node enters the tree (game only).
@export var autoplay: bool = true
## Remove the node once everything has died out (game only).
@export var free_when_done: bool = false
## Starts the sparks in the editor.
@export_tool_button("Play") var _play_button: Callable = play

const SPARK_SHADER: Shader = preload("laser_impact_sparks.gdshader")
const CHIP_SHADER: Shader = preload("laser_impact_chips.gdshader")
const SPOT_SHADER: Shader = preload("laser_impact_spot.gdshader")

# Meshes are shared by every impact with the same amounts.
static var _needle_meshes: Dictionary = {}
static var _dome_mesh: ArrayPolyMesh4D

var _sparks: ShaderMaterial
var _chips: ShaderMaterial
var _spot: ShaderMaterial
var _spark_instance: MeshInstance4D
var _chip_instance: MeshInstance4D
var _spot_instance: MeshInstance4D
var _age: float = 0.0
var _stop_age: float = 1.0e9
var _playing: bool = false
var _emitting: bool = false
var _power: float = 0.0
var _extent: float = 1.0


func _ready() -> void:
	var spark_material := FxUtil4D.make_material(SPARK_SHADER)
	var chip_material := FxUtil4D.make_material(CHIP_SHADER)
	var spot_material := FxUtil4D.make_material(SPOT_SHADER)
	_sparks = spark_material.get_cross_section_material_3d()
	_chips = chip_material.get_cross_section_material_3d()
	_spot = spot_material.get_cross_section_material_3d()
	_spark_instance = _add_layer(spark_material)
	_chip_instance = _add_layer(chip_material)
	_spot_instance = _add_layer(spot_material)
	_rebuild()
	set_process(false)
	_apply_idle()
	if Engine.is_editor_hint():
		FxUtil4D.use_cross_section_in_editor.call_deferred()
		if not one_shot:
			play()
	elif autoplay:
		play()


# These children are internal and have no owner, so the editor doesn't save them.
func _add_layer(material_4d: TetraMaterial4D) -> MeshInstance4D:
	var instance := MeshInstance4D.new()
	instance.material_override = material_4d
	add_child(instance, false, Node.INTERNAL_MODE_FRONT)
	return instance


## Starts again from nothing, with new random sparks. A burning laser starts to burn, and a one-shot
## throws out a puff.
func play() -> void:
	var offset := randf() * 50.0
	_sparks.set_shader_parameter(&"seed", offset)
	_chips.set_shader_parameter(&"seed", offset + 17.3)
	_age = 0.0
	_stop_age = 1.0e9
	_playing = true
	_emitting = true
	_power = 0.0
	_update_parameters()
	_apply_age()
	set_process(true)


## Lets a burning laser die down: no new sparks, and whatever is in the air finishes its flight.
## `finished` is emitted after that. For a one-shot, this ends the puff early.
func stop() -> void:
	if not _playing or not _emitting:
		return
	_emitting = false
	_stop_age = _age
	_sparks.set_shader_parameter(&"stop_time", _stop_age)
	_chips.set_shader_parameter(&"stop_time", _stop_age)


## True from `play()` until everything has died out after `stop()` or the end of a one-shot.
func is_playing() -> bool:
	return _playing


## True while new sparks are being thrown.
func is_emitting() -> bool:
	return _emitting


func _process(delta: float) -> void:
	_age += delta
	if one_shot and _emitting and _age >= _delay_window():
		_emitting = false
		_stop_age = _age
	# The spot is bright while burning and only flashes for a one-shot. It eases in and out.
	var target := 0.0
	if _emitting:
		target = intensity if not one_shot else (1.0 if _age < spark_lifetime * 0.5 else 0.0)
	_power = lerpf(_power, target, 1.0 - exp(-12.0 * delta))
	_apply_age()
	if not _emitting and _age >= _stop_age + _longest_life():
		_playing = false
		set_process(false)
		_apply_idle()
		finished.emit()
		if not Engine.is_editor_hint() and free_when_done:
			queue_free()


# How long a one-shot puff keeps starting new particles.
func _delay_window() -> float:
	return maxf(spark_lifetime, chip_lifetime) * _delay_spread()


func _delay_spread() -> float:
	return 0.2 if one_shot else 1.0


func _longest_life() -> float:
	return maxf(spark_lifetime, chip_lifetime)


func _apply_age() -> void:
	if _sparks == null:
		return
	_sparks.set_shader_parameter(&"age", _age)
	_chips.set_shader_parameter(&"age", _age)
	_spot.set_shader_parameter(&"power", _power)


# Nothing is playing. A game shows nothing. The editor shows a frozen moment, so a node that isn't
# running is still easy to see and to place.
func _apply_idle() -> void:
	if _sparks == null:
		return
	if Engine.is_editor_hint():
		var pose := spark_lifetime * 0.45
		_sparks.set_shader_parameter(&"age", pose)
		_chips.set_shader_parameter(&"age", pose)
		_spot.set_shader_parameter(&"power", intensity)
	else:
		_sparks.set_shader_parameter(&"age", -1.0)
		_chips.set_shader_parameter(&"age", -1.0)
		_spot.set_shader_parameter(&"power", 0.0)
	_sparks.set_shader_parameter(&"stop_time", 1.0e9)
	_chips.set_shader_parameter(&"stop_time", 1.0e9)


func _rebuild() -> void:
	if _spark_instance == null:
		return
	_spark_instance.mesh = _needles(spark_amount)
	_chip_instance.mesh = _needles(chip_amount) if chip_amount > 0 else null
	if _dome_mesh == null:
		_dome_mesh = FxUtil4D.make_glome(2)
	_spot_instance.mesh = _dome_mesh
	_update_parameters()


static func _needles(count: int) -> ArrayPolyMesh4D:
	if not _needle_meshes.has(count):
		_needle_meshes[count] = FxUtil4D.make_needles(count)
	return _needle_meshes[count]


# Distances and speeds in the shaders are fractions of `_extent`, which is the radius of the mesh as
# it is scaled into the scene. Making it as large as the area things can reach is what lets
# godot-4d cull the effect correctly.
func _update_parameters() -> void:
	if _sparks == null:
		return
	var reach := speed * speed / maxf(gravity, 0.01) * (1.0 + skid * bounce)
	_extent = reach * 1.25 + spawn_radius + spark_length * 1.3 + chip_size * 3.0 + spot_radius + 0.3
	for instance in [_spark_instance, _chip_instance, _spot_instance]:
		instance.scale = Vector4.ONE * _extent

	var min_elevation := deg_to_rad(minf(min_angle, max_angle))
	var max_elevation := deg_to_rad(maxf(min_angle, max_angle))
	var chip_speed := speed * 0.45
	var repeat := not one_shot
	var spread := _delay_spread()
	for pair in [[_sparks, speed, spark_lifetime], [_chips, chip_speed, chip_lifetime]]:
		var material: ShaderMaterial = pair[0]
		material.set_shader_parameter(&"repeat", repeat)
		material.set_shader_parameter(&"delay_spread", spread)
		material.set_shader_parameter(&"intensity", intensity)
		material.set_shader_parameter(&"lifetime", pair[2])
		material.set_shader_parameter(&"speed", pair[1] / _extent)
		material.set_shader_parameter(&"speed_random", speed_random)
		material.set_shader_parameter(&"gravity", gravity / _extent)
		material.set_shader_parameter(&"bounce", bounce)
		material.set_shader_parameter(&"friction", skid)
		material.set_shader_parameter(&"start_radius", spawn_radius / _extent)
		material.set_shader_parameter(&"min_elevation", min_elevation)
		material.set_shader_parameter(&"max_elevation", max_elevation)
		material.set_shader_parameter(&"w_spread", w_spread)
		material.set_shader_parameter(&"glow", glow)
	_sparks.set_shader_parameter(&"streak_length", spark_length / _extent)
	_sparks.set_shader_parameter(&"streak_width", spark_width / _extent)
	_sparks.set_shader_parameter(&"w_width", w_thickness / _extent)
	_sparks.set_shader_parameter(&"color_hot", spark_color_hot)
	_sparks.set_shader_parameter(&"color_cool", spark_color_cool)
	_chips.set_shader_parameter(&"chip_size", chip_size / _extent)
	_chips.set_shader_parameter(&"chip_color", chip_color)
	_chips.set_shader_parameter(&"color_hot", spark_color_cool.lerp(spark_color_hot, 0.3))
	_spot.set_shader_parameter(&"radius", spot_radius / _extent)
	_spot.set_shader_parameter(&"glow", glow)
	_spot.set_shader_parameter(&"color_hot", spark_color_hot)
	_spot.set_shader_parameter(&"color_cool", spark_color_cool)
