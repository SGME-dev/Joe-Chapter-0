@tool
class_name BlackHole4D
extends Node4D
## A black hole built from the PolyMesh files: a round black shadow, a thin bright ring that always turns to face the camera (it fakes
## the light bent around the shadow), a warped-space grid, optional jets, and optional sky lensing.
## Put the black_hole_*_poly.tres files in the same folder as this script, or assign them below.
## The accretion disk is drawn by BlackHoleLens4D (black_hole_lens_4d.gd), not by meshes here.
##
## Add it as a normal node (Add Node > BlackHole4D). Move or scale the node to place and resize it.

@export_group("Meshes")
## Leave these empty to load the black_hole_*_poly.tres files from this script's folder.
@export var horizon_mesh: Mesh4D
@export var halo_mesh: Mesh4D
@export var jets_mesh: Mesh4D

@export_group("Size")
## Radius of the black shadow. A real black hole's shadow is 2.6 times the horizon radius.
@export_range(1.0, 5.0, 0.01, "or_greater") var shadow_scale := 2.6:
	set(value):
		shadow_scale = value
		_apply()
@export var show_jets := false:
	set(value):
		show_jets = value
		_apply()

@export_group("Colours")
## The thin ring around the shadow.
@export var halo_color := Color(2.5, 2.0, 1.4):
	set(value):
		halo_color = value
		_apply()
@export var jet_color := Color(0.4, 0.7, 1.6):
	set(value):
		jet_color = value
		_apply()

@export_group("Space warp")
## A glowing 3D grid that shows space bent around the hole: its lines are pulled in towards the
## shadow and sag into a funnel. It is a picture of the warping, not real light bending.
@export var show_warp_grid := true:
	set(value):
		show_warp_grid = value
		_warp_dirty = true
## How far the grid reaches, in shadow radii.
@export_range(1.5, 12.0, 0.1, "or_greater") var warp_extent := 4.5:
	set(value):
		warp_extent = value
		_warp_dirty = true
## Gap between grid lines, in shadow radii. Smaller means more lines (and more to draw).
@export_range(0.3, 3.0, 0.05, "or_greater") var warp_spacing := 0.9:
	set(value):
		warp_spacing = value
		_warp_dirty = true
## Segments per gap, so the lines curve smoothly.
@export_range(1, 8, 1) var warp_smoothness := 4:
	set(value):
		warp_smoothness = value
		_warp_dirty = true
## How far the grid sags towards the hole.
@export_range(0.0, 3.0, 0.01, "or_greater") var warp_depth := 1.1:
	set(value):
		warp_depth = value
		_warp_dirty = true
## How strongly the lines are pulled in towards the shadow. 0 leaves them straight.
@export_range(0.0, 0.8, 0.01) var warp_squeeze := 0.5:
	set(value):
		warp_squeeze = value
		_warp_dirty = true
## How wide the warped region is, in shadow radii.
@export_range(0.3, 4.0, 0.05) var warp_core := 1.2:
	set(value):
		warp_core = value
		_warp_dirty = true
@export var warp_color := Color(0.25, 0.7, 1.4):
	set(value):
		warp_color = value
		_apply()
@export_range(0.001, 0.2, 0.001) var warp_line_thickness := 0.02:
	set(value):
		warp_line_thickness = value
		_apply()

@export_group("Light")
## Two lights, one above and one below the disk, so it lights its surroundings and the disk itself is lit. 0 turns them off.
@export_range(0.0, 20.0, 0.1, "or_greater") var light_energy := 3.0:
	set(value):
		light_energy = value
		_apply()
@export var light_color := Color(1.0, 0.55, 0.3):
	set(value):
		light_color = value
		_apply()
@export_range(1.0, 500.0, 1.0, "or_greater") var light_range := 60.0:
	set(value):
		light_range = value
		_apply()
## How far the lights are above and below the disk.
@export_range(0.5, 10.0, 0.1, "or_greater") var light_height := 2.0:
	set(value):
		light_height = value
		_apply()

@export_group("Sky lensing")
## ShaderMaterial using a sky shader that warps EYEDIR around black_hole_dir.
@export var sky_lens_material: ShaderMaterial:
	set(value):
		sky_lens_material = value
		_update_sky_lensing(null)
