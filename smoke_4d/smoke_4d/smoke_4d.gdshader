// Smoke for 4D: lots of soft, lumpy puffs that rise, drift, swell and fade.
//
// A puff is a small glome (a 4D ball). The cross-section renderer slices it into an ordinary sphere
// shell, which gets bigger and smaller as the puff drifts through W and the slice cuts it nearer
// the middle or the edge. The shell is see-through at its edge and denser in the middle, so
// overlapping puffs build up like smoke.
//
// The mesh is a field of identical blobs, each on its own point of a 4D lattice. The lattice point
// is only the puff's identity: it picks the random numbers, and the shader then moves the whole
// blob to where that puff is right now. The slicing code follows godot-4d's
// tetra_cross_section_shader.glsl (Unlicense).
shader_type spatial;
render_mode skip_vertex_transform, unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

#include "simplex_noise_4d.gdshaderinc"

// Must match SmokeUtil4D.
const float LATTICE = 0.14;
const float BLOB_RADIUS = 0.06;

const int EDGES[] = {0, 1, 0, 2, 0, 3, 1, 2, 1, 3, 2, 3};
// 16 above/below cases, up to two triangles (six edge indices) each.
const int LOOKUP[] = {
	-1, -1, -1, -1, -1, -1,  0, 1, 2, -1, -1, -1,  0, 4, 3, -1, -1, -1,  2, 4, 1, 3, 1, 4,
	1, 3, 5, -1, -1, -1,     0, 3, 2, 5, 2, 3,     1, 0, 5, 4, 5, 0,     2, 4, 5, -1, -1, -1,
	2, 5, 4, -1, -1, -1,     1, 5, 0, 4, 0, 5,     0, 2, 3, 3, 2, 5,     1, 5, 3, -1, -1, -1,
	2, 1, 4, 4, 1, 3,        0, 3, 4, -1, -1, -1,  0, 2, 1, -1, -1, -1,  -1, -1, -1, -1, -1, -1
};

// All lengths and speeds are in mesh units, where the whole plume fits in a ball of radius 1.
uniform float age = -1.0;
uniform float stop_time = 1.0e9; // Puffs only start before this time.
uniform bool repeat = true;
uniform float delay_spread : hint_range(0.0, 1.0) = 1.0;
uniform float intensity : hint_range(0.0, 1.0) = 1.0; // The fraction of puffs that are active.
uniform float lifetime = 3.0;
uniform float seed = 0.0;

uniform float rise_speed = 0.2;
uniform vec4 wind = vec4(0.0);
uniform float spread = 0.05; // Sideways speed at the start.
uniform float drag = 0.4; // How quickly a puff slows down.
uniform float emit_radius = 0.02;
uniform float w_spread : hint_range(0.0, 1.0) = 0.4; // How far puffs start from the slice, along W.
uniform float start_size = 0.03;
uniform float end_size = 0.14;
uniform float turbulence = 0.1; // How far a puff is pushed around.
uniform float turbulence_scale = 6.0;
uniform float lumpiness : hint_range(0.0, 1.0) = 0.35;

uniform vec4 color_dark : source_color = vec4(0.16, 0.16, 0.18, 1.0);
uniform vec4 color_light : source_color = vec4(0.78, 0.78, 0.8, 1.0);
uniform vec4 ember_color : source_color = vec4(1.0, 0.45, 0.08, 1.0);
uniform float ember : hint_range(0.0, 5.0) = 0.0; // How much fresh smoke glows.
uniform float density : hint_range(0.0, 2.0) = 0.5;
uniform float softness : hint_range(0.1, 6.0) = 1.5; // Higher makes puffs softer at their edge.

varying vec3 v_radial;
varying vec3 v_up;
varying float v_life;
varying float v_seed;

uvec4 pcg4d(uvec4 v) {
	v = v * 1664525u + 1013904223u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	v ^= v >> 16u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	return v;
}

// Four random numbers in [0, 1) for a lattice cell, a stream number and a repeat count.
vec4 random4(ivec4 cell, uint stream, uint cycle) {
	uvec4 key = uvec4(cell + ivec4(1000)) ^ uvec4(stream * 2654435761u, cycle * 40503u + 7u, stream + 99u, cycle + stream);
	return vec4(pcg4d(key) >> 8u) / 16777216.0;
}

vec4 noise_vec4(vec4 p) {
	return vec4(
		simplex_4d_noise(p),
		simplex_4d_noise(p + vec4(31.7, 11.3, 57.1, 3.9)),
		simplex_4d_noise(p + vec4(7.9, 43.3, 19.7, 61.3)),
		simplex_4d_noise(p + vec4(53.1, 27.7, 5.3, 37.9)));
}

