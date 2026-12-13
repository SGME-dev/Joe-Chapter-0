@tool
class_name BlackHoleLens4D
extends Node4D
## Gravitational lensing + ray-traced accretion disk for godot-4d.
## Add as a child of your BlackHole4D (position 0). The disk lies in this node's local XZ plane,
## so rotate this node to tilt the disk.
##
## Every frame, RenderingServer4D emits `pre_render(camera, viewport, engine)`. This node
## then puts a full-screen quad, using black_hole_lens_4d.gdshader, into that engine's private
## World3D. The shader reads the finished opaque image (sky + 4D meshes) and bends it, so meshes
## behind the hole are lensed too, not just the sky. Works in the editor and in game.

const LENS_SHADER: Shader = preload("black_hole_lens_4d.gdshader")

@export_range(0.01, 100.0, 0.01, "or_greater", "suffix:m") var schwarzschild_radius: float = 1.0
@export_range(0.0, 5.0, 0.01) var lens_strength: float = 1.0
## Reach of the effect, in multiples of the shadow radius.
@export_range(2.0, 200.0, 0.5) var influence_radius: float = 30.0
@export var draw_shadow: bool = true
@export var shadow_color: Color = Color.BLACK
@export var photon_ring_color: Color = Color(1.0, 0.78, 0.5)
@export_range(0.0, 20.0, 0.01) var photon_ring_intensity: float = 0.6
@export_range(0.001, 0.5, 0.001) var photon_ring_width: float = 0.04
## How quickly the effect fades as the hole moves off the camera's W slice (in meters of W).
## 0 = never fade.
@export_range(0.0, 100.0, 0.01, "or_greater") var w_falloff: float = 0.0
@export_group("Accretion Disk")
@export var disk_enabled: bool = true
## In Schwarzschild radii. 3 is the innermost stable orbit of a real (non-spinning) black hole.
@export_range(1.0, 20.0, 0.1) var disk_inner_radius: float = 3.0
@export_range(2.0, 60.0, 0.1) var disk_outer_radius: float = 12.0
## Temperature of the hottest part. ~4000 K = orange, ~7000 K = yellow-white, 15000+ K = blue-white.
@export_range(1000.0, 40000.0, 10.0, "suffix:K") var disk_temperature: float = 7000.0
@export_range(0.0, 50.0, 0.01) var disk_brightness: float = 2.0
@export_range(0.0, 1.0, 0.01) var disk_opacity: float = 0.9
@export_range(0.0, 1.0, 0.01) var disk_turbulence: float = 0.75
## Negative spins the other way.
@export_range(-10.0, 10.0, 0.01) var disk_rotation_speed: float = 1.0
## Makes the side moving toward the camera brighter and bluer. 0 = off, 1 = physical.
@export_range(0.0, 1.0, 0.01) var doppler_strength: float = 1.0
@export_range(0.0, 5.0, 0.01) var beaming_power: float = 3.0
## Quality vs. speed of the light-path tracing. Lower this if it's slow when the hole fills the screen.
@export_range(16, 400, 1) var march_steps: int = 180
@export_group("")
## Prints the camera-relative position every frame. Turn on if the hole looks stuck.
@export var debug_print: bool = false

var _quad: QuadMesh
# scenario RID -> { "instance": RID, "material": ShaderMaterial }
var _lenses: Dictionary = {}
var _rs4d: Object


func _enter_tree() -> void:
	_rs4d = Engine.get_singleton(&"RenderingServer4D") if Engine.has_singleton(&"RenderingServer4D") else null
	if _rs4d == null:
		push_warning("BlackHoleLens4D: RenderingServer4D not found, is the godot-4d addon enabled?")
		return
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	if not _rs4d.is_connected(&"pre_render", _on_pre_render):
		_rs4d.connect(&"pre_render", _on_pre_render)


func _exit_tree() -> void:
	if _rs4d != null and _rs4d.is_connected(&"pre_render", _on_pre_render):
		_rs4d.disconnect(&"pre_render", _on_pre_render)
	for scenario in _lenses:
		RenderingServer.free_rid(_lenses[scenario]["instance"])
	_lenses.clear()


