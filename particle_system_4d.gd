@tool
class_name ParticleSystem4D
extends Node4D
## GPU particles that live in 4D (godot-4d has no particle node of its own).
##
## Each particle is a small 4D ball moving through 4D space (x, y, z, w). You see the slice of it that
## crosses the camera's 3D hyperplane, so particles swell and shrink as they drift through W.
##
## This is the 4D counterpart of GPUParticles3D: it creates a RenderingServer particle system in the
## 4D renderer's private World3D, using particles_4d_process.gdshader (the particle simulation) and
## particles_4d_draw.gdshader (the billboards). Keep the three files in the same folder.
## Add it as a child of anything. Its 4D position and rotation are the emitter's.

const PROCESS_SHADER: Shader = preload("particles_4d_process.gdshader")
const DRAW_SHADER: Shader = preload("particles_4d_draw.gdshader")

enum EmissionShape { POINT, BALL_4D, SPHERE_SURFACE_4D, BOX_4D, FLAT_BALL_3D }
enum Blend { ADDITIVE, MIX }

@export_group("Emission")
@export var emitting: bool = true:
	set(value):
		emitting = value
		_settings_version += 1
@export_range(1, 100000, 1, "or_greater") var amount: int = 300:
	set(value):
		amount = maxi(value, 1)
		_settings_version += 1
## Seconds each particle lives.
@export_range(0.05, 60.0, 0.01, "or_greater") var lifetime: float = 2.0:
	set(value):
		lifetime = maxf(value, 0.05)
		_settings_version += 1
## Emit everything once, then stop. Call restart() to fire again.
@export var one_shot: bool = false:
	set(value):
		one_shot = value
		_settings_version += 1
## 0 = steady stream, 1 = all particles at once (an explosion).
@export_range(0.0, 1.0, 0.01) var explosiveness: float = 0.0:
	set(value):
		explosiveness = value
		_settings_version += 1
@export_range(0.0, 1.0, 0.01) var randomness: float = 0.0:
	set(value):
		randomness = value
		_settings_version += 1
@export_range(0.0, 10.0, 0.01, "or_greater") var speed_scale: float = 1.0:
	set(value):
		speed_scale = value
		_settings_version += 1
@export_range(0.0, 20.0, 0.01, "or_greater", "suffix:s") var preprocess: float = 0.0:
	set(value):
		preprocess = value
		_settings_version += 1
@export var emission_shape: EmissionShape = EmissionShape.BALL_4D
## Ball and sphere shapes use x as the radius. Box uses all four as half-sizes.
@export var emission_extents: Vector4 = Vector4(0.5, 0.5, 0.5, 0.5)

@export_group("Motion")
## Initial direction in the emitter's own 4D space.
@export var direction: Vector4 = Vector4(0, 1, 0, 0)
## 0 = all particles go along the direction, 180 = every direction in 4D.
@export_range(0.0, 180.0, 0.1, "suffix:°") var spread: float = 25.0
@export var speed_min: float = 2.0
@export var speed_max: float = 4.0
@export var gravity: Vector4 = Vector4(0, -9.8, 0, 0)
@export_range(0.0, 20.0, 0.01, "or_greater") var drag: float = 0.0
@export_subgroup("Turbulence")
@export_range(0.0, 50.0, 0.01, "or_greater") var turbulence_strength: float = 0.0
@export_range(0.01, 10.0, 0.01, "or_greater") var turbulence_scale: float = 0.5
@export_range(0.0, 10.0, 0.01, "or_greater") var turbulence_speed: float = 0.5
@export_subgroup("")
## Angular speed in radians per second around the emitter, in the XW, YW and ZW planes.
## This is what sends particles in and out of the visible slice.
@export var w_swirl: Vector3 = Vector3.ZERO

@export_group("Appearance")
## Radius of each particle's 4D ball. The visible disc is at most this big.
@export_range(0.001, 10.0, 0.001, "or_greater", "suffix:m") var radius: float = 0.1
## Radius multiplier at the end of the particle's life.
@export_range(0.0, 8.0, 0.01) var end_size_scale: float = 0.0
@export_range(0.0, 1.0, 0.01) var size_random: float = 0.3
@export var color_start: Color = Color(1.0, 0.85, 0.5, 1.0)
@export var color_mid: Color = Color(1.0, 0.4, 0.1, 1.0)
@export var color_end: Color = Color(0.3, 0.05, 0.02, 0.0)
@export_range(0.0, 0.5, 0.001) var fade_in: float = 0.03
@export_range(0.0, 0.9, 0.001) var fade_out: float = 0.4
## 0 = full opacity wherever the particle touches the slice, higher = dims towards the edge of the slice.
@export_range(0.0, 4.0, 0.01) var slice_softness: float = 1.0
@export_range(0.0, 20.0, 0.01, "or_greater") var energy: float = 1.0
@export_range(0.0, 1.0, 0.01) var edge_softness: float = 0.6
@export var spin_speed: float = 0.0
@export var blend: Blend = Blend.ADDITIVE:
	set(value):
		blend = value
		_draw_shader = null
		_free_all()
