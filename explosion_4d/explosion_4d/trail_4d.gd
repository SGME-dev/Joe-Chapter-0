@tool
class_name Trail4D
extends Node4D
## A trail that follows this node as it moves, like Godot 4.8's Trail3D but for 4D.
##
## The trail is a ribbon, made of a slab for each piece of it, so the 4D cross-section renderer slices
## it into an ordinary ribbon. The slab is also thick along W, so a trail stays visible while it is
## near the camera's slice, and fades out smoothly as it drifts away from it.
## Move the node (or its parent) and a trail appears behind it. The points are kept in world space,
## so the trail stays where it was drawn after the node moves on.

## How the length of the trail is limited.
enum LimitMode {
	TIME, ## Segments fade out over `lifetime`. A faster node leaves a longer trail.
	LENGTH, ## The trail is never longer than `max_length`. If the node stops, the trail stays.
}
## How the ribbon is turned.
enum MeshAlignment {
	LOCAL, ## The ribbon follows the node's own axes, like a sword slash.
	BILLBOARD, ## The ribbon always turns to face the camera, like smoke or a comet.
}
## What the trail is drawn with.
enum MaterialMode {
	DEFAULT, ## Unshaded, with normal blending.
	ADDITIVE, ## Unshaded, with additive blending. Good for lasers and magic.
	CUSTOM, ## Your own shader in `custom_shader`, which can use the same uniforms as trail_4d.gdshader.
}
## How a texture is laid along the trail.
enum TilingMode {
	UNIT, ## The texture is stretched once over the whole trail.
	LENGTH, ## The texture repeats every `tile_length` units, so it keeps its shape.
}
## A direction of the node: its local X, Y, Z or W axis.
enum Axis { X, Y, Z, W }

## Leaves a trail while on. Turning it off stops new segments and lets the trail fade out. Turning it
## on again clears the trail and starts a new one from where the node is.
@export var emitting: bool = true:
	set(value):
		if value and not emitting:
			clear()
		emitting = value

@export_group("Limit")
@export var limit_mode: LimitMode = LimitMode.TIME:
	set(value):
		limit_mode = value
		clear()
## Seconds a segment lasts, in time mode. In length mode it is how long the trail takes to
## shrink away after `emitting` is turned off.
@export_range(0.05, 60.0, 0.05, "or_greater") var lifetime: float = 1.0
## The longest the trail can be, in length mode.
@export_range(0.1, 1000.0, 0.1, "or_greater") var max_length: float = 6.0
## A new point is added each time the node has moved this far. Smaller values make smoother curves
## and follow the width curve and gradient better, but use more of the point budget.
@export_range(0.005, 5.0, 0.005, "or_greater") var min_section_length: float = 0.06

@export_group("Shape")
## How wide the ribbon is.
@export_range(0.001, 100.0, 0.001, "or_greater") var width: float = 0.2
## Multiplies the width and the W thickness along the trail. Left is the newest end.
@export var width_curve: Curve:
	set(value):
		width_curve = value if value != null else _make_default_curve()
		_curve_texture.curve = width_curve
## How thick the ribbon is along its second sideways direction. When billboarded that is W, which
## decides how far from the visible slice the trail can be and still be seen.
@export_range(0.0, 100.0, 0.01, "or_greater") var w_thickness: float = 2.0
## How much of the W thickness the trail fades out over. 0 cuts it off sharply at the slab's edge.
@export_range(0.0, 1.0, 0.01) var w_fade: float = 0.6
@export var mesh_alignment: MeshAlignment = MeshAlignment.BILLBOARD
## Local alignment only: the node axis the ribbon's width runs along.
@export var width_axis: Axis = Axis.X
## Local alignment only: the node axis the W thickness runs along.
@export var thickness_axis: Axis = Axis.W

@export_group("Appearance")
## Tints the whole trail, and sets its opacity.
@export var color: Color = Color.WHITE
## Multiplies the colour along the trail. Left is the newest end.
@export var color_gradient: Gradient:
	set(value):
		color_gradient = value if value != null else _make_default_gradient()
		_gradient_texture.gradient = color_gradient
