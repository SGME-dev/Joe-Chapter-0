@tool
class_name BlackHole4D2
extends Node4D
## A black hole built from the PolyMesh files: a black shadow, a glowing disk, two jets, and a
## thin ring that always turns to face the camera (it fakes the light bent around the shadow).
## Put the four black_hole_*_poly.tres files in the same folder as this script, or assign them below.
##
## Add it as a normal node (Add Node > BlackHole4D). Scale or move the node to resize it.

@export_group("Meshes")
## Leave empty to load black_hole_horizon_poly.tres from this script's folder.
@export var horizon_mesh: Mesh4D
@export var disk_mesh: Mesh4D
@export var jets_mesh: Mesh4D
@export var halo_mesh: Mesh4D

@export_group("Size")
## Radius of the black shadow. A real black hole's shadow is 2.6 times the horizon radius.
@export_range(1.0, 5.0, 0.01, "or_greater") var shadow_scale := 2.6:
	set(value):
		shadow_scale = value
		_apply()
## Makes the disk bigger or smaller. At 1.25 it starts just outside the shadow.
@export_range(0.5, 3.0, 0.01, "or_greater") var disk_scale := 1.25:
	set(value):
		disk_scale = value
		_apply()
@export var show_jets := true:
	set(value):
		show_jets = value
		_apply()

@export_group("Colours")
## Values above 1 glow brighter than white once the tonemapper is on (AgX or Filmic).
@export var disk_color := Color(6.0, 2.4, 0.6):
	set(value):
		disk_color = value
		_apply()
@export var halo_color := Color(8.0, 5.0, 2.5):
	set(value):
		halo_color = value
		_apply()
@export var jet_color := Color(2.0, 3.5, 8.0):
	set(value):
		jet_color = value
		_apply()

@export_group("Light")
## A light in the middle so nearby objects are lit as if the disk glowed. 0 turns it off.
@export_range(0.0, 20.0, 0.1, "or_greater") var light_energy := 3.0:
	set(value):
		light_energy = value
		_apply()
@export var light_color := Color(1.0, 0.5, 0.25):
	set(value):
		light_color = value
		_apply()
@export_range(1.0, 500.0, 1.0, "or_greater") var light_range := 60.0:
	set(value):
		light_range = value
		_apply()

var _horizon: MeshInstance4D
var _disk: MeshInstance4D
var _jets: MeshInstance4D
var _halo: MeshInstance4D
var _glow: OmniLight4D

func _ready() -> void:
	_horizon = _make_part("Horizon", horizon_mesh, "black_hole_horizon_poly.tres", Color(0.0, 0.0, 0.0))
	_disk = _make_part("Disk", disk_mesh, "black_hole_disk_poly.tres", disk_color)
	_jets = _make_part("Jets", jets_mesh, "black_hole_jets_poly.tres", jet_color)
	_halo = _make_part("Halo", halo_mesh, "black_hole_halo_poly.tres", halo_color)
	_glow = get_node_or_null("Glow") as OmniLight4D
	if _glow == null:
		_glow = OmniLight4D.new()
		_glow.name = "Glow"
		add_child(_glow)
	_apply()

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
	_disk.scale = Vector4.ONE * disk_scale
	_jets.scale = Vector4.ONE * shadow_scale * 0.7
	_jets.visible = show_jets
	_set_color(_disk, disk_color)
	_set_color(_halo, halo_color)
	_set_color(_jets, jet_color)
	_glow.light_color = light_color
	_glow.light_energy = light_energy
	_glow.omni_range_meters = light_range
	_glow.visible = light_energy > 0.0

func _process(_delta: float) -> void:
	if _halo == null:
		return
	var tree := get_tree()
	if tree == null:
		return
	var camera = RenderingServer4D.get_current_camera(tree.root)
	if camera == null:
		return
	# The ring is thin along its Z axis, so turning Z towards the camera makes it face the viewer.
	_halo.look_at(camera.get_global_position(), Vector4(0.0, 1.0, 0.0, 0.0))
