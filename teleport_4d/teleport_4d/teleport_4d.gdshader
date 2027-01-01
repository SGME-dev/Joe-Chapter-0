// Teleport particles like the ones an Enderman gives off, but in 4D: lots of small purple
// tesseracts (4D cubes) that start inside a volume, scatter, swirl and shrink away. The
// cross-section renderer slices each tesseract into a cube, which grows and shrinks as the
// particle drifts through W.
//
// The mesh is a field of identical tesseracts, each on its own point of a 4D lattice. The lattice
// point is only the particle's identity: it picks the random numbers, and the shader then moves the
// whole tesseract to where that particle is right now. The slicing code follows godot-4d's
// tetra_cross_section_shader.glsl (Unlicense).
shader_type spatial;
render_mode skip_vertex_transform, unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

// Must match TeleportUtil4D.
const float LATTICE = 0.14;
const float PARTICLE_HALF = 0.04;

const int EDGES[] = {0, 1, 0, 2, 0, 3, 1, 2, 1, 3, 2, 3};
// 16 above/below cases, up to two triangles (six edge indices) each.
const int LOOKUP[] = {
	-1, -1, -1, -1, -1, -1,  0, 1, 2, -1, -1, -1,  0, 4, 3, -1, -1, -1,  2, 4, 1, 3, 1, 4,
	1, 3, 5, -1, -1, -1,     0, 3, 2, 5, 2, 3,     1, 0, 5, 4, 5, 0,     2, 4, 5, -1, -1, -1,
	2, 5, 4, -1, -1, -1,     1, 5, 0, 4, 0, 5,     0, 2, 3, 3, 2, 5,     1, 5, 3, -1, -1, -1,
	2, 1, 4, 4, 1, 3,        0, 3, 4, -1, -1, -1,  0, 2, 1, -1, -1, -1,  -1, -1, -1, -1, -1, -1
};

// All lengths and speeds are in mesh units, where the whole effect fits in a ball of radius 1.
uniform float age = -1.0;
uniform float stop_time = 1.0e9; // Particles only start before this time.
uniform bool repeat = true;
uniform float delay_spread : hint_range(0.0, 1.0) = 1.0;
uniform float intensity : hint_range(0.0, 1.0) = 1.0; // The fraction of particles that are active.
uniform float lifetime = 1.0;
uniform float seed = 0.0;

uniform vec4 volume = vec4(0.1, 0.3, 0.1, 0.1); // Half the size of the box particles start in.
uniform float speed = 0.2;
uniform float inward : hint_range(0.0, 1.0) = 0.0; // 0 scatters particles outward, 1 pulls them to the middle.
uniform float swirl = 2.0; // How fast particles circle the middle, in radians per second.
uniform float particle_size = 0.01;
uniform float size_random : hint_range(0.0, 1.0) = 0.6;
uniform float tumble = 3.0; // How fast each cube spins.
uniform float twinkle = 0.35;
uniform float w_stretch = 2.5; // Makes cubes longer along W, so they stay in view while they drift through it.

uniform vec4 color_bright : source_color = vec4(0.9, 0.3, 1.0, 1.0);
uniform vec4 color_dark : source_color = vec4(0.32, 0.04, 0.5, 1.0);
uniform float glow = 1.4;

varying vec3 v_color;
varying float v_alpha;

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

// Turns a vector in the plane of two of its axes.
vec4 turn(vec4 v, int a, int b, float angle) {
	float c = cos(angle);
	float s = sin(angle);
	vec4 r = v;
	r[a] = c * v[a] - s * v[b];
	r[b] = s * v[a] + c * v[b];
	return r;
}

// Where a particle is, how big it is, and how far through its life. Returns false while it isn't alive.
bool particle(ivec4 cell, out vec4 centre, out float size, out float life, out vec4 rnd, out float shown) {
	centre = vec4(0.0);
	size = 0.0;
	life = 0.0;
	shown = 0.0;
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

	vec4 start = (s * 2.0 - 1.0) * volume;
	// Each particle goes its own way: out in a random direction, or in towards the middle.
	vec4 away = normalize((s2 * 2.0 - 1.0) + vec4(0.0001));
	vec4 towards = -start;
	vec4 velocity = mix(away * speed * (0.4 + 0.6 * s3.x), towards, inward);
	// Quick at first and slowing down, so they burst out and then hang in the air.
	float travelled = (1.0 - pow(1.0 - life, 2.0)) * lifetime;
	vec4 position = start + velocity * travelled;
	// Circle the middle, in the horizontal plane and a little through W.
	float angle = swirl * travelled * (0.5 + s3.y);
	position = turn(position, 0, 2, angle);
	position = turn(position, 1, 3, angle * 0.35);
	centre = position;
	// They pop into being, then shrink away.
	size = particle_size * (1.0 - size_random + size_random * 2.0 * s3.z) * smoothstep(0.0, 0.06, life) * (1.0 - life * life);
	shown = s3.w;
	return true;
}

bool tess_vertex(vec4 local, mat4 basis, vec4 origin, out vec4 position, out vec3 color, out float alpha) {
	ivec4 cell = ivec4(floor(local / LATTICE + 0.5));
	vec4 corner = (local - vec4(cell) * LATTICE) / PARTICLE_HALF; // One of the tesseract's 16 corners.
	vec4 centre;
	float size;
	float life;
	vec4 rnd;
	float shown;
	position = vec4(0.0);
	color = vec3(0.0);
	alpha = 0.0;
	if (!particle(cell, centre, size, life, rnd, shown)) {
		return false;
	}
	// Each cube tumbles at its own speed, so they catch the light differently.
	float spin = tumble * life * (rnd.z * 2.0 - 1.0);
	corner = turn(corner, 0, 1, spin + rnd.w * 6.2832);
	corner = turn(corner, 2, 3, spin * 0.7 + rnd.z * 6.2832);
	corner = turn(corner, 0, 2, spin * 0.4);
	corner.w *= w_stretch;
	position = basis * (centre + corner * size) + origin;
	float flicker = 1.0 - twinkle * (0.5 + 0.5 * sin(TIME * 22.0 + shown * 60.0));
	color = mix(color_dark.rgb, color_bright.rgb, rnd.w) * flicker * glow;
	alpha = smoothstep(0.0, 0.05, life) * (1.0 - smoothstep(0.55, 1.0, life));
	return true;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 view[4];
	vec3 colors[4];
	float alphas[4];
	bool alive = true;
	for (int k = 0; k < 4; k++) {
		vec4 p;
		vec3 c;
		float a;
		alive = tess_vertex(local[k], basis, modelview_origin, p, c, a) && alive;
		view[k] = p;
		colors[k] = c;
		alphas[k] = a;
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
		v_alpha = mix(alphas[a], alphas[b], t);
	}
}

void fragment() {
	// Shade each flat face a little differently, so the cubes read as solid.
	vec3 face = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)) + vec3(0.000001));
	float light = 0.62 + 0.38 * abs(dot(face, normalize(vec3(0.3, 0.8, 0.5))));
	ALBEDO = v_color * light;
	ALPHA = clamp(v_alpha, 0.0, 1.0);
}