## Optional sprite, drawn on every particle.
@export var particle_texture: Texture2D

## Prints the camera-relative position of the emitter every frame.
@export var debug_print: bool = false

var _quad: QuadMesh
var _draw_shader: Shader
# scenario RID -> { "particles": RID, "instance": RID, "process": ShaderMaterial, "draw": ShaderMaterial,
#                   "settings_version": int, "restart_version": int, "emitting": bool }
var _systems: Dictionary = {}
var _settings_version: int = 1
var _restart_version: int = 0
var _rs4d: Object


func _enter_tree() -> void:
	_rs4d = Engine.get_singleton(&"RenderingServer4D") if Engine.has_singleton(&"RenderingServer4D") else null
	if _rs4d == null:
		push_warning("ParticleSystem4D: RenderingServer4D not found, is the godot-4d addon enabled?")
		return
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	if not _rs4d.is_connected(&"pre_render", _on_pre_render):
		_rs4d.connect(&"pre_render", _on_pre_render)


func _exit_tree() -> void:
	if _rs4d != null and _rs4d.is_connected(&"pre_render", _on_pre_render):
		_rs4d.disconnect(&"pre_render", _on_pre_render)
	_free_all()


## Starts the particles over (useful with one_shot).
func restart() -> void:
	_restart_version += 1


func _free_all() -> void:
	for scenario in _systems:
		RenderingServer.free_rid(_systems[scenario]["instance"])
		RenderingServer.free_rid(_systems[scenario]["particles"])
	_systems.clear()


func _on_pre_render(camera: Node, viewport: Viewport, engine: Object) -> void:
	if camera == null or viewport == null or engine == null:
		return
	var target := _find_3d_viewport(viewport, engine.get_friendly_name())
	if target == null:
		return
	var world := target.find_world_3d()
	if world == null:
		return
	var system := _get_system(world.scenario)
	var particles: RID = system["particles"]
	var process_mat: ShaderMaterial = system["process"]
	var draw_mat: ShaderMaterial = system["draw"]

	var visible_now := is_inside_tree() and is_visible_in_tree()
	RenderingServer.instance_set_visible(system["instance"], visible_now)

	# Each view (editor, game, ...) has its own system, so each tracks which changes it has seen.
	if system["settings_version"] != _settings_version:
		_apply_system_settings(particles)
		system["settings_version"] = _settings_version
	var want_emitting := visible_now and emitting
	if system["emitting"] != want_emitting:
		RenderingServer.particles_set_emitting(particles, want_emitting)
		system["emitting"] = want_emitting
	if system["restart_version"] != _restart_version:
		RenderingServer.particles_restart(particles)
		RenderingServer.particles_set_emitting(particles, want_emitting)
		system["restart_version"] = _restart_version

	# Camera and emitter in 4D world space. The shader converts to camera space itself.
	var cam_pos: Vector4 = camera.get(&"global_position")
	var cam_basis: Projection = camera.call(&"get_global_basis")
	var my_basis: Projection = get_global_basis()
	process_mat.set_shader_parameter(&"cam_position", cam_pos)
	process_mat.set_shader_parameter(&"cam_basis_inv", cam_basis.inverse())
	process_mat.set_shader_parameter(&"emitter_position", global_position)
	process_mat.set_shader_parameter(&"emitter_basis", my_basis)
	if debug_print:
		print("ParticleSystem4D: emitter rel to camera = ", cam_basis.inverse() * (global_position - cam_pos))

	process_mat.set_shader_parameter(&"emission_shape", int(emission_shape))
	process_mat.set_shader_parameter(&"emission_extents", emission_extents)
	process_mat.set_shader_parameter(&"emit_direction", direction)
	process_mat.set_shader_parameter(&"spread_degrees", spread)
	process_mat.set_shader_parameter(&"speed_min", speed_min)
	process_mat.set_shader_parameter(&"speed_max", maxf(speed_max, speed_min))
	process_mat.set_shader_parameter(&"gravity", gravity)
	process_mat.set_shader_parameter(&"drag", drag)
	process_mat.set_shader_parameter(&"turbulence_strength", turbulence_strength)
	process_mat.set_shader_parameter(&"turbulence_scale", turbulence_scale)
	process_mat.set_shader_parameter(&"turbulence_speed", turbulence_speed)
	process_mat.set_shader_parameter(&"w_swirl", w_swirl)
	process_mat.set_shader_parameter(&"radius_4d", radius)
	process_mat.set_shader_parameter(&"size_end_scale", end_size_scale)
	process_mat.set_shader_parameter(&"size_random", size_random)
	process_mat.set_shader_parameter(&"spin_speed", spin_speed)
	process_mat.set_shader_parameter(&"color_start", color_start)
	process_mat.set_shader_parameter(&"color_mid", color_mid)
	process_mat.set_shader_parameter(&"color_end", color_end)
	process_mat.set_shader_parameter(&"fade_in", fade_in)
	process_mat.set_shader_parameter(&"fade_out", fade_out)
	process_mat.set_shader_parameter(&"slice_softness", slice_softness)

	draw_mat.set_shader_parameter(&"energy", energy)
	draw_mat.set_shader_parameter(&"edge_softness", edge_softness)
	draw_mat.set_shader_parameter(&"particle_texture", particle_texture)