## Pushes the colour above 1 so it blooms when the environment has glow turned on.
@export_range(0.0, 20.0, 0.1, "or_greater") var brightness: float = 1.0
@export var material_mode: MaterialMode = MaterialMode.DEFAULT:
	set(value):
		material_mode = value
		_apply_shader()
@export var custom_shader: Shader:
	set(value):
		custom_shader = value
		_apply_shader()
@export var texture: Texture2D
@export var tiling_mode: TilingMode = TilingMode.UNIT
@export_range(0.01, 100.0, 0.01, "or_greater") var tile_length: float = 1.0
## Scales the texture along the trail. A negative value flips it.
@export_range(-100.0, 100.0, 0.01, "or_greater", "or_less") var tiling_multiplier: float = 1.0

@export_group("Editor")
## Editor only: while the node is sitting still, loops the start of the trail around it, without moving
## the node, so you can see what the trail looks like. As soon as you move the node yourself, the
## trail follows it instead.
@export var preview_motion: bool = true

# The most points that one trail can hold. Must match MAX_POINTS in trail_4d.gdshader.
const MAX_POINTS: int = 128
const SHADER: Shader = preload("trail_4d.gdshader")

# One mesh is shared by all trails. It is a row of slabs and has no idea where the trail goes.
static var _mesh: ArrayPolyMesh4D
static var _additive_shader: Shader

var _holder: Node
var _instance: MeshInstance4D
var _material_4d: TetraMaterial4D
var _material: ShaderMaterial
var _curve_texture := CurveTexture.new()
var _gradient_texture := GradientTexture1D.new()
# The points the node has actually left behind, oldest first.
var _points: Array[Vector4] = []
var _width_dirs: Array[Vector4] = []
var _thickness_dirs: Array[Vector4] = []
var _times: Array[float] = []
var _clock: float = 0.0
var _retract: float = 0.0
var _warned: bool = false
var _last_node_position: Vector4
var _still_time: float = 0.0
var _previewing: bool = false


func _init() -> void:
	_curve_texture.width = 256
	_gradient_texture.width = 256
	if width_curve == null:
		width_curve = _make_default_curve()
	if color_gradient == null:
		color_gradient = _make_default_gradient()


func _ready() -> void:
	_material_4d = FxUtil4D.make_material(SHADER)
	_material = _material_4d.get_cross_section_material_3d()
	_material.set_shader_parameter(&"width_curve", _curve_texture)
	_material.set_shader_parameter(&"color_ramp", _gradient_texture)
	_apply_shader()
	_instance = MeshInstance4D.new()
	_instance.mesh = _get_mesh()
	_instance.material_override = _material_4d
	# The slabs are placed in world space, so the mesh must not inherit this node's transform.
	# A node that isn't a Node4D has no transform to pass on, so the mesh goes under one of those.
	# It is internal and has no owner, so the editor doesn't save it.
	_holder = Node.new()
	add_child(_holder, false, Node.INTERNAL_MODE_FRONT)
	_holder.add_child(_instance)
	if Engine.is_editor_hint():
		FxUtil4D.use_cross_section_in_editor.call_deferred()


## Removes the whole trail. A new one starts from where the node is.
func clear() -> void:
	_points.clear()
	_width_dirs.clear()
	_thickness_dirs.clear()
	_times.clear()
	_retract = 0.0
	if _material != null:
		_material.set_shader_parameter(&"point_count", 0)


func _process(delta: float) -> void:
	if _material == null:
		return
	_clock += delta
	var head := global_position
	# In the editor, nothing moves the node by itself. A node that has been still for a moment gets a
	# made-up path to show what the trail looks like, and it goes away again as soon as the node moves.
	var previewing := false
	if Engine.is_editor_hint() and preview_motion:
		_still_time = _still_time + delta if head.is_equal_approx(_last_node_position) else 0.0
		previewing = _still_time > 0.4
	_last_node_position = head
	if previewing != _previewing:
		_previewing = previewing
		clear()
	if previewing:
		head += Vector4(cos(_clock * 2.0) * 1.5, sin(_clock * 1.3) * 0.5, sin(_clock * 2.0) * 1.5, 0.0)
	var basis: Projection = global_basis
	var width_dir := _axis_of(basis, width_axis)
	var thickness_dir := _axis_of(basis, thickness_axis)

	if emitting:
		_record(head, width_dir, thickness_dir)
	_prune(delta)
	_upload(head, width_dir, thickness_dir)