@export var enable_sky_lensing := true:
	set(value):
		enable_sky_lensing = value
		_update_sky_lensing(null)
@export_range(0.0, 0.5, 0.001, "or_greater") var sky_lensing_strength := 0.03:
	set(value):
		sky_lensing_strength = value
		_update_sky_lensing(null)
@export_range(0.0, 1.0, 0.001, "or_greater") var sky_shadow_radius := 0.06:
	set(value):
		sky_shadow_radius = value
		_update_sky_lensing(null)

var _horizon: MeshInstance4D
var _halo: MeshInstance4D
var _jets: MeshInstance4D
var _warp: MeshInstance4D
var _warp_dirty := true
var _light_up: OmniLight4D
var _light_down: OmniLight4D

func _ready() -> void:
	_horizon = _make_part("Horizon", horizon_mesh, "black_hole_horizon_poly.tres", Color(0.0, 0.0, 0.0))
	# The old mesh disk is replaced by BlackHoleLens4D's ray-traced disk. Remove any left over.
	for old_name in ["DiskHot", "DiskWarm", "DiskCool"]:
		var old_part := get_node_or_null(old_name)
		if old_part != null:
			old_part.queue_free()
	_halo = _make_part("Halo", halo_mesh, "black_hole_halo_poly.tres", halo_color)
	_jets = _make_part("Jets", jets_mesh, "black_hole_jets_poly.tres", jet_color)
	_warp = get_node_or_null("WarpGrid") as MeshInstance4D
	if _warp == null:
		_warp = MeshInstance4D.new()
		_warp.name = "WarpGrid"
		add_child(_warp)
	_warp.material_override = WireMaterial4D.new()
	_light_up = _make_light("LightAbove")
	_light_down = _make_light("LightBelow")
	_apply()

func _make_light(light_name: String) -> OmniLight4D:
	var light := get_node_or_null(light_name) as OmniLight4D
	if light == null:
		light = OmniLight4D.new()
		light.name = light_name
		add_child(light)
	return light

func _make_part(part_name: String, mesh: Mesh4D, file_name: String, color: Color) -> MeshInstance4D:
	var instance := get_node_or_null(part_name) as MeshInstance4D
	if instance == null:
		instance = MeshInstance4D.new()
		instance.name = part_name
		add_child(instance)
	if mesh == null:
		var path: String = (get_script() as Script).resource_path.get_base_dir().path_join(file_name)
		if ResourceLoader.exists(path):
			mesh = load(path)
		else:
			push_warning("BlackHole4D: could not find %s. Put it beside black_hole_4d.gd or assign the mesh." % path)
	instance.mesh = mesh
	var material := PolyMaterial4D.new()
	material.albedo_color = color
	instance.material_override = material
	return instance

func _set_color(instance: MeshInstance4D, color: Color) -> void:
	if instance != null and instance.material_override != null:
		instance.material_override.albedo_color = color

func _apply() -> void:
	if _horizon == null:
		return # not built yet
	_horizon.scale = Vector4.ONE * shadow_scale
	_halo.scale = Vector4.ONE * shadow_scale
	_jets.scale = Vector4.ONE * shadow_scale * 0.7
	_jets.visible = show_jets
	_warp.scale = Vector4.ONE * shadow_scale
	var wire_material := _warp.material_override as WireMaterial4D
	if wire_material != null:
		wire_material.albedo_color = warp_color
		wire_material.line_thickness = warp_line_thickness
	_set_color(_halo, halo_color)
	_set_color(_jets, jet_color)
	var offset := Vector4(0.0, light_height, 0.0, 0.0)
	for pair in [[_light_up, offset], [_light_down, -offset]]:
		var light: OmniLight4D = pair[0]
		light.position = pair[1]
		light.light_color = light_color
		light.light_energy = light_energy
		light.omni_range_meters = light_range
		light.visible = light_energy > 0.0

