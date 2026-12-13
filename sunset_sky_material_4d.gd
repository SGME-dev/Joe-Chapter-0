@tool
class_name SunsetSkyMaterial4D
extends SkyMaterial4D
## Physically based sunset sky (Rayleigh + Mie scattering and ozone absorption).
## Use it as the sky_material of a WorldEnvironment4D. The sun is the first
## DirectionalLight4D, so its elevation controls how far into sunset the sky is.

const SHADER := preload("sunset_sky.gdshader")

## Brightness of the sunlight entering the atmosphere.
@export_range(1.0, 100.0, 0.1, "or_greater") var sun_intensity := 20.0:
	set(value):
		sun_intensity = value
		set_shader_parameter("sun_intensity", value)
## Brightness of the sun disk, relative to the sky.
@export_range(0.0, 20.0, 0.01, "or_greater") var disk_brightness := 1.0:
	set(value):
		disk_brightness = value
		set_shader_parameter("disk_brightness", value)
## Amount of dust and haze. More gives a bigger, redder glow around the sun.
@export_range(0.0, 8.0, 0.01, "or_greater") var haze := 1.0:
	set(value):
		haze = value
		set_shader_parameter("haze", value)
## Ozone absorption, which gives the deep blue and violet of the sky at dusk.
@export_range(0.0, 4.0, 0.01, "or_greater") var ozone := 1.0:
	set(value):
		ozone = value
		set_shader_parameter("ozone", value)
## Height of the viewer above the ground, in metres.
@export_range(0.0, 5000.0, 1.0, "or_greater") var camera_height_m := 50.0:
	set(value):
		camera_height_m = value
		set_shader_parameter("camera_height_m", value)
## Colour of the ground below the horizon.
@export var ground_color := Color(0.12, 0.09, 0.07):
	set(value):
		ground_color = value
		set_shader_parameter("ground_color", value)

func _init() -> void:
	shader = SHADER
	set_shader_parameter("sun_intensity", sun_intensity)
	set_shader_parameter("disk_brightness", disk_brightness)
	set_shader_parameter("haze", haze)
	set_shader_parameter("ozone", ozone)
	set_shader_parameter("camera_height_m", camera_height_m)
	set_shader_parameter("ground_color", ground_color)
	energy_multiplier = 1.0