func _axis_of(basis: Projection, axis: Axis) -> Vector4:
	var column: Vector4 = basis[axis]
	return column.normalized() if column.length() > 0.00001 else Vector4.ZERO


# Adds points for however far the node has moved since the last one.
func _record(head: Vector4, width_dir: Vector4, thickness_dir: Vector4) -> void:
	if _points.is_empty():
		_push(head, width_dir, thickness_dir, _clock)
		return
	var last: Vector4 = _points.back()
	var last_time: float = _times.back()
	var distance := last.distance_to(head)
	if distance < min_section_length:
		return
	# A node that moves fast still gets evenly spaced points, which keeps curves smooth.
	var steps := mini(int(distance / min_section_length), 16)
	for step in range(1, steps + 1):
		var fraction := step * min_section_length / distance
		_push(last.lerp(head, fraction), width_dir, thickness_dir, lerpf(last_time, _clock, fraction))


func _push(point: Vector4, width_dir: Vector4, thickness_dir: Vector4, time: float) -> void:
	_points.push_back(point)
	_width_dirs.push_back(width_dir)
	_thickness_dirs.push_back(thickness_dir)
	_times.push_back(time)


func _drop_oldest() -> void:
	_points.pop_front()
	_width_dirs.pop_front()
	_thickness_dirs.pop_front()
	_times.pop_front()


func _prune(delta: float) -> void:
	if limit_mode == LimitMode.TIME:
		while not _points.is_empty() and _clock - _times[0] > lifetime:
			_drop_oldest()
	else:
		# Once emitting stops, the tail catches up with the head.
		_retract = 0.0 if emitting else _retract + delta * max_length / maxf(lifetime, 0.05)
		var allowed := max_length - _retract
		var total := 0.0
		for i in range(_points.size() - 1, 0, -1):
			total += _points[i].distance_to(_points[i - 1])
		while _points.size() > 1 and total > allowed:
			total -= _points[0].distance_to(_points[1])
			_drop_oldest()
		if allowed <= 0.0:
			clear()
	# One slot is kept for the live end of the trail.
	while _points.size() > MAX_POINTS - 1:
		_drop_oldest()
		if not _warned:
			_warned = true
			push_warning("Trail4D '%s' is using all %d points, so its tail is being cut short. Raise min_section_length or lower lifetime or max_length." % [name, MAX_POINTS])


