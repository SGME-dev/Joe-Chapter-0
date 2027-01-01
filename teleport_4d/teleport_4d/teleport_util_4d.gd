class_name TeleportUtil4D
extends RefCounted
## Helpers for Teleport4D: building meshes and materials. This folder doesn't need the others.

# Must match the constants in teleport_4d.gdshader. A particle has to fit inside half a lattice step.
const LATTICE: float = 0.14
const PARTICLE_HALF: float = 0.04


## Builds a poly mesh out of tetrahedra. `tetrahedra` holds four vertex indices per entry.
## A poly mesh stores vertices, then edges between vertices, then faces made of edges, then cells
## made of faces. Shared edges and faces are stored once, and everything is handed to the mesh in
## one go, because adding thousands of elements one at a time gets very slow.
static func poly_mesh_from_tetrahedra(vertices: PackedVector4Array, tetrahedra: Array[PackedInt32Array]) -> ArrayPolyMesh4D:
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
	for t in tetrahedra:
		cell_faces.append(PackedInt32Array([
			face.call(t[0], t[1], t[2]), face.call(t[0], t[1], t[3]),
			face.call(t[0], t[2], t[3]), face.call(t[1], t[2], t[3])]))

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


## Makes a material that draws with `shader` in the cross-section renderer. A TetraMaterial4D owns a
## normal Godot ShaderMaterial for each renderer, so that one is simply given the shader. Unlike
## subclassing Material4D, this works on every godot-4d version.
static func make_material(shader: Shader) -> TetraMaterial4D:
	var material_4d := TetraMaterial4D.new()
	material_4d.get_cross_section_material_3d().shader = shader
	return material_4d


## The 4D editor viewport's "Automatic" renderer draws plain wireframes, and only the Cross-section
## renderer can run these shaders. So pick it from the viewport's View > Rendering Engine menu,
## exactly as if it had been clicked. This only happens if another renderer is selected.
static func use_cross_section_in_editor() -> void:
	# Looked up by name, so that exported games (which have no editor classes) still compile.
	var main_screen: Control = Engine.get_singleton(&"EditorInterface").get_editor_main_screen()
	var menu := main_screen.find_child("RenderingEngine", true, false) as PopupMenu
	if menu == null:
		return # Not a godot-4d build with the 4D editor.
	for index in menu.item_count:
		if menu.get_item_text(index) != "Cross-section":
			continue
		if not menu.is_item_checked(index):
			print("4D effects: switching the 4D viewport to the Cross-section renderer (View > Rendering Engine), the only one that can draw them.")
			menu.id_pressed.emit(menu.get_item_id(index))
		return


## A field of tiny tesseracts (4D cubes), each on its own point of a 4D lattice. A tesseract has
## eight cube-shaped cells, and each is cut into six tetrahedra. The cross-section renderer slices a
## tesseract into a cube, or a stretched shape between a cube and a hexagonal prism, depending on how
## the slice meets it. Every particle is a copy of the same tesseract, so a shader can tell which
## particle a vertex belongs to, and where its middle is, and then put the whole thing somewhere else.
static func make_tesseracts(count: int) -> ArrayPolyMesh4D:
	var points := _lattice_points()
	count = mini(count, points.size())
	var corners := PackedVector4Array()
	for corner in 16:
		corners.append(Vector4(
				1.0 if (corner & 1) != 0 else -1.0, 1.0 if (corner & 2) != 0 else -1.0,
				1.0 if (corner & 4) != 0 else -1.0, 1.0 if (corner & 8) != 0 else -1.0))
	# The eight cubes of a tesseract: one for each axis fixed to one of its two ends. A cube is cut
	# into six tetrahedra, one for each order of walking its three free axes.
	var template: Array[PackedInt32Array] = []
	var orders := [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
	for fixed_axis in 4:
		var free_axes: Array[int] = []
		for axis in 4:
			if axis != fixed_axis:
				free_axes.append(axis)
		for end in 2:
			for order in orders:
				var index: int = end << fixed_axis
				var path := PackedInt32Array([index])
				for step in order:
					index |= 1 << free_axes[step]
					path.append(index)
				template.append(path)
	var vertices := PackedVector4Array()
	var tetrahedra: Array[PackedInt32Array] = []
	for n in count:
		var centre := Vector4(points[n]) * LATTICE
		var base: int = vertices.size()
		for corner in corners:
			vertices.append(centre + corner * PARTICLE_HALF)
		for path in template:
			tetrahedra.append(PackedInt32Array([base + path[0], base + path[1], base + path[2], base + path[3]]))
	return TeleportUtil4D.poly_mesh_from_tetrahedra(vertices, tetrahedra)


# Every lattice point inside the ball, in a fixed random order so the same ones always come first.
static func _lattice_points() -> Array[Vector4i]:
	var points: Array[Vector4i] = []
	var reach: int = int(ceil(0.93 / LATTICE))
	for x in range(-reach, reach + 1):
		for y in range(-reach, reach + 1):
			for z in range(-reach, reach + 1):
				for w in range(-reach, reach + 1):
					var point := Vector4i(x, y, z, w)
					if Vector4(point).length() * LATTICE <= 0.93:
						points.append(point)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for i in range(points.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var swap: Vector4i = points[i]
		points[i] = points[j]
		points[j] = swap
	return points
