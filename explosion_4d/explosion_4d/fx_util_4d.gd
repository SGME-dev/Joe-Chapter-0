class_name FxUtil4D
extends RefCounted
## Helpers shared by the 4D effects in this folder.

# Must match the constants in the shaders that use make_needles().
const LATTICE: float = 0.14
const NEEDLE_HALF_LENGTH: float = 0.05
const NEEDLE_HALF_WIDTH: float = 0.02
# Must match the constants in the shaders that use make_blobs(). A blob has to fit inside half a lattice step.
const BLOB_RADIUS: float = 0.06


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


## A tetrahedral 3-sphere (the surface of a 4D ball) as a poly mesh. It starts from the 16 cells
## of an orthoplex, and splits each cell into 8 `subdivisions` times.
static func make_glome(subdivisions: int) -> ArrayPolyMesh4D:
	var data := _glome_data(subdivisions)
	return FxUtil4D.poly_mesh_from_tetrahedra(data[0], data[1])


# The vertices and tetrahedra of a unit glome: [PackedVector4Array, Array[PackedInt32Array]].
static func _glome_data(subdivisions: int) -> Array:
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

	return [vertices, cells]


## A field of small glomes (4D balls), each on its own point of the same lattice as the needles.
## Every one is a copy of a unit glome shrunk to BLOB_RADIUS, so a shader can tell a blob's centre
## and which blob it is from any of its vertices, and then put the whole thing somewhere else.
static func make_blobs(count: int, subdivisions: int) -> ArrayPolyMesh4D:
	var points := _lattice_points()
	count = mini(count, points.size())
	var glome := _glome_data(subdivisions)
	var glome_vertices: PackedVector4Array = glome[0]
	var glome_cells: Array[PackedInt32Array] = glome[1]
	var vertices := PackedVector4Array()
	var tetrahedra: Array[PackedInt32Array] = []
	for n in count:
		var centre := Vector4(points[n]) * LATTICE
		var base: int = vertices.size()
		for v in glome_vertices:
			vertices.append(centre + v * BLOB_RADIUS)
		for cell in glome_cells:
			tetrahedra.append(PackedInt32Array([base + cell[0], base + cell[1], base + cell[2], base + cell[3]]))
	return FxUtil4D.poly_mesh_from_tetrahedra(vertices, tetrahedra)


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


## A field of tiny needles, each on its own point of a 4D lattice. A needle is a tetrahedron
## stretched along X, which makes a 4D prism, and a prism's boundary is two tetrahedron caps plus
## four triangular prisms of three tetrahedra each, so 14 tetrahedra per needle.
static func make_needles(count: int) -> ArrayPolyMesh4D:
	var points := _lattice_points()
	count = mini(count, points.size())

	var corners := [Vector3(1, 1, 1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(-1, -1, 1)]
	var vertices := PackedVector4Array()
	var tetrahedra: Array[PackedInt32Array] = []
	for n in count:
		var centre := Vector4(points[n]) * LATTICE
		var base: int = vertices.size()
		# Four corners at the tail end (x = -), then the same four at the head end (x = +).
		for end in [-1.0, 1.0]:
			for c in corners:
				vertices.append(centre + Vector4(end * NEEDLE_HALF_LENGTH, c.x, c.y, c.z) * Vector4(1, NEEDLE_HALF_WIDTH, NEEDLE_HALF_WIDTH, NEEDLE_HALF_WIDTH))
		tetrahedra.append(PackedInt32Array([base, base + 1, base + 2, base + 3]))
		tetrahedra.append(PackedInt32Array([base + 4, base + 5, base + 6, base + 7]))
		for omitted in 4:
			var tri: Array[int] = []
			for k in 4:
				if k != omitted:
					tri.append(k)
			var a0: int = base + tri[0]
			var a1: int = base + tri[1]
			var a2: int = base + tri[2]
			tetrahedra.append(PackedInt32Array([a0, a1, a2, a0 + 4]))
			tetrahedra.append(PackedInt32Array([a1, a2, a0 + 4, a1 + 4]))
			tetrahedra.append(PackedInt32Array([a2, a0 + 4, a1 + 4, a2 + 4]))
	return FxUtil4D.poly_mesh_from_tetrahedra(vertices, tetrahedra)