func _apply_system_settings(particles: RID) -> void:
	RenderingServer.particles_set_amount(particles, amount)
	RenderingServer.particles_set_lifetime(particles, lifetime)
	RenderingServer.particles_set_one_shot(particles, one_shot)
	RenderingServer.particles_set_explosiveness_ratio(particles, explosiveness)
	RenderingServer.particles_set_randomness_ratio(particles, randomness)
	RenderingServer.particles_set_speed_scale(particles, speed_scale)
	RenderingServer.particles_set_pre_process_time(particles, preprocess)


# The viewport whose World3D holds the 4D meshes and the sky for this engine.
func _find_3d_viewport(viewport: Viewport, engine_name: String) -> Viewport:
	match engine_name:
		"Wireframe Canvas":
			return null # Draws on a canvas, there is no 3D world to put particles in.
		"Combined":
			# Combined = viewport > projected SubViewport > cross-section SubViewport.
			var children := viewport.get_children(true)
			for i in range(children.size() - 1, -1, -1):
				var projected := children[i] as SubViewport
				if projected == null:
					continue
				for grandchild in projected.get_children(true):
					if grandchild is SubViewport:
						return grandchild
			return null
		_:
			return viewport


func _get_draw_shader() -> Shader:
	if _draw_shader == null:
		_draw_shader = Shader.new()
		var code := DRAW_SHADER.code
		if blend == Blend.MIX:
			code = code.replace("blend_add", "blend_mix")
		_draw_shader.code = code
	return _draw_shader


func _get_system(scenario: RID) -> Dictionary:
	if _systems.has(scenario):
		return _systems[scenario]
	var process_mat := ShaderMaterial.new()
	process_mat.shader = PROCESS_SHADER
	var draw_mat := ShaderMaterial.new()
	draw_mat.shader = _get_draw_shader()

	var particles := RenderingServer.particles_create()
	RenderingServer.particles_set_mode(particles, RenderingServer.PARTICLES_MODE_3D)
	# Positions are recomputed relative to the camera every step, so simulate every frame (no fixed
	# rate, no interpolation), otherwise particles would stutter when the camera moves.
	RenderingServer.particles_set_fixed_fps(particles, 0)
	RenderingServer.particles_set_interpolate(particles, false)
	RenderingServer.particles_set_use_local_coordinates(particles, true)
	RenderingServer.particles_set_emitting(particles, false) # Until the first real update arrives.
	RenderingServer.particles_set_custom_aabb(particles, AABB(Vector3(-100000, -100000, -100000), Vector3(200000, 200000, 200000)))
	RenderingServer.particles_set_process_material(particles, process_mat.get_rid())
	RenderingServer.particles_set_draw_order(particles, RenderingServer.PARTICLES_DRAW_ORDER_INDEX)
	RenderingServer.particles_set_draw_passes(particles, 1)
	RenderingServer.particles_set_draw_pass_mesh(particles, 0, _quad.get_rid())

	var instance := RenderingServer.instance_create2(particles, scenario)
	RenderingServer.instance_geometry_set_material_override(instance, draw_mat.get_rid())
	RenderingServer.instance_geometry_set_cast_shadows_setting(instance, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_set_ignore_culling(instance, true)

	var system := {"particles": particles, "instance": instance, "process": process_mat, "draw": draw_mat,
			"settings_version": 0, "restart_version": _restart_version, "emitting": false}
	_systems[scenario] = system
	return system
