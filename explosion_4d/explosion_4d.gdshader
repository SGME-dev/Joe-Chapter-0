// 4D explosion for godot-4d's Cross-section renderer.
// The tetrahedra are moved in 4D first, then sliced at camera w = 0, so fire and
// debris really do drift in and out of view along the fourth axis.
// The slicing code follows godot-4d's tetra_cross_section_shader.glsl (Unlicense).
shader_type spatial;
render_mode skip_vertex_transform, unshaded, cull_disabled, shadows_disabled;

#include "simplex_noise_4d.gdshaderinc"

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

uniform float progress : hint_range(0.0, 1.0) = 0.3;
uniform bool shard_mode = false;
uniform float seed = 0.0;
uniform float turbulence : hint_range(0.0, 1.0) = 0.55;
uniform float noise_scale = 1.5;
uniform float shard_size : hint_range(0.0, 1.0) = 0.38;
uniform float brightness = 1.6;

varying vec4 noise_position;
// How far this part of the fireball bulges out, so peaks can be hotter than crevices.
varying float bulge;

const int EDGES[] = {0, 1, 0, 2, 0, 3, 1, 2, 1, 3, 2, 3};
// 16 above/below cases, up to two triangles (six edge indices) each.
const int LOOKUP[] = {
	-1, -1, -1, -1, -1, -1,  0, 1, 2, -1, -1, -1,  0, 4, 3, -1, -1, -1,  2, 4, 1, 3, 1, 4,
	1, 3, 5, -1, -1, -1,     0, 3, 2, 5, 2, 3,     1, 0, 5, 4, 5, 0,     2, 4, 5, -1, -1, -1,
	2, 5, 4, -1, -1, -1,     1, 5, 0, 4, 0, 5,     0, 2, 3, 3, 2, 5,     1, 5, 3, -1, -1, -1,
	2, 1, 4, 4, 1, 3,        0, 3, 4, -1, -1, -1,  0, 2, 1, -1, -1, -1,  -1, -1, -1, -1, -1, -1
};

// Fast at the start, easing to a stop.
float blast_curve(float t) {
	float u = 1.0 - clamp(t, 0.0, 1.0);
	return 1.0 - u * u * u * u;
}

float billow(vec4 p) {
	return simplex_4d_noise(p) * 0.75 + simplex_4d_noise(p * 2.3 + 11.7) * 0.25;
}

// A different 4D rotation for each seed. It also keeps the mesh's symmetry planes off the
// slice, where they would show up as straight seams.
vec4 tumble(vec4 v) {
	vec3 angle = seed * vec3(1.7, 2.3, 3.1) + vec3(0.6, 1.1, 0.4);
	v.xw = mat2(vec2(cos(angle.x), sin(angle.x)), vec2(-sin(angle.x), cos(angle.x))) * v.xw;
	v.yz = mat2(vec2(cos(angle.y), sin(angle.y)), vec2(-sin(angle.y), cos(angle.y))) * v.yz;
	v.zw = mat2(vec2(cos(angle.z), sin(angle.z)), vec2(-sin(angle.z), cos(angle.z))) * v.zw;
	return v;
}

