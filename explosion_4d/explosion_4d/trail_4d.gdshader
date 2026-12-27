// A trail for 4D, in the spirit of Godot 4.8's Trail3D. The Trail4D node keeps a list of points that the
// node has passed through and hands them to this shader, which turns them into a ribbon.
//
// In 4D a flat ribbon is a slab: each piece of trail is a box spanned by the direction of travel
// and two sideways directions. The cross-section renderer cuts that slab with the camera's 3D slice,
// which leaves an ordinary flat ribbon. Because the slab also has thickness along W, the ribbon stays
// visible while the trail is close to the slice and fades out smoothly as it moves away.
//
// The slicing code follows godot-4d's tetra_cross_section_shader.glsl (Unlicense).
shader_type spatial;
render_mode skip_vertex_transform, unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

// Must match Trail4D.MAX_POINTS.
const int MAX_POINTS = 128;

const int EDGES[] = {0, 1, 0, 2, 0, 3, 1, 2, 1, 3, 2, 3};
// 16 above/below cases, up to two triangles (six edge indices) each.
const int LOOKUP[] = {
	-1, -1, -1, -1, -1, -1,  0, 1, 2, -1, -1, -1,  0, 4, 3, -1, -1, -1,  2, 4, 1, 3, 1, 4,
	1, 3, 5, -1, -1, -1,     0, 3, 2, 5, 2, 3,     1, 0, 5, 4, 5, 0,     2, 4, 5, -1, -1, -1,
	2, 5, 4, -1, -1, -1,     1, 5, 0, 4, 0, 5,     0, 2, 3, 3, 2, 5,     1, 5, 3, -1, -1, -1,
	2, 1, 4, 4, 1, 3,        0, 3, 4, -1, -1, -1,  0, 2, 1, -1, -1, -1,  -1, -1, -1, -1, -1, -1
};

// The trail, newest point first. Positions are in mesh units (world distance divided by `extent`),
// relative to the centre of the trail. The sideways directions are unit vectors.
uniform vec4 points[MAX_POINTS];
uniform vec4 side_u[MAX_POINTS];
uniform vec4 side_v[MAX_POINTS];
// x: how far along the trail the point is, from 0 at the newest to 1 at the oldest.
// y: distance from the newest point, in world units.
uniform vec4 info[MAX_POINTS];
uniform int point_count = 0;
uniform float extent = 1.0;

uniform float width = 0.1;
uniform float w_width = 0.3; // The thickness along the second sideways direction. In billboard mode that is W.
uniform int alignment = 1; // 0 is local, 1 is billboard.
uniform sampler2D width_curve : filter_linear, repeat_disable;
uniform sampler2D color_ramp : source_color, filter_linear, repeat_disable;
uniform vec4 color : source_color = vec4(1.0);
uniform float brightness = 1.0;
uniform float w_fade : hint_range(0.0, 1.0) = 0.6; // How much of the W thickness the trail fades over.

uniform sampler2D trail_texture : source_color, filter_linear_mipmap, repeat_enable, hint_default_white;
uniform int tiling_mode = 0; // 0 stretches the texture over the trail, 1 repeats it every `tile_length`.
uniform float tile_length = 1.0;
uniform float tiling_multiplier = 1.0;

varying vec4 v_color;
varying vec2 v_uv;
varying float v_edge;

bool trail_vertex(vec4 local, mat4 basis, vec4 origin, out vec4 position, out vec4 vertex_color, out vec2 uv, out float edge) {
	position = vec4(0.0);
	vertex_color = vec4(0.0);
	uv = vec2(0.0);
	// The mesh encodes which point and which corner of the slab a vertex is.
	int i = int(floor((local.x + 0.8) / 1.6 * float(MAX_POINTS - 1) + 0.5));
	float su = local.y > 0.0 ? 1.0 : -1.0;
	float sv = local.z > 0.0 ? 1.0 : -1.0;
	edge = sv;
	if (i >= point_count) {
		return false;
	}
	int ahead = max(i - 1, 0);
	int behind = min(i + 1, point_count - 1);
	vec4 tangent = basis * (points[ahead] - points[behind]);
	if (length(tangent) < 0.000001) {
		tangent = basis * (points[0] - points[point_count - 1]);
		if (length(tangent) < 0.000001) {
			return false;
		}
	}
	tangent = normalize(tangent);

	float along = info[i].x;
	float curve = textureLod(width_curve, vec2(along, 0.5), 0.0).r;
	float half_u = 0.5 * width * curve;
	float half_v = 0.5 * w_width * curve;
	vec4 centre = basis * points[i] + origin;
	vec4 offset_u;
	vec4 offset_v;
	if (alignment == 0) {
		// Local: the node's own axes, which were saved with each point. Basis scales by `extent`.
		offset_u = (basis * side_u[i]) * (half_u / extent);
		offset_v = (basis * side_v[i]) * (half_v / extent);
	} else {
		// Billboard: the ribbon turns to face the camera within the visible slice and is thick along W.
		vec3 view_ray = normalize(centre.xyz);
		vec3 across = cross(tangent.xyz, view_ray);
		if (length(across) < 0.0001) {
			across = cross(tangent.xyz, vec3(0.0, 1.0, 0.0));
		}
		across = normalize(across + vec3(0.0000001));
		offset_u = vec4(across, 0.0) * half_u;
		offset_v = vec4(0.0, 0.0, 0.0, 1.0) * half_v;
	}
	position = centre + su * offset_u + sv * offset_v;

	vertex_color = color * textureLod(color_ramp, vec2(along, 0.5), 0.0);
	uv.x = (tiling_mode == 0 ? along : info[i].y / max(tile_length, 0.0001)) * tiling_multiplier;
	uv.y = su * 0.5 + 0.5;
	return true;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 view[4];
	vec4 colors[4];
	vec2 uvs[4];
	float edges[4];
	bool alive = true;
	for (int k = 0; k < 4; k++) {
		vec4 p;
		vec4 c;
		vec2 u;
		float e;
		alive = trail_vertex(local[k], basis, modelview_origin, p, c, u, e) && alive;
		view[k] = p;
		colors[k] = c;
		uvs[k] = u;
		edges[k] = e;
	}

	int case_index = (view[0].w < 0.0 ? 1 : 0) + (view[1].w < 0.0 ? 2 : 0)
			+ (view[2].w < 0.0 ? 4 : 0) + (view[3].w < 0.0 ? 8 : 0);
	int vertex_id = int(VERTEX.x);
	int slot = case_index * 6 + vertex_id - (vertex_id % 3);
	if (!alive || vertex_id >= 6 || LOOKUP[slot] == -1) {
		POSITION = vec4(0.0, 0.0, CLIP_SPACE_FAR, 1.0);
	} else {
		int edge = LOOKUP[slot + (vertex_id % 3)];
		int a = EDGES[edge * 2];
		int b = EDGES[edge * 2 + 1];
		float t = view[a].w / (view[a].w - view[b].w);
		VERTEX = mix(view[a], view[b], t).xyz;
		POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
		v_color = mix(colors[a], colors[b], t);
		v_uv = mix(uvs[a], uvs[b], t);
		v_edge = mix(edges[a], edges[b], t);
	}
}

void fragment() {
	vec4 tex = texture(trail_texture, v_uv);
	// Fade out towards the edge of the slab along W, so the trail doesn't pop in and out of the slice.
	float fade = 1.0 - smoothstep(1.0 - w_fade, 1.0, abs(v_edge));
	ALBEDO = tex.rgb * v_color.rgb * brightness;
	ALPHA = clamp(tex.a * v_color.a * fade, 0.0, 1.0);
}
