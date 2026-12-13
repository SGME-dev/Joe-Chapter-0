@tool
class_name Sunset4D
extends Node4D
## Adds a realistic sunset to a 4D scene: a WorldEnvironment4D with the physically
## based SunsetSkyMaterial4D, and a DirectionalLight4D sun whose colour comes from
## how much atmosphere its light travels through. Add one Sunset4D node to your scene.

## Height of the sun above the horizon, in degrees. 0 to 2 is the golden sunset,
## around -2 is the red afterglow, below -6 is twilight.
@export_range(-8.0, 15.0, 0.1) var sun_elevation_degrees := 1.0:
	set(value):
		sun_elevation_degrees = value
		_update()
## Compass direction of the sun. 0 puts it straight ahead of a camera that looks down -Z.
@export_range(-180.0, 180.0, 1.0) var sun_azimuth_degrees := 0.0:
	set(value):
		sun_azimuth_degrees = value
		_update()
## Brightness of the sunlight on your objects.
@export_range(0.0, 16.0, 0.05, "or_greater") var sun_energy := 3.0:
	set(value):
		sun_energy = value
		_update()
## Angular radius of the sun disk, in radians. The real sun is 0.00465.
@export_range(0.002, 0.03, 0.0001) var sun_angular_radius := 0.0055:
	set(value):
		sun_angular_radius = value
		_update()
## Dust and haze: more makes a bigger, redder glow.
@export_range(0.0, 8.0, 0.05, "or_greater") var haze := 1.0:
	set(value):
		haze = value
		_update()
## Overall exposure before tonemapping.
@export_range(0.1, 8.0, 0.05, "or_greater") var exposure := 1.0:
	set(value):
		exposure = value
		_update()
## How much the sky lights your objects (ambient light).
@export_range(0.0, 1.0, 0.01) var ambient_sky_contribution := 1.0:
	set(value):
		ambient_sky_contribution = value
		_update()

var _environment: WorldEnvironment4D
var _sky: SunsetSkyMaterial4D
var _sun: DirectionalLight4D

func _ready() -> void:
	_sky = SunsetSkyMaterial4D.new()
	_environment = WorldEnvironment4D.new()
	_environment.name = "SunsetEnvironment"
	_environment.sky_material = _sky
	_environment.tonemap_mode = WorldEnvironment4D.TONE_MAPPER_AGX
	_sun = DirectionalLight4D.new()
	_sun.name = "Sun"
	# Internal children are rebuilt on load and are not saved into your scene.
	add_child(_environment, false, Node.INTERNAL_MODE_FRONT)
	add_child(_sun, false, Node.INTERNAL_MODE_FRONT)
	_update()
	_environment.make_current()

func _update() -> void:
	if _sun == null or _environment == null:
		return
	var elevation := deg_to_rad(sun_elevation_degrees)
	var azimuth := deg_to_rad(sun_azimuth_degrees)
	var ce := cos(elevation)
	var se := sin(elevation)
	var ca := cos(azimuth)
	var sa := sin(azimuth)
	# The sky and the cross-section light use the node's +Z axis as the direction
	# to the sun (light shines along -Z), so point +Z at the sun.
	_sun.basis = Projection(
			Vector4(-ca, 0.0, -sa, 0.0),
			Vector4(-se * sa, ce, se * ca, 0.0),
			Vector4(ce * sa, se, -ce * ca, 0.0),
			Vector4(0.0, 0.0, 0.0, 1.0))
	_sun.angular_radius_radians = sun_angular_radius

	var tint := _sunlight_tint(maxf(se, 0.005))
	# Soften the physical colour a little, as a camera's white balance would.
	_sun.light_color = Color(pow(tint.x, 0.7), pow(tint.y, 0.7), pow(tint.z, 0.7))
	# Sunlight gets dimmer as the sun sinks, but not as much as in real life, and it
	# fades out just below the horizon. The light stays enabled so the sky still sees the sun.
	var dimming := lerpf(0.35, 1.0, clampf(sun_elevation_degrees / 12.0, 0.0, 1.0))
	_sun.light_energy = sun_energy * dimming * smoothstep(-1.5, 0.5, sun_elevation_degrees)

	_sky.haze = haze
	_environment.tonemap_exposure = exposure
	_environment.ambient_light_sky_contribution = ambient_sky_contribution

# Colour of sunlight after it crosses the atmosphere, from the same layers
# the sky shader uses (Rayleigh, Mie, ozone), normalised so its largest channel is 1.
func _sunlight_tint(sin_elevation: float) -> Vector3:
	const PLANET := 6360.0
	const TOP := 6420.0
	var r0: float = PLANET + 0.05
	var depth := Vector3.ZERO
	var b := r0 * sin_elevation
	var length := -b + sqrt(maxf(b * b - (r0 - TOP) * (r0 + TOP), 0.0))
	var steps := 48
	var dt := length / steps
	for i in steps:
		var t := (i + 0.5) * dt
		var r := sqrt(r0 * r0 + t * t + 2.0 * r0 * t * sin_elevation)
		var h := r - PLANET
		depth += Vector3(exp(-h / 8.0), exp(-h / 1.2) * haze, maxf(0.0, 1.0 - absf(h - 25.0) / 15.0)) * dt
	var rayleigh := Vector3(5.8e-3, 13.5e-3, 33.1e-3)
	var ozone := Vector3(0.65e-3, 1.881e-3, 0.085e-3)
	var tau := rayleigh * depth.x + Vector3.ONE * (21e-3 / 0.9) * depth.y + ozone * depth.z
	var transmittance := Vector3(exp(-tau.x), exp(-tau.y), exp(-tau.z))
	var peak := maxf(transmittance.x, maxf(transmittance.y, transmittance.z))
	if peak <= 1e-6:
		return Vector3(1.0, 0.25, 0.1)
	return transmittance / peak
