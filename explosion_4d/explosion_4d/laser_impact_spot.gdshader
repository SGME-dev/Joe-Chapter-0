// The glowing patch of floor the laser is burning: a flattened, flickering dome of light.
shader_type spatial;
render_mode skip_vertex_transform, unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

const int EDGES[] = {0, 1, 0, 2, 0, 3, 1, 2, 1, 3, 2, 3};
// 16 above/below cases, up to two triangles (six edge indices) each.
const int LOOKUP[] = {
	-1, -1, -1, -1, -1, -1,  0, 1, 2, -1, -1, -1,  0, 4, 3, -1, -1, -1,  2, 4, 1, 3, 1, 4,
	1, 3, 5, -1, -1, -1,     0, 3, 2, 5, 2, 3,     1, 0, 5, 4, 5, 0,     2, 4, 5, -1, -1, -1,
	2, 5, 4, -1, -1, -1,     1, 5, 0, 4, 0, 5,     0, 2, 3, 3, 2, 5,     1, 5, 3, -1, -1, -1,
	2, 1, 4, 4, 1, 3,        0, 3, 4, -1, -1, -1,  0, 2, 1, -1, -1, -1,  -1, -1, -1, -1, -1, -1
};

uniform float radius = 0.03; // In mesh units.
uniform float height = 0.35; // How tall the dome is, compared with how wide.
uniform float power : hint_range(0.0, 1.0) = 1.0;
uniform vec4 color_hot : source_color = vec4(1.0, 0.85, 0.5, 1.0);
uniform vec4 color_cool : source_color = vec4(1.0, 0.3, 0.03, 1.0);
uniform float glow = 2.0;

vec4 dome(vec4 p) {
	// Each part of the dome flickers on its own, like plasma.
	float flicker = 0.88 + 0.12 * sin(TIME * 41.0 + dot(p, vec4(5.0, 7.0, 3.0, 9.0)))
			* sin(TIME * 27.0 + dot(p, vec4(2.0, 3.0, 8.0, 4.0)));
	return vec4(p.x, abs(p.y) * height, p.z, p.w) * radius * flicker * power;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 view[4];
	for (int i = 0; i < 4; i++) {
		view[i] = basis * dome(local[i]) + modelview_origin;
	}

	int case_index = (view[0].w < 0.0 ? 1 : 0) + (view[1].w < 0.0 ? 2 : 0)
			+ (view[2].w < 0.0 ? 4 : 0) + (view[3].w < 0.0 ? 8 : 0);
	int vertex_id = int(VERTEX.x);
	int slot = case_index * 6 + vertex_id - (vertex_id % 3);
	if (power <= 0.0 || vertex_id >= 6 || LOOKUP[slot] == -1) {
		POSITION = vec4(0.0, 0.0, CLIP_SPACE_FAR, 1.0);
	} else {
		int edge = LOOKUP[slot + (vertex_id % 3)];
		int a = EDGES[edge * 2];
		int b = EDGES[edge * 2 + 1];
		float t = view[a].w / (view[a].w - view[b].w);
		VERTEX = mix(view[a], view[b], t).xyz;
		POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
	}
}

void fragment() {
	// Brightest where the dome faces the camera, so it reads as a soft ball of light.
	vec3 face = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	float facing = abs(dot(face, normalize(VERTEX)));
	ALBEDO = mix(color_cool.rgb, color_hot.rgb, pow(facing, 2.0)) * glow;
	ALPHA = clamp(pow(facing, 1.4) * power, 0.0, 1.0);
}