// Where a puff is, how big it is, and how far through its life. Returns false while it isn't alive.
bool puff(ivec4 cell, out vec4 centre, out float radius, out float life, out vec4 rnd) {
	centre = vec4(0.0);
	radius = 0.0;
	life = 0.0;
	rnd = random4(cell, 1u, 0u);
	if (rnd.y >= intensity) {
		return false;
	}
	float delay = rnd.x * lifetime * delay_spread;
	float t = age - delay;
	if (t < 0.0) {
		return false;
	}
	float cycle = 0.0;
	if (repeat) {
		cycle = floor(t / lifetime);
	} else if (t >= lifetime) {
		return false;
	}
	if (delay + cycle * lifetime > stop_time) {
		return false;
	}
	float tt = t - cycle * lifetime;
	life = tt / lifetime;

	uint stream = uint(max(cycle, 0.0)) + uint(seed * 100.0);
	vec4 s = random4(cell, 2u, stream);
	vec4 s2 = random4(cell, 3u, stream);
	vec4 s3 = random4(cell, 5u, stream);

	vec4 start = vec4((s.xyz * 2.0 - 1.0) * emit_radius, (s.w * 2.0 - 1.0) * emit_radius + (s3.w * 2.0 - 1.0) * w_spread * end_size);
	vec3 side = (s2.yzw * 2.0 - 1.0) * spread;
	vec4 velocity = vec4(side.x, rise_speed * (0.7 + 0.6 * s2.x), side.y, side.z) + wind;
	// Smoke leaves quickly and then slows down.
	float travelled = (1.0 - exp(-drag * tt)) / max(drag, 0.0001);
	vec4 position = start + velocity * travelled;
	// It gets pushed around more and more as it ages, by a swirl that changes slowly.
	vec4 swirl_at = position * turbulence_scale + vec4(s3.xyz * 40.0, rnd.z * 40.0) + vec4(tt * 0.35, -tt * 0.2, tt * 0.3, tt * 0.15);
	position += noise_vec4(swirl_at) * turbulence * smoothstep(0.0, 0.7, life);
	centre = position;
	radius = mix(start_size, end_size, 1.0 - pow(1.0 - life, 2.5)) * (0.75 + 0.5 * rnd.z);
	return true;
}

bool smoke_vertex(vec4 local, mat4 basis, vec4 origin, out vec4 position, out vec3 radial, out float life, out float puff_seed) {
	ivec4 cell = ivec4(floor(local / LATTICE + 0.5));
	vec4 offset = local - vec4(cell) * LATTICE;
	vec4 direction = offset / BLOB_RADIUS; // The vertex's place on a unit glome.
	vec4 centre;
	float radius;
	vec4 rnd;
	position = vec4(0.0);
	radial = vec3(0.0, 1.0, 0.0);
	puff_seed = 0.0;
	if (!puff(cell, centre, radius, life, rnd)) {
		return false;
	}
	// A lumpy outline that changes slowly, so no two puffs look alike.
	float lump = simplex_4d_noise(direction * 1.6 + vec4(rnd.w * 50.0, rnd.z * 50.0, rnd.y * 50.0, life * 0.8));
	vec4 surface = direction * radius * (1.0 + lumpiness * lump);
	position = basis * (centre + surface) + origin;
	radial = (basis * surface).xyz;
	puff_seed = rnd.w;
	return true;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 view[4];
	vec3 radials[4];
	float lives[4];
	float seeds[4];
	bool alive = true;
	for (int k = 0; k < 4; k++) {
		vec4 p;
		vec3 r;
		float l;
		float sd;
		alive = smoke_vertex(local[k], basis, modelview_origin, p, r, l, sd) && alive;
		view[k] = p;
		radials[k] = r;
		lives[k] = l;
		seeds[k] = sd;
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
		v_radial = mix(radials[a], radials[b], t);
		v_life = mix(lives[a], lives[b], t);
		v_seed = mix(seeds[a], seeds[b], t);
		// The instance's own up is world up, which is what the smoke is lit from.
		v_up = normalize(modelview_basis_y.xyz);
	}
}

void fragment() {
	vec3 normal = normalize(v_radial + vec3(0.00001));
	float facing = abs(dot(normal, normalize(VERTEX)));
	// Lit from above: the tops of puffs are light and the undersides dark.
	float light = clamp(0.5 + 0.5 * dot(normal, v_up), 0.0, 1.0);
	// Smoke gets paler as it spreads out.
	vec3 color = mix(color_dark.rgb, color_light.rgb, clamp(light * 0.75 + v_life * 0.35, 0.0, 1.0));
	color += ember_color.rgb * ember * pow(max(1.0 - v_life * 4.0, 0.0), 2.0);
	float envelope = smoothstep(0.0, 0.08, v_life) * (1.0 - smoothstep(0.45, 1.0, v_life));
	ALBEDO = color;
	ALPHA = clamp(density * pow(facing, softness) * envelope * (0.7 + 0.6 * v_seed), 0.0, 1.0);
}