// Nothing moves further than the mesh's own radius, so godot-4d's culling bounds stay valid.
vec4 explode(vec4 p, vec4 center, out float bumps) {
	float radius = length(p);
	float grow = blast_curve(progress);
	bumps = 0.0;
	if (shard_mode) {
		vec4 direction = normalize(center);
		float speed = 0.5 + 0.34 * clamp(0.5 + 0.5 * simplex_4d_noise(direction * 3.0 + seed), 0.0, 1.0);
		// Scatter each shard off its starting direction, so the debris is not symmetrical.
		vec4 jitter = sin(center.yzwx * 37.0 + center * 23.0 + seed + vec4(0.0, 1.6, 3.1, 4.7));
		vec4 heading = tumble(direction) + 0.45 * jitter;
		// Debris favours the visible slice, otherwise most of it leaves along W unseen.
		heading = normalize(heading * vec4(1.0, 1.0, 1.0, 0.35));
		float shrink = shard_size * (1.0 - smoothstep(0.35, 1.0, progress));
		return heading * radius * grow * speed + tumble(p - center) * shrink;
	}
	vec4 direction = p / radius;
	vec4 drift = vec4(0.3, 0.9, -0.5, 1.4) * progress;
	bumps = billow(direction * noise_scale + drift + seed);
	float scale = max(1.0 + turbulence * bumps, 0.0) / (1.0 + turbulence);
	// 0.68 leaves room around the fireball for the shards to fly out past it.
	return tumble(direction) * radius * grow * scale * 0.68;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 center = (local[0] + local[1] + local[2] + local[3]) * 0.25;
	vec4 view[4];
	float bumps[4];
	for (int i = 0; i < 4; i++) {
		float b;
		view[i] = basis * explode(local[i], center, b) + modelview_origin;
		bumps[i] = b;
	}

	int case_index = (view[0].w < 0.0 ? 1 : 0) + (view[1].w < 0.0 ? 2 : 0)
			+ (view[2].w < 0.0 ? 4 : 0) + (view[3].w < 0.0 ? 8 : 0);
	int vertex_id = int(VERTEX.x);
	int slot = case_index * 6 + vertex_id - (vertex_id % 3);
	if (vertex_id >= 6 || LOOKUP[slot] == -1) {
		POSITION = vec4(0.0, 0.0, CLIP_SPACE_FAR, 1.0);
	} else {
		int edge = LOOKUP[slot + (vertex_id % 3)];
		int a = EDGES[edge * 2];
		int b = EDGES[edge * 2 + 1];
		float t = view[a].w / (view[a].w - view[b].w);
		VERTEX = mix(view[a], view[b], t).xyz;
		POSITION = PROJECTION_MATRIX * vec4(VERTEX, 1.0);
		// Colour noise is looked up in the undisplaced object space, so it sticks to the surface.
		noise_position = mix(local[a], local[b], t) / length(local[a]);
		bulge = mix(bumps[a], bumps[b], t);
	}
}

vec3 fire_ramp(float heat) {
	vec3 color = mix(vec3(0.17, 0.14, 0.13), vec3(0.45, 0.025, 0.0), smoothstep(0.08, 0.34, heat));
	color = mix(color, vec3(1.0, 0.27, 0.0), smoothstep(0.34, 0.56, heat));
	color = mix(color, vec3(1.0, 0.72, 0.08), smoothstep(0.56, 0.78, heat));
	return mix(color, vec3(1.0, 0.97, 0.82), smoothstep(0.78, 1.0, heat));
}

void fragment() {
	vec4 p = noise_position * 3.2 + seed + vec4(-0.4, 0.7, 0.2, -1.1) * progress * 2.0;
	float turbulent = billow(p) + 0.4 * simplex_4d_noise(p * 4.7);

	// Burn away into holes near the end. Gone completely at progress = 1.
	float burn = smoothstep(0.6, 1.0, progress);
	if (progress >= 1.0 || (!shard_mode && turbulent * 0.4 + 0.55 < burn * 1.1)) {
		discard;
	}

	float heat = 1.15 - progress * 1.35 + turbulent * 0.25 + bulge * 0.45;
	if (shard_mode) {
		heat = 0.95 - progress * 0.8 + turbulent * 0.15;
	}
	heat = clamp(heat, 0.0, 1.0);
	vec3 color = fire_ramp(heat);
	// The ramp is picked in sRGB. Forward+ and Mobile expect linear colour here.
	if (!OUTPUT_IS_SRGB) {
		color = pow(color, vec3(2.2));
	}
	ALBEDO = color * mix(1.0, brightness, smoothstep(0.4, 1.0, heat));
}
