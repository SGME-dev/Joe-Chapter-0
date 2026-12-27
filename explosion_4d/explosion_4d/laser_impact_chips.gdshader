// Rock chips knocked off a floor by a laser: small solid splinters that tumble through bouncing
// arcs, glowing while they are still hot, then shrinking away. See impact_common.gdshaderinc.
shader_type spatial;
render_mode skip_vertex_transform, unshaded, cull_disabled, shadows_disabled;

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

#include "impact_common.gdshaderinc"

uniform float chip_size = 0.01;
uniform float w_scale = 2.5; // How much thicker chips are along W, so they stay in view longer.
uniform float spin = 10.0;
uniform vec4 chip_color : source_color = vec4(0.2, 0.16, 0.14, 1.0);
uniform vec4 color_hot : source_color = vec4(1.0, 0.55, 0.12, 1.0);
uniform float glow = 2.0;

varying float v_heat;

vec4 rotate_pair(vec4 v, int a, int b, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	vec4 r = v;
	r[a] = c * v[a] - s * v[b];
	r[b] = s * v[a] + c * v[b];
	return r;
}

bool place(vec4 local, out vec4 position, out float heat) {
	ivec4 cell = ivec4(floor(local / LATTICE + 0.5));
	vec4 offset = local - vec4(cell) * LATTICE;
	vec4 pos;
	vec4 vel;
	float life;
	float flight;
	vec4 rnd;
	heat = 0.0;
	position = vec4(0.0);
	if (!simulate(cell, pos, vel, life, flight, rnd)) {
		return false;
	}
	// A splinter shape that shrinks to nothing at the very end of its life, tumbling in 4D
	// until it comes to rest.
	float size = chip_size * (0.55 + 0.9 * rnd.x) * (1.0 - smoothstep(0.8, 1.0, life));
	vec4 shape = vec4(offset.x / NEEDLE_HALF_LENGTH, offset.yzw / NEEDLE_HALF_WIDTH * 0.45);
	shape.w *= w_scale;
	float phase = rnd.y * 6.2832;
	shape = rotate_pair(shape, 0, 1, phase + flight * spin * (rnd.z - 0.5) * 2.0);
	shape = rotate_pair(shape, 2, 3, phase * 0.7 + flight * spin * (rnd.w - 0.5) * 2.0);
	shape = rotate_pair(shape, 0, 2, phase * 1.3 + flight * spin * (rnd.x - 0.5));
	position = pos + vec4(0.0, size * 0.4, 0.0, 0.0) + shape * size;
	heat = (1.0 - smoothstep(0.0, 0.5, life)) * (0.5 + 0.5 * rnd.y);
	return true;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 view[4];
	float heats[4];
	bool alive = true;
	for (int i = 0; i < 4; i++) {
		vec4 position;
		float h;
		alive = place(local[i], position, h) && alive;
		heats[i] = h;
		view[i] = basis * position + modelview_origin;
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
		v_heat = mix(heats[a], heats[b], t);
	}
}

void fragment() {
	// Light each flat face from a fixed direction, so the chips read as solid.
	vec3 face = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	float light = 0.35 + 0.65 * abs(dot(face, normalize(vec3(0.35, 0.8, 0.5))));
	ALBEDO = chip_color.rgb * light + color_hot.rgb * v_heat * glow;
}
