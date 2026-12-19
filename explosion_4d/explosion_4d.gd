@tool
class_name Explosion4D
extends Node4D
## A 4D explosion: a billowing fireball plus flying tetrahedral shards.
##
## At runtime it plays once when added to the tree. In the editor, drag `progress` to scrub
## through it, or turn on `preview_loop` to watch it repeat.

signal finished

## Size of the blast.
@export var radius: float = 3.0:
	set(value):
		radius = value
		_update_scale()
## Seconds the blast lasts.
@export_range(0.1, 10.0, 0.05, "or_greater") var duration: float = 1.8
## Play as soon as the node enters the tree (game only).
@export var autoplay: bool = true
## Remove the node when the explosion ends (game only).
@export var free_when_done: bool = true
## Editor only: how far through the explosion to show.
@export_range(0.0, 1.0, 0.001) var progress: float = 0.3:
	set(value):
		progress = value
		_apply(progress)
## Editor only: replay the explosion over and over.
@export var preview_loop: bool = false:
	set(value):
		preview_loop = value
		_time = progress * duration
		set_process(is_inside_tree() and (_playing or preview_loop))

# Meshes are unit sized and shared by every explosion.
static var _meshes: Dictionary = {}

const SHADER: Shader = preload("explosion_4d.gdshader")

var _materials: Array[ShaderMaterial] = []
var _instances: Array[MeshInstance4D] = []
var _time: float = 0.0
var _playing: bool = false


func _ready() -> void:
	# Meshes are built from child nodes made here, which the editor must not save into the scene.
	_add_layer(3, false) # 8192 tetrahedra: fireball.
	_add_layer(1, true) # 128 tetrahedra: shards.
	_apply(progress)
	if Engine.is_editor_hint():
		set_process(preview_loop)
		_use_cross_section_in_editor.call_deferred()
	else:
		set_process(false)
		if autoplay:
			play()


## Restarts the explosion with a new random shape.
func play() -> void:
	var new_seed: float = randf() * 50.0
	_set_seed(new_seed)
	_time = 0.0
	_playing = true
	_apply(0.0)
	set_process(true)


func _process(delta: float) -> void:
	_time += delta
	var t: float = _time / duration
	if Engine.is_editor_hint() and preview_loop and t >= 1.0:
		# Linger a moment on the empty end so the loop reads as separate blasts.
		if t >= 1.25:
			_time = 0.0
			_set_seed(randf() * 50.0)
		_apply(minf(t, 1.0))
		return
	_apply(minf(t, 1.0))
	if t >= 1.0 and _playing:
		_playing = false
		set_process(false)
		finished.emit()
		if free_when_done and not Engine.is_editor_hint():
			queue_free()


## The 4D editor viewport's "Automatic" renderer draws plain wireframes, and only the Cross-section
## renderer can run the explosion shader. So pick it from the viewport's View > Rendering Engine
## menu, exactly as if it had been clicked. This only happens if another renderer is selected.
func _use_cross_section_in_editor() -> void:
	# Looked up by name, so that exported games (which have no editor classes) still compile.
	var main_screen: Control = Engine.get_singleton(&"EditorInterface").get_editor_main_screen()
	var menu := main_screen.find_child("RenderingEngine", true, false) as PopupMenu
	if menu == null:
		return # Not a godot-4d build with the 4D editor.
	for index in menu.item_count:
		if menu.get_item_text(index) != "Cross-section":
			continue
		if not menu.is_item_checked(index):
			print("Explosion4D: switching the 4D viewport to the Cross-section renderer (View > Rendering Engine), the only one that can draw the explosion.")
			menu.id_pressed.emit(menu.get_item_id(index))
		return


func _set_seed(value: float) -> void:
	for material in _materials:
		material.set_shader_parameter(&"seed", value)


func _apply(value: float) -> void:
	for material in _materials:
		material.set_shader_parameter(&"progress", value)


func _update_scale() -> void:
	for instance in _instances:
		# The mesh has radius 1, so the node's scale sets the size.
		instance.scale = Vector4.ONE * radius


func _add_layer(subdivisions: int, shards: bool) -> void:
	if not _meshes.has(subdivisions):
		_meshes[subdivisions] = _make_glome(subdivisions)
	# A TetraMaterial4D owns a normal Godot ShaderMaterial for each renderer. For the cross-section
	# renderer that is the one that matters, so it is simply given the explosion shader. This works
	# on every godot-4d version, unlike subclassing Material4D, which only newer versions allow.
	var material_4d := TetraMaterial4D.new()
	var material: ShaderMaterial = material_4d.get_cross_section_material_3d()
	material.shader = SHADER
	material.set_shader_parameter(&"shard_mode", shards)
	material.set_shader_parameter(&"progress", progress)
	_materials.append(material)

	var instance := MeshInstance4D.new()
	instance.mesh = _meshes[subdivisions]
	instance.material_override = material_4d
	_instances.append(instance)
	_update_scale()
	# No owner is set, so these stay out of the saved scene.
	add_child(instance, false, Node.INTERNAL_MODE_FRONT)


