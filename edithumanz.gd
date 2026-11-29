@tool
extends Node

@export var mesh_to_split: ArrayPolyMesh4D # Drag your human_poly.off (or a wire .tres) here
@export var output_prefix: String = "grey_" # "grey_" or "brown_"
@export var run_split: bool = false:
	set(value):
		if value:
			split_by_x_and_z()
			run_split = false

func split_by_x_and_z():
	var is_poly := mesh_to_split is ArrayPolyMesh4D
	

	# Reference your markers. (Make sure these node names match your scene tree exactly!)
	# We will dynamically calculate the min/max values based on where you drag them.
	var groups = {
		"Left_Leg":   {"min_node": $Marker4D,  "max_node": $Marker4D2},
		"Right_Leg":  {"min_node": $Marker4D3, "max_node": $Marker4D2},
		"Left_Arm":   {"min_node": $Marker4D4, "max_node": $Marker4D7},
		"Right_Arm":  {"min_node": $Marker4D5, "max_node": $Marker4D6},
		"Left_Torso": {"min_node": $Marker4D11, "max_node": $Marker4D2},
		"Right_Torso":{"min_node": $Marker4D12, "max_node": $Marker4D2},
		"Left_Head":  {"min_node": $Marker4D8, "max_node": $Marker4D10},
		"Right_Head": {"min_node": $Marker4D8, "max_node": $Marker4D9}
	}

	for part_name in groups.keys():
		var min_marker = groups[part_name]["min_node"]
		var max_marker = groups[part_name]["max_node"]

		# Dynamically determine min/max so it doesn't matter which node is dragged where
		# (low and high hold X in .x and Z in .y)
		var low := Vector2(
			min(min_marker.position.x, max_marker.position.x),
			min(min_marker.position.z, max_marker.position.z))
		var high := Vector2(
			max(min_marker.position.x, max_marker.position.x),
			max(min_marker.position.z, max_marker.position.z))

		var new_mesh: Mesh4D = _split_poly(low, high) if is_poly else _split_wire(low, high)
		if new_mesh == null:
			print("Skipped empty group: ", part_name)
			continue

		var suffix := "_poly" if is_poly else ""
		var save_path: String = "res://" + output_prefix + part_name.to_lower() + suffix + ".tres"
		var error := ResourceSaver.save(new_mesh, save_path)
		if error == OK:
			print("Saved: ", save_path)
		else:
			push_error("Could not save %s: %s" % [save_path, error_string(error)])

func _inside(point: Vector4, low: Vector2, high: Vector2) -> bool:
	return point.x >= low.x and point.x <= high.x and point.z >= low.y and point.z <= high.y

# PolyMesh: each 3D cell goes to the box that holds its centre, so cells that
# straddle a cut aren't lost.
func _split_poly(low: Vector2, high: Vector2) -> Mesh4D:
	# "poly_cell_vertices" works in both older and newer godot-4d versions
	var old_verts: PackedVector4Array = mesh_to_split.get("poly_cell_vertices")
	var old_edges: PackedInt32Array = mesh_to_split.get("edge_indices")
	var old_dims: Array = mesh_to_split.get("poly_cell_indices")
	if old_dims.size() < 2:
		push_error("This PolyMesh has no 3D cells to split.")
		return null
	var old_faces: Array = old_dims[0] # each face is a list of edges
	var old_cells: Array = old_dims[1] # each cell is a list of faces

	# 1. Filter cells
	var kept_cells: Array = []
	var used_faces := {}
	for cell in old_cells:
		var cell_verts := {}
		for f in cell:
			for e in old_faces[f]:
				cell_verts[old_edges[e * 2]] = true
				cell_verts[old_edges[e * 2 + 1]] = true
		var centre := Vector4()
		for v in cell_verts:
			centre += old_verts[v]
		centre /= float(cell_verts.size())
		if _inside(centre, low, high):
			kept_cells.append(cell)
			for f in cell:
				used_faces[f] = true
	if kept_cells.is_empty():
		return null

	# 2. Find the edges and vertices those cells use
	var used_edges := {}
	for f in used_faces:
		for e in old_faces[f]:
			used_edges[e] = true
	var used_verts := {}
	for e in used_edges:
		used_verts[old_edges[e * 2]] = true
		used_verts[old_edges[e * 2 + 1]] = true

	# 3. Renumber everything (the order inside faces and cells must not change,
	# because it sets which way each cell faces)
	var vert_map := _renumber(used_verts)
	var edge_map := _renumber(used_edges)
	var face_map := _renumber(used_faces)

	var verts := PackedVector4Array()
	for old in vert_map:
		verts.append(old_verts[old])
	var edges := PackedInt32Array()
	for old in edge_map:
		edges.append(vert_map[old_edges[old * 2]])
		edges.append(vert_map[old_edges[old * 2 + 1]])
	var faces: Array = []
	for old in face_map:
		faces.append(_remap(old_faces[old], edge_map))
	var cells: Array = []
	for cell in kept_cells:
		cells.append(_remap(cell, face_map))

	var part := ArrayPolyMesh4D.new()
	var dims: Array[Array] = [faces, cells]
	part.set("poly_cell_vertices", verts)
	part.set("edge_indices", edges)
	part.set("poly_cell_indices", dims)
	part.set("material", mesh_to_split.get("material"))
	part.calculate_boundary_normals() # from cell orientation
	return part

# Old index -> new index, keeping the original order
func _renumber(used: Dictionary) -> Dictionary:
	var keys := used.keys()
	keys.sort()
	var mapping := {}
	for old in keys:
		mapping[old] = mapping.size()
	return mapping

func _remap(indices: PackedInt32Array, mapping: Dictionary) -> PackedInt32Array:
	var result := PackedInt32Array()
	for i in indices:
		result.append(mapping[i])
	return result

# WireMesh: same behaviour as before
func _split_wire(low: Vector2, high: Vector2) -> Mesh4D:
	var old_verts = mesh_to_split.get("vertices")
	var old_edges = mesh_to_split.get("edge_indices")
	var part_verts := PackedVector4Array()
	var part_map := {}

	# 1. Filter vertices
	for i in range(old_verts.size()):
		if _inside(old_verts[i], low, high):
			part_map[i] = part_verts.size()
			part_verts.append(old_verts[i])

	# 2. Rebuild edges
	var part_edges := PackedInt32Array()
	for i in range(0, old_edges.size(), 2):
		var a = old_edges[i]
		var b = old_edges[i + 1]
		if part_map.has(a) and part_map.has(b):
			part_edges.append(part_map[a])
			part_edges.append(part_map[b])

	if part_verts.is_empty() or part_edges.is_empty():
		return null
	var new_mesh = mesh_to_split.duplicate()
	new_mesh.set("vertices", part_verts)
	new_mesh.set("edge_indices", part_edges)
	return new_mesh
