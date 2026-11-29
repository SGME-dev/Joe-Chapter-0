@tool
extends Node

@export var mesh_to_split: ArrayPolyMesh4D # Drag human_poly.off or a _poly.tres part here
@export var output_prefix: String = "parts_" # e.g. "grey_" or "brown_"
@export var run_split: bool = false:
	set(value):
		if value:
			split_by_x_and_z()
			run_split = false

func split_by_x_and_z() -> void:
	if mesh_to_split == null:
		push_warning("Please assign an ArrayPolyMesh4D resource to mesh_to_split.")
		return

	var groups := {
		"Foot":     {"min_path": ^"Marker4D",   "max_path": ^"Marker4D4"},
		"Shin":     {"min_path": ^"Marker4D2",  "max_path": ^"Marker4D11"},
		"Thigh":    {"min_path": ^"Marker4D12", "max_path": ^"Marker4D3"},
		"Hand":     {"min_path": ^"Marker4D5",  "max_path": ^"Marker4D6"},
		"Forearm":  {"min_path": ^"Marker4D9",  "max_path": ^"Marker4D7"},
		"Upperarm": {"min_path": ^"Marker4D10", "max_path": ^"Marker4D8"},
	}

	for part_name in groups.keys():
		var min_marker := get_node_or_null(groups[part_name]["min_path"])
		var max_marker := get_node_or_null(groups[part_name]["max_path"])
		if min_marker == null or max_marker == null:
			push_warning("Missing marker node(s) for group '%s'; skipping." % part_name)
			continue

		var low := Vector2(
			minf(min_marker.position.x, max_marker.position.x),
			minf(min_marker.position.z, max_marker.position.z)
		)
		var high := Vector2(
			maxf(min_marker.position.x, max_marker.position.x),
			maxf(min_marker.position.z, max_marker.position.z)
		)

		var new_mesh := _split_poly(low, high)
		if new_mesh == null:
			print("Skipped empty group: ", part_name)
			continue

		var save_path: String = "res://" + output_prefix + part_name.to_lower() + "_poly.tres"
		var err := ResourceSaver.save(new_mesh, save_path)
		if err == OK:
			print("Saved: ", save_path)
		else:
			push_error("Could not save %s: %s" % [save_path, error_string(err)])

func _inside(point: Vector4, low: Vector2, high: Vector2) -> bool:
	return point.x >= low.x and point.x <= high.x and point.z >= low.y and point.z <= high.y

func _split_poly(low: Vector2, high: Vector2) -> ArrayPolyMesh4D:
	var old_verts: PackedVector4Array = mesh_to_split.get("poly_cell_vertices")
	var old_edges: PackedInt32Array = mesh_to_split.get("edge_indices")
	var old_dims: Array = mesh_to_split.get("poly_cell_indices")

	if old_verts.is_empty() or old_dims.size() < 2:
		push_error("This PolyMesh has no vertices or 3D cells to split.")
		return null

	var old_faces: Array = old_dims[0]
	var old_cells: Array = old_dims[1]

	# 1. Keep 3D cells whose centroid lies inside the [X, Z] box
	var kept_cells: Array = []
	var used_faces := {}
	for cell in old_cells:
		var cell_verts := {}
		for f in cell:
			for e in old_faces[f]:
				cell_verts[old_edges[e * 2]] = true
				cell_verts[old_edges[e * 2 + 1]] = true
		if cell_verts.is_empty():
			continue

		var centre := Vector4.ZERO
		for v in cell_verts:
			centre += old_verts[v]
		centre /= float(cell_verts.size())

		if _inside(centre, low, high):
			kept_cells.append(cell)
			for f in cell:
				used_faces[f] = true

	if kept_cells.is_empty():
		return null

	# 2. Collect edges and vertices referenced by kept faces
	var used_edges := {}
	for f in used_faces:
		for e in old_faces[f]:
			used_edges[e] = true

	var used_verts := {}
	for e in used_edges:
		used_verts[old_edges[e * 2]] = true
		used_verts[old_edges[e * 2 + 1]] = true

	# 3. Remap indices while preserving relative ordering
	var vert_map := _renumber(used_verts)
	var edge_map := _renumber(used_edges)
	var face_map := _renumber(used_faces)

	var verts := PackedVector4Array()
	for old_v in vert_map:
		verts.append(old_verts[old_v])

	var edges := PackedInt32Array()
	for old_e in edge_map:
		edges.append(vert_map[old_edges[old_e * 2]])
		edges.append(vert_map[old_edges[old_e * 2 + 1]])

	var faces: Array = []
	for old_f in face_map:
		faces.append(_remap(old_faces[old_f], edge_map))

	var cells: Array = []
	for cell in kept_cells:
		cells.append(_remap(cell, face_map))

	var part := ArrayPolyMesh4D.new()
	var dims: Array[Array] = [faces, cells]
	part.set("poly_cell_vertices", verts)
	part.set("edge_indices", edges)
	part.set("poly_cell_indices", dims)
	part.set("material", mesh_to_split.get("material"))
	part.calculate_boundary_normals()
	return part

func _renumber(used: Dictionary) -> Dictionary:
	var keys := used.keys()
	keys.sort()
	var mapping := {}
	for old_idx in keys:
		mapping[old_idx] = mapping.size()
	return mapping

func _remap(indices: PackedInt32Array, mapping: Dictionary) -> PackedInt32Array:
	var result := PackedInt32Array()
	for idx in indices:
		result.append(mapping[idx])
	return result
