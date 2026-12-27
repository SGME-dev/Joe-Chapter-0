// Sparks thrown off a floor by a laser: thin glowing streaks that follow bouncing arcs and cool
// from white-yellow to red. See impact_common.gdshaderinc for the particle motion.
shader_type spatial;
render_mode skip_vertex_transform, unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

#include "impact_common.gdshaderinc"

uniform float streak_length = 0.05;
uniform float streak_width = 0.002;
uniform float w_width = 0.02;
uniform vec4 color_hot : source_color = vec4(1.0, 0.92, 0.65, 1.0);
uniform vec4 color_cool : source_color = vec4(1.0, 0.3, 0.03, 1.0);
uniform float glow = 2.0;

varying float v_along;
varying float v_life;

bool place(vec4 local, out vec4 position, out float along, out float life) {
	ivec4 cell = ivec4(floor(local / LATTICE + 0.5));
	vec4 offset = local - vec4(cell) * LATTICE;
	vec4 pos;
	vec4 vel;
	float flight;
	vec4 rnd;
	along = 0.0;
	position = vec4(0.0);
	if (!simulate(cell, pos, vel, life, flight, rnd)) {
		return false;
	}
	float speed_now = length(vel);
	vec4 forward = speed_now > 0.0000001 ? vel / speed_now : vec4(1.0, 0.0, 0.0, 0.0);
	vec4 f1;
	vec4 f2;
	vec4 f3;
	make_frame(forward, f1, f2, f3);
	// Faster sparks make longer streaks.
	float stretch = clamp(speed_now / max(speed, 0.0001), 0.25, 1.2);
	along = clamp(offset.x / NEEDLE_HALF_LENGTH * 0.5 + 0.5, 0.0, 1.0);
	vec3 side = offset.yzw / NEEDLE_HALF_WIDTH;
	position = pos + forward * (along - 1.0) * streak_length * stretch
			+ f2 * side.x * streak_width + f3 * side.y * streak_width + f1 * side.z * w_width;
	return true;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 view[4];
	float along[4];
	float life = 0.0;
	bool alive = true;
	for (int i = 0; i < 4; i++) {
		vec4 position;
		float al;
		alive = place(local[i], position, al, life) && alive;
		along[i] = al;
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
		v_along = mix(along[a], along[b], t);
		v_life = life;
	}
}

void fragment() {
	float heat = pow(1.0 - v_life, 1.3);
	// Hot at the front of the streak and cooler behind it, with a white core in the head.
	vec3 color = mix(color_cool.rgb, color_hot.rgb, clamp(heat * (0.35 + 0.65 * v_along), 0.0, 1.0));
	color += vec3(smoothstep(0.7, 1.0, v_along) * heat * 0.5);
	float fade = smoothstep(0.0, 0.04, v_life) * (1.0 - smoothstep(0.55, 1.0, v_life));
	ALBEDO = color * glow;
	ALPHA = clamp(pow(v_along, 1.2) * fade, 0.0, 1.0);
}
