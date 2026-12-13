@tool
class_name BlackHoleSkyMaterial4D
extends SkyMaterial4D
## A distant black hole with a lensed accretion disk and lensed stars.
## Use it as the Sky Material of a WorldEnvironment4D. The black hole sits where the
## first DirectionalLight4D points (its local +Z axis, like the sun in a sky), and the disk
## lies across the WorldEnvironment4D's up axis.

const SHADER := preload("black_hole_sky.gdshader")

@export_group("Black hole")
## Distance of the viewer from the hole, in horizon radii. Smaller makes the hole look bigger.
@export_range(4.0, 100.0, 0.1) var camera_distance := 14.0:
	set(value):
		camera_distance = value
		set_shader_parameter("camera_distance", value)
## Inner edge of the disk, in horizon radii. 3 is the innermost stable orbit.
@export_range(1.5, 20.0, 0.1) var disk_inner := 3.0:
	set(value):
		disk_inner = value
		set_shader_parameter("disk_inner", value)
## Outer edge of the disk, in horizon radii.
@export_range(2.0, 40.0, 0.1) var disk_outer := 8.0:
	set(value):
		disk_outer = value
		set_shader_parameter("disk_outer", value)
## How far the disk is tipped towards the viewer. 0 is edge on, 85 is nearly face on.
@export_range(0.0, 85.0, 0.1) var disk_tilt_degrees := 10.0:
	set(value):
		disk_tilt_degrees = value
		set_shader_parameter("disk_tilt_degrees", value)
## Ray-marching steps per pixel. 120 looks the same as 250 here, fewer is faster.
@export_range(40, 256, 1) var march_steps := 140:
	set(value):
		march_steps = value
		set_shader_parameter("march_steps", value)

@export_group("Disk")
@export_range(0.0, 20.0, 0.01, "or_greater") var disk_brightness := 4.5:
	set(value):
		disk_brightness = value
		set_shader_parameter("disk_brightness", value)
## Relativistic beaming: the side of the disk moving towards you is brighter. 0 turns it off.
@export_range(0.0, 2.0, 0.01) var doppler := 1.0:
	set(value):
		doppler = value
		set_shader_parameter("doppler", value)
## How fast the disk pattern swirls. 0 is frozen.
@export_range(0.0, 5.0, 0.01) var spin_speed := 0.3:
	set(value):
		spin_speed = value
		set_shader_parameter("spin_speed", value)
## Colour of the hottest parts of the disk.
@export var disk_hot := Color(1.0, 0.72, 0.42):
	set(value):
		disk_hot = value
		set_shader_parameter("disk_hot", value)
## Colour of the cooler parts of the disk.
@export var disk_cold := Color(0.95, 0.16, 0.02):
	set(value):
		disk_cold = value
		set_shader_parameter("disk_cold", value)

@export_group("Stars")
@export_range(0.0, 4.0, 0.01, "or_greater") var star_density := 1.0:
	set(value):
		star_density = value
		set_shader_parameter("star_density", value)
@export_range(0.0, 10.0, 0.01, "or_greater") var star_brightness := 1.0:
	set(value):
		star_brightness = value
		set_shader_parameter("star_brightness", value)
## Size of each star on screen. Raise it if the screen has a low resolution.
@export_range(0.01, 0.3, 0.001) var star_size := 0.05:
	set(value):
		star_size = value
		set_shader_parameter("star_size", value)

var _last_star_frame := Projection.IDENTITY

func _init() -> void:
	shader = SHADER
	set_shader_parameter("camera_distance", camera_distance)
	set_shader_parameter("disk_inner", disk_inner)
	set_shader_parameter("disk_outer", disk_outer)
	set_shader_parameter("disk_tilt_degrees", disk_tilt_degrees)
	set_shader_parameter("march_steps", march_steps)
	set_shader_parameter("disk_brightness", disk_brightness)
	set_shader_parameter("doppler", doppler)
	set_shader_parameter("spin_speed", spin_speed)
	set_shader_parameter("disk_hot", disk_hot)
	set_shader_parameter("disk_cold", disk_cold)
	set_shader_parameter("star_density", star_density)
	set_shader_parameter("star_brightness", star_brightness)
	set_shader_parameter("star_size", star_size)
	set_shader_parameter("star_frame", Projection.IDENTITY)
	energy_multiplier = 1.0
	# Keep the stars and the disk pattern fixed in the world: tell the shader how the camera is turned.
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_update_star_frame):
		tree.process_frame.connect(_update_star_frame)

func _update_star_frame() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var camera = RenderingServer4D.get_current_camera(tree.root)
	if camera == null:
		return
	var basis: Projection = camera.get_global_basis()
	if basis != _last_star_frame:
		_last_star_frame = basis
		set_shader_parameter("star_frame", basis)
