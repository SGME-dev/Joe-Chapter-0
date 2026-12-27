// Shared by the three laser-impact shaders (sparks, chips and the hot spot).
//
// The floor is the plane y = 0 and "up" is +y, in the node's own space. The mesh is a field of tiny
// needles, each parked on its own point of a lattice. The lattice point is only the particle's
// identity: it is hashed for random numbers, and the needle is then flown along a bouncing arc.
// The slicing code follows godot-4d's tetra_cross_section_shader.glsl (Unlicense).

// Must match FxUtil4D.
const float LATTICE = 0.14;
const float NEEDLE_HALF_LENGTH = 0.05;
const float NEEDLE_HALF_WIDTH = 0.02;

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
uniform float stop_time = 1.0e9; // Particles only start before this time. Later ones never appear.
uniform bool repeat = true;
uniform float delay_spread : hint_range(0.0, 1.0) = 1.0; // 1 spreads starts over a whole lifetime.
uniform float intensity : hint_range(0.0, 1.0) = 1.0; // The fraction of particles that are active.
uniform float lifetime = 0.6;
uniform float seed = 0.0;
uniform float speed = 0.5;
uniform float speed_random : hint_range(0.0, 1.0) = 0.5;
uniform float gravity = 2.0;
uniform float bounce : hint_range(0.0, 1.0) = 0.35;
uniform float friction : hint_range(0.0, 1.0) = 0.5;
uniform float start_radius = 0.01;
uniform float min_elevation = 0.3; // Radians above the floor.
uniform float max_elevation = 1.45;
uniform float w_spread : hint_range(0.0, 1.0) = 0.3;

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

float det3(vec3 a, vec3 b, vec3 c) {
	return dot(a, cross(b, c));
}

// The one direction perpendicular to all three given ones.
vec4 cross4(vec4 a, vec4 b, vec4 c) {
	return vec4(
		det3(a.yzw, b.yzw, c.yzw), -det3(a.xzw, b.xzw, c.xzw),
		det3(a.xyw, b.xyw, c.xyw), -det3(a.xyz, b.xyz, c.xyz));
}

// Three more directions to go with the unit vector `f0`, so that they are all perpendicular. `f1`
// is as close to W as it can be, so a bolt can be a different thickness in W than elsewhere.
void make_frame(vec4 f0, out vec4 f1, out vec4 f2, out vec4 f3) {
	f1 = vec4(0.0, 0.0, 0.0, 1.0) - f0.w * f0;
	f1 = length(f1) < 0.001 ? vec4(0.0, 1.0, 0.0, 0.0) - f0.y * f0 : f1;
	f1 = normalize(f1);
	vec4 axis = vec4(1.0, 0.0, 0.0, 0.0);
	vec4 a = abs(f0);
	if (a.y < a.x && a.y < a.z) { axis = vec4(0.0, 1.0, 0.0, 0.0); }
	if (a.z < a.x && a.z < a.y) { axis = vec4(0.0, 0.0, 1.0, 0.0); }
	f2 = normalize(axis - dot(axis, f0) * f0 - dot(axis, f1) * f1);
	f3 = normalize(cross4(f0, f1, f2));
}

// Where a particle is. `life` runs from 0 to 1, `flight` is how long it has been in the air, and
// `rnd` holds four numbers that stay the same for the particle's whole life.
// Returns false when the particle is not alive. All four vertices of a needle agree on that.
bool simulate(ivec4 cell, out vec4 pos, out vec4 vel, out float life, out float flight, out vec4 rnd) {
	pos = vec4(0.0);
	vel = vec4(0.0);
	life = 0.0;
	flight = 0.0;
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

	// A direction along the floor (the x, z and w axes), then tilted up by an elevation angle.
	vec3 h = (s.xyz + s2.xyz) - 1.0;
	h.z *= w_spread;
	h = normalize(h + vec3(0.0001));
	float elevation = mix(min_elevation, max_elevation, s2.w);
	float flat_part = cos(elevation);
	vec4 u = vec4(h.x * flat_part, sin(elevation), h.y * flat_part, h.z * flat_part) * (speed * (1.0 - speed_random * s.w));
	vec3 start = (s3.xyz * 2.0 - 1.0) * start_radius;
	vec3 uh = vec3(u.x, u.z, u.w);

	// Up to the floor and down again, then one smaller bounce that skids to a stop.
	float g = max(gravity, 0.0001);
	float t1 = 2.0 * u.y / g;
	if (tt < t1) {
		vec3 ph = start + uh * tt;
		pos = vec4(ph.x, u.y * tt - 0.5 * g * tt * tt, ph.y, ph.z);
		vel = vec4(u.x, u.y - g * tt, u.z, u.w);
		flight = tt;
	} else {
		float t2 = tt - t1;
		float vy2 = u.y * bounce;
		float t2_end = 2.0 * vy2 / g;
		float tc = min(t2, t2_end);
		vec3 ph = start + uh * t1 + uh * friction * tc;
		pos = vec4(ph.x, max(vy2 * tc - 0.5 * g * tc * tc, 0.0), ph.y, ph.z);
		// Once at rest the heading is kept, but flat on the floor, so streaks lie down.
		vel = t2 < t2_end
				? vec4(u.x * friction, vy2 - g * t2, u.z * friction, u.w * friction)
				: vec4(u.x, 0.0, u.z, u.w) * 0.001;
		flight = t1 + tc;
	}
	rnd = vec4(rnd.zw, s3.w, s.z);
	return true;
}