func _on_pre_render(camera: Node, viewport: Viewport, engine: Object) -> void:
	if camera == null or viewport == null or engine == null:
		return
	var target := _find_3d_viewport(viewport, engine.get_friendly_name())
	if target == null:
		return
	var world := target.find_world_3d()
	if world == null:
		return
	var lens := _get_lens(world.scenario)
	var mat: ShaderMaterial = lens["material"]

	# Hide first, so if anything below fails the lens disappears instead of freezing on screen.
	RenderingServer.instance_set_visible(lens["instance"], false)
	var on := is_inside_tree() and is_visible_in_tree()
	# Camera-local 4D position, computed the same way the renderer places meshes:
	# inverse(camera global transform) * position. Its xyz is the 3D view-space position.
	var cam_basis_inv: Projection = (camera.call(&"get_global_basis") as Projection).inverse()
	var cam_pos: Vector4 = camera.get(&"global_position")
	var rel: Vector4 = cam_basis_inv * (global_position - cam_pos)
	if debug_print:
		print("BlackHoleLens4D: camera=", camera.name, " rel=", rel, " viewport=", target.name)
	var rs := schwarzschild_radius
	if w_falloff > 0.0:
		rs *= exp(-pow(rel.w / w_falloff, 2.0))
	if rs < 0.0005:
		on = false
	if not on:
		return

	mat.set_shader_parameter(&"lens_active", true)
	mat.set_shader_parameter(&"bh_position", Vector3(rel.x, rel.y, rel.z))
	mat.set_shader_parameter(&"schwarzschild_radius", rs)
	mat.set_shader_parameter(&"lens_strength", lens_strength)
	mat.set_shader_parameter(&"influence_radius", influence_radius)
	mat.set_shader_parameter(&"draw_shadow", draw_shadow)
	mat.set_shader_parameter(&"shadow_color", shadow_color)
	mat.set_shader_parameter(&"photon_ring_color", photon_ring_color)
	mat.set_shader_parameter(&"photon_ring_intensity", photon_ring_intensity)
	mat.set_shader_parameter(&"photon_ring_width", photon_ring_width)
	# Disk orientation in view space: this node's local Y is the disk normal, X a reference tangent.
	var my_basis: Projection = get_global_basis()
	mat.set_shader_parameter(&"disk_normal", _to_view_dir(cam_basis_inv * (my_basis * Vector4(0, 1, 0, 0)), Vector3.UP))
	mat.set_shader_parameter(&"disk_tangent", _to_view_dir(cam_basis_inv * (my_basis * Vector4(1, 0, 0, 0)), Vector3.RIGHT))
	mat.set_shader_parameter(&"time", Time.get_ticks_msec() / 1000.0)
	mat.set_shader_parameter(&"disk_enabled", disk_enabled)
	mat.set_shader_parameter(&"disk_inner_radius", disk_inner_radius)
	mat.set_shader_parameter(&"disk_outer_radius", disk_outer_radius)
	mat.set_shader_parameter(&"disk_temperature", disk_temperature)
	mat.set_shader_parameter(&"disk_brightness", disk_brightness)
	mat.set_shader_parameter(&"disk_opacity", disk_opacity)
	mat.set_shader_parameter(&"disk_turbulence", disk_turbulence)
	mat.set_shader_parameter(&"disk_rotation_speed", disk_rotation_speed)
	mat.set_shader_parameter(&"doppler_strength", doppler_strength)
	mat.set_shader_parameter(&"beaming_power", beaming_power)
	mat.set_shader_parameter(&"march_steps", march_steps)
	RenderingServer.instance_set_visible(lens["instance"], true)


# The 3D cross-section of a 4D direction (drops W), or a fallback if it points along W.
func _to_view_dir(v4: Vector4, fallback: Vector3) -> Vector3:
	var v3 := Vector3(v4.x, v4.y, v4.z)
	return v3.normalized() if v3.length() > 0.001 else fallback


# The viewport whose World3D holds the opaque 4D meshes and the sky for this engine.
func _find_3d_viewport(viewport: Viewport, engine_name: String) -> Viewport:
	match engine_name:
		"Wireframe Canvas":
			return null # Draws on a canvas, there is no 3D world to lens.
		"Combined":
			# Combined = viewport > projected SubViewport > cross-section SubViewport.
			# Lens the cross-section one: it has the sky and the solid meshes.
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
			return viewport # Cross-section, Projected, or a custom engine.


func _get_lens(scenario: RID) -> Dictionary:
	if _lenses.has(scenario):
		return _lenses[scenario]
	var mat := ShaderMaterial.new()
	mat.shader = LENS_SHADER
	mat.render_priority = Material.RENDER_PRIORITY_MAX # Draw after other transparent things.
	var instance := RenderingServer.instance_create2(_quad.get_rid(), scenario)
	RenderingServer.instance_geometry_set_material_override(instance, mat.get_rid())
	RenderingServer.instance_geometry_set_cast_shadows_setting(instance, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_set_ignore_culling(instance, true)
	var lens := {"instance": instance, "material": mat}
	_lenses[scenario] = lens
	return lens