# Hands the trail to the shader, newest point first.
func _upload(head: Vector4, width_dir: Vector4, thickness_dir: Vector4) -> void:
	var positions: Array[Vector4] = []
	var width_dirs: Array[Vector4] = []
	var thickness_dirs: Array[Vector4] = []
	var times: Array[float] = []
	# While emitting, the newest end is the node itself, so the trail never lags behind it.
	if emitting and (_points.is_empty() or _points.back().distance_to(head) > 0.0001):
		positions.push_back(head)
		width_dirs.push_back(width_dir)
		thickness_dirs.push_back(thickness_dir)
		times.push_back(_clock)
	for i in range(_points.size() - 1, -1, -1):
		positions.push_back(_points[i])
		width_dirs.push_back(_width_dirs[i])
		thickness_dirs.push_back(_thickness_dirs[i])
		times.push_back(_times[i])
	var count := mini(positions.size(), MAX_POINTS)
	if count < 2:
		_material.set_shader_parameter(&"point_count", 0)
		return

	var centre := Vector4.ZERO
	for i in count:
		centre += positions[i]
	centre /= count
	var radius := 0.0
	for i in count:
		radius = maxf(radius, positions[i].distance_to(centre))
	# The mesh reaches half this far in every direction, and a mesh is only drawn while it is near the
	# slice, so it has to be as large as the trail.
	var extent := (radius + width + w_thickness + 0.2) * 2.0
	_instance.position = centre
	_instance.scale = Vector4.ONE * extent

	var packed_points := PackedVector4Array()
	var packed_width := PackedVector4Array()
	var packed_thickness := PackedVector4Array()
	var packed_info := PackedVector4Array()
	packed_points.resize(MAX_POINTS)
	packed_width.resize(MAX_POINTS)
	packed_thickness.resize(MAX_POINTS)
	packed_info.resize(MAX_POINTS)
	var distance := 0.0
	var span := maxf(max_length, 0.001) if limit_mode == LimitMode.LENGTH else maxf(lifetime, 0.001)
	for i in count:
		if i > 0:
			distance += positions[i].distance_to(positions[i - 1])
		var along := distance / span if limit_mode == LimitMode.LENGTH else (_clock - times[i]) / span
		packed_points[i] = (positions[i] - centre) / extent
		packed_width[i] = width_dirs[i]
		packed_thickness[i] = thickness_dirs[i]
		packed_info[i] = Vector4(clampf(along, 0.0, 1.0), distance, 0.0, 0.0)

	_material.set_shader_parameter(&"points", packed_points)
	_material.set_shader_parameter(&"side_u", packed_width)
	_material.set_shader_parameter(&"side_v", packed_thickness)
	_material.set_shader_parameter(&"info", packed_info)
	_material.set_shader_parameter(&"point_count", count)
	_material.set_shader_parameter(&"extent", extent)
	_material.set_shader_parameter(&"width", width)
	_material.set_shader_parameter(&"w_width", w_thickness)
	_material.set_shader_parameter(&"w_fade", w_fade)
	_material.set_shader_parameter(&"alignment", int(mesh_alignment))
	_material.set_shader_parameter(&"color", color)
	_material.set_shader_parameter(&"brightness", brightness)
	_material.set_shader_parameter(&"tiling_mode", int(tiling_mode))
	_material.set_shader_parameter(&"tile_length", tile_length)
	_material.set_shader_parameter(&"tiling_multiplier", tiling_multiplier)
	_material.set_shader_parameter(&"trail_texture", texture)


func _apply_shader() -> void:
	if _material == null:
		return
	var shader := SHADER
	match material_mode:
		MaterialMode.ADDITIVE:
			if _additive_shader == null:
				_additive_shader = Shader.new()
				_additive_shader.code = SHADER.code.replace("blend_mix", "blend_add")
			shader = _additive_shader
		MaterialMode.CUSTOM:
			if custom_shader != null:
				shader = custom_shader
	_material.shader = shader


static func _make_default_curve() -> Curve:
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(1.0, 0.0))
	return curve


static func _make_default_gradient() -> Gradient:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 1.0])
	gradient.colors = PackedColorArray([Color.WHITE, Color(1.0, 1.0, 1.0, 0.0)])
	return gradient


# A row of slabs, one per gap between points. Each vertex remembers which point it belongs to and
# which corner of the slab it is, in its position: x says which point, and the signs of y and z say
# which corner. The w coordinate only makes the mesh as tall as it is wide, so it isn't culled early.
static func _get_mesh() -> ArrayPolyMesh4D:
	if _mesh != null:
		return _mesh
	var vertices := PackedVector4Array()
	for column in MAX_POINTS:
		var x := -0.8 + 1.6 * column / (MAX_POINTS - 1)
		for corner in 4:
			var su := 0.5 if (corner & 2) != 0 else -0.5
			var sv := 0.5 if (corner & 1) != 0 else -0.5
			vertices.push_back(Vector4(x, su, sv, 1.0 if su * sv > 0.0 else -1.0) * Vector4(1.0, 1.0, 1.0, 0.5))
	# A box is cut into six tetrahedra, one for each order of walking its three axes.
	var orders := [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
	var tetrahedra: Array[PackedInt32Array] = []
	for column in MAX_POINTS - 1:
		for order in orders:
			var corner := Vector3i.ZERO
			var path := PackedInt32Array()
			path.push_back(column * 4)
			for axis in order:
				corner[axis] = 1
				path.push_back((column + corner.x) * 4 + corner.y * 2 + corner.z)
			tetrahedra.push_back(path)
	_mesh = FxUtil4D.poly_mesh_from_tetrahedra(vertices, tetrahedra)
	return _mesh