## A tetrahedral 3-sphere (the surface of a 4D ball) as a poly mesh. It starts from the 16 cells
## of an orthoplex, and splits each cell into 8 `subdivisions` times.
static func _make_glome(subdivisions: int) -> ArrayPolyMesh4D:
	var vertices := PackedVector4Array([
		Vector4(1, 0, 0, 0), Vector4(-1, 0, 0, 0), Vector4(0, 1, 0, 0), Vector4(0, -1, 0, 0),
		Vector4(0, 0, 1, 0), Vector4(0, 0, -1, 0), Vector4(0, 0, 0, 1), Vector4(0, 0, 0, -1),
	])
	var cells: Array[PackedInt32Array] = []
	for x in [0, 1]:
		for y in [2, 3]:
			for z in [4, 5]:
				for w in [6, 7]:
					cells.append(PackedInt32Array([x, y, z, w]))

	var midpoints: Dictionary = {}
	var midpoint := func(a: int, b: int) -> int:
		var key := Vector2i(mini(a, b), maxi(a, b))
		if not midpoints.has(key):
			midpoints[key] = vertices.size()
			vertices.append((vertices[a] + vertices[b]).normalized())
		return midpoints[key]

	for _level in subdivisions:
		var next: Array[PackedInt32Array] = []
		for c in cells:
			var ab: int = midpoint.call(c[0], c[1])
			var ac: int = midpoint.call(c[0], c[2])
			var ad: int = midpoint.call(c[0], c[3])
			var bc: int = midpoint.call(c[1], c[2])
			var bd: int = midpoint.call(c[1], c[3])
			var cd: int = midpoint.call(c[2], c[3])
			# Four corner tetrahedra, then the middle octahedron cut along ac-bd.
			for child in [
					[c[0], ab, ac, ad], [ab, c[1], bc, bd], [ac, bc, c[2], cd], [ad, bd, cd, c[3]],
					[ac, bd, ab, ad], [ac, bd, ad, cd], [ac, bd, cd, bc], [ac, bd, bc, ab]]:
				next.append(PackedInt32Array(child))
		cells = next

	# Poly meshes are built from vertices, then edges between vertices, then faces made of edges,
	# then cells made of faces. Shared edges and faces are only stored once. Everything is handed
	# over in one go, because adding thousands of elements one at a time gets very slow.
	var edge_indices := PackedInt32Array()
	var edge_of: Dictionary = {}
	var edge := func(a: int, b: int) -> int:
		var key := Vector2i(mini(a, b), maxi(a, b))
		if not edge_of.has(key):
			edge_of[key] = edge_indices.size() / 2
			edge_indices.append_array([key.x, key.y])
		return edge_of[key]

	var faces: Array[PackedInt32Array] = []
	var face_of: Dictionary = {}
	var face := func(a: int, b: int, c: int) -> int:
		var sorted := [a, b, c]
		sorted.sort()
		var key := Vector3i(sorted[0], sorted[1], sorted[2])
		if not face_of.has(key):
			face_of[key] = faces.size()
			faces.append(PackedInt32Array([edge.call(a, b), edge.call(b, c), edge.call(c, a)]))
		return face_of[key]

	var cell_faces: Array[PackedInt32Array] = []
	for c in cells:
		cell_faces.append(PackedInt32Array([
			face.call(c[0], c[1], c[2]), face.call(c[0], c[1], c[3]),
			face.call(c[0], c[2], c[3]), face.call(c[1], c[2], c[3])]))

	var mesh := ArrayPolyMesh4D.new()
	# Older godot-4d versions call this one `set_poly_cell_vertices`.
	if mesh.has_method(&"set_poly_cell_vertex_positions"):
		mesh.call(&"set_poly_cell_vertex_positions", vertices)
	else:
		mesh.call(&"set_poly_cell_vertices", vertices)
	mesh.set_edge_indices(edge_indices)
	# Index 0 holds the faces (made of edges), index 1 holds the cells (made of faces).
	var poly_cell_indices: Array[Array] = [faces, cell_faces]
	mesh.set_poly_cell_indices(poly_cell_indices)
	return mesh