func _update_sky_lensing(camera: Object) -> void:
	if sky_lens_material == null:
		return
	if not enable_sky_lensing:
		sky_lens_material.set_shader_parameter("lensing_strength", 0.0)
		return
	if camera == null or not camera.has_method("get_global_position"):
		return
	
	var cam_pos: Vector4 = camera.get_global_position()
	var delta_4d: Vector4 = global_position - cam_pos
	var dist_4d := maxf(delta_4d.length(), 0.001)
	
	var dir_3d := Vector3(delta_4d.x, delta_4d.y, delta_4d.z)
	if "global_transform" in camera and camera.global_transform is Transform4D:
		var cam_basis: Basis4D = camera.global_transform.basis
		# Project delta_4d into camera-local XYZ coordinates via dot products with basis axes
		var local_xyz := Vector3(
			delta_4d.dot(cam_basis.x),
			delta_4d.dot(cam_basis.y),
			delta_4d.dot(cam_basis.z)
		)
		if local_xyz.length_squared() > 0.000001:
			var n := local_xyz.normalized()
			var world_4d: Vector4 = cam_basis.x * n.x + cam_basis.y * n.y + cam_basis.z * n.z
			dir_3d = Vector3(world_4d.x, world_4d.y, world_4d.z)
	
	if dir_3d.length_squared() > 0.000001:
		sky_lens_material.set_shader_parameter("black_hole_dir", dir_3d.normalized())
	
	var node_scale_avg := (scale.x + scale.y + scale.z + scale.w) * 0.25
	var effective_strength := (sky_lensing_strength * maxf(node_scale_avg * shadow_scale, 0.1)) / dist_4d
	var effective_radius := clampf((sky_shadow_radius * maxf(node_scale_avg * shadow_scale, 0.1)) / dist_4d, 0.0, 0.95)
	
	sky_lens_material.set_shader_parameter("lensing_strength", effective_strength)
	sky_lens_material.set_shader_parameter("schwarzschild_radius", effective_radius)


## One grid point, in shadow radii. p holds the X, Z and W coordinates. Returns the new vertex
## index, or -1 if the point is outside the grid or inside the shadow.
func _warp_point(p: Vector3, vertices: PackedVector4Array) -> int:
	var rho := p.length()
	if rho > warp_extent:
		return -1
	# Pull points in towards the centre (strongest near the hole), then let them sag into a funnel.
	var core2 := warp_core * warp_core
	var pull := 1.0 - warp_squeeze * core2 / (rho * rho + core2)
	var q := p * pull
	var q_len := q.length()
	if q_len < 1.02:
		return -1
	var sag := -warp_depth / sqrt(1.0 + (q_len / warp_core) * (q_len / warp_core))
	vertices.append(Vector4(q.x, sag, q.y, q.z))
	return vertices.size() - 1

func _rebuild_warp() -> void:
	_warp_dirty = false
	if _warp == null:
		return
	_warp.visible = show_warp_grid
	if not show_warp_grid:
		return
	var vertices := PackedVector4Array()
	var edges := PackedInt32Array()
	var cells := maxi(1, roundi(warp_extent / warp_spacing))
	var step := warp_spacing / float(warp_smoothness)
	# Grid lines along X, along Z and along W, each cut into short segments.
	for axis in 3:
		for i in range(-cells, cells + 1):
			for j in range(-cells, cells + 1):
				var previous := -1
				for k in range(-cells * warp_smoothness, cells * warp_smoothness + 1):
					var p := Vector3.ZERO
					p[axis] = k * step
					p[(axis + 1) % 3] = i * warp_spacing
					p[(axis + 2) % 3] = j * warp_spacing
					var index := _warp_point(p, vertices)
					if index >= 0 and previous >= 0:
						edges.append(previous)
						edges.append(index)
					previous = index
	var mesh := ArrayWireMesh4D.new()
	# Older godot-4d versions call the vertex property "vertices".
	mesh.set("vertex_positions" if "vertex_positions" in mesh else "vertices", vertices)
	mesh.set("edge_indices", edges)
	_warp.mesh = mesh

func _process(_delta: float) -> void:
	if _warp_dirty:
		_rebuild_warp()
	if _halo == null:
		return
	# The ring is thin along its Z axis, so turning Z towards the camera makes it face the viewer.
	# get_viewport() also finds the editor's own 4D view, so it works while editing.
	var camera = RenderingServer4D.get_current_camera(get_viewport())
	if camera == null:
		return
	_halo.look_at(camera.get_global_position(), Vector4(0.0, 1.0, 0.0, 0.0))
	_update_sky_lensing(camera)
