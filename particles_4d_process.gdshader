// 4D particle simulation (a particles-type shader, the same kind a GPUParticles3D process material uses).
// Every particle lives in 4D world space (x, y, z, w). Each step this shader moves it in 4D, then
// converts it to the camera's 3D slice: the particle is a small 4D ball, and the 3D ball you see is
// where that ball crosses the camera's hyperplane. So a particle grows from nothing as it nears the
// slice, is biggest when w = 0 and shrinks away again as it leaves.
//
// Driven by particle_system_4d.gd. Per-particle state:
//   USERDATA1 = 4D world position     USERDATA2 = 4D velocity
//   USERDATA3 = (age, random A, random B, unused)
// Output for the draw shader:
//   TRANSFORM = camera-relative 3D position + slice size    COLOR = final colour
//   CUSTOM    = (spin angle, life 0..1, w / radius, unused)
shader_type particles;
render_mode disable_velocity, disable_force;

// ---- Set every frame by the script ----
uniform vec4 cam_position = vec4(0.0);          // Camera 4D world position.
uniform mat4 cam_basis_inv;                     // Inverse of the camera's 4D basis (world -> camera).
uniform vec4 emitter_position = vec4(0.0);      // Emitter 4D world position.
uniform mat4 emitter_basis;                     // Emitter 4D basis (orientation + scale).

// ---- Emission ----
// 0 = point, 1 = 4D ball (volume), 2 = 3-sphere (4D surface), 3 = 4D box, 4 = flat 3D ball (w = 0 only)
uniform int emission_shape : hint_range(0, 4) = 1;
uniform vec4 emission_extents = vec4(0.5, 0.5, 0.5, 0.5); // Ball/sphere: x is the radius. Box: half-sizes.
uniform vec4 emit_direction = vec4(0.0, 1.0, 0.0, 0.0);   // In emitter space.
uniform float spread_degrees : hint_range(0.0, 180.0) = 25.0;
uniform float speed_min = 2.0;
uniform float speed_max = 4.0;

// ---- Forces ----
uniform vec4 gravity = vec4(0.0, -9.8, 0.0, 0.0);
uniform float drag = 0.0;
uniform float turbulence_strength = 0.0;
uniform float turbulence_scale = 0.5;
uniform float turbulence_speed = 0.5;
// Angular speed (rad/s) around the emitter in the XW, YW and ZW planes. Sends particles through the slice.
uniform vec3 w_swirl = vec3(0.0);

// ---- Look ----
uniform float radius_4d = 0.1;                  // Radius of the 4D ball at the start of life.
uniform float size_end_scale : hint_range(0.0, 8.0) = 0.0; // Radius multiplier at end of life.
uniform float size_random : hint_range(0.0, 1.0) = 0.3;
uniform float spin_speed = 0.0;
uniform vec4 color_start : source_color = vec4(1.0, 0.85, 0.5, 1.0);
uniform vec4 color_mid : source_color = vec4(1.0, 0.4, 0.1, 1.0);
uniform vec4 color_end : source_color = vec4(0.3, 0.05, 0.02, 0.0);
uniform float fade_in : hint_range(0.0, 0.5) = 0.03;
uniform float fade_out : hint_range(0.0, 0.9) = 0.4;
// How soft the slice is. 0 = particle is fully opaque wherever it touches the slice, higher fades its
// edges so it dims as it leaves the slice.
uniform float slice_softness : hint_range(0.0, 4.0) = 1.0;

// ------------------------------------------------------------------ random

float rand_from_seed(inout uint seed) {
	int k;
	int s = int(seed);
	if (s == 0) {
		s = 305420679;
	}
	k = s / 127773;
	s = 16807 * (s - k * 127773) - 2836 * k;
	if (s < 0) {
		s += 2147483647;
	}
	seed = uint(s);
	return float(seed % uint(65536)) / 65535.0;
}

// A uniformly random direction in 4D (4 gaussians, normalised).
vec4 random_unit4(inout uint seed) {
	float u1 = max(rand_from_seed(seed), 0.00001);
	float u2 = rand_from_seed(seed);
	float u3 = max(rand_from_seed(seed), 0.00001);
	float u4 = rand_from_seed(seed);
	float r1 = sqrt(-2.0 * log(u1));
	float r2 = sqrt(-2.0 * log(u3));
	vec4 v = vec4(r1 * cos(TAU * u2), r1 * sin(TAU * u2), r2 * cos(TAU * u4), r2 * sin(TAU * u4));
	return normalize(v + vec4(0.00001));
}

vec3 random_unit3(inout uint seed) {
	vec4 v = random_unit4(seed);
	return normalize(v.xyz + vec3(0.00001));
}

// ------------------------------------------------------------------ 4D value noise (vec4 out)

vec4 hash44(vec4 p4) {
	p4 = fract(p4 * vec4(0.1031, 0.1030, 0.0973, 0.1099));
	p4 += dot(p4, p4.wzxy + 33.33);
	return fract((p4.xxyz + p4.yzzw) * p4.zywx);
}

vec4 noise44(vec4 p) {
	vec4 i = floor(p);
	vec4 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec4 sum = vec4(0.0);
	for (int c = 0; c < 16; c++) {
		vec4 o = vec4(float(c & 1), float((c >> 1) & 1), float((c >> 2) & 1), float((c >> 3) & 1));
		vec4 wv = mix(vec4(1.0) - f, f, o);
		sum += hash44(i + o) * (wv.x * wv.y * wv.z * wv.w);
	}
	return sum;
}

vec2 rot2(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

// ------------------------------------------------------------------ helpers

mat4 unscaled(mat4 m) {
	return mat4(normalize(m[0] + vec4(0.00001, 0.0, 0.0, 0.0)), normalize(m[1] + vec4(0.0, 0.00001, 0.0, 0.0)), normalize(m[2] + vec4(0.0, 0.0, 0.00001, 0.0)), normalize(m[3] + vec4(0.0, 0.0, 0.0, 0.00001)));
}

vec4 emission_offset(inout uint seed) {
	vec4 local = vec4(0.0);
	if (emission_shape == 1) {
		local = random_unit4(seed) * (pow(rand_from_seed(seed), 0.25) * emission_extents.x);
	} else if (emission_shape == 2) {
		local = random_unit4(seed) * emission_extents.x;
	} else if (emission_shape == 3) {
		vec4 r = vec4(rand_from_seed(seed), rand_from_seed(seed), rand_from_seed(seed), rand_from_seed(seed));
		local = (r * 2.0 - 1.0) * emission_extents;
	} else if (emission_shape == 4) {
		local = vec4(random_unit3(seed) * (pow(rand_from_seed(seed), 0.3333333) * emission_extents.x), 0.0);
	}
	return emitter_basis * local;
}

vec4 emission_direction(inout uint seed) {
	vec4 d = normalize(emit_direction + vec4(0.00001, 0.0, 0.0, 0.0));
	// Pick a random direction perpendicular to d, then tilt d towards it by up to the spread angle.
	vec4 r = random_unit4(seed);
	r = normalize(r - d * dot(r, d) + vec4(0.00001));
	float theta = radians(spread_degrees) * sqrt(rand_from_seed(seed));
	vec4 local_dir = d * cos(theta) + r * sin(theta);
	return normalize(unscaled(emitter_basis) * local_dir);
}

// ------------------------------------------------------------------ simulation

void start() {
	uint seed = RANDOM_SEED;
	vec4 pos = emitter_position + emission_offset(seed);
	float speed = mix(speed_min, speed_max, rand_from_seed(seed));
	vec4 vel = emission_direction(seed) * speed;
	float rand_a = rand_from_seed(seed);
	float rand_b = rand_from_seed(seed);

	USERDATA1 = pos;
	USERDATA2 = vel;
	USERDATA3 = vec4(0.0, rand_a, rand_b, 0.0);
	VELOCITY = vec3(0.0);
	COLOR = vec4(0.0);
	CUSTOM = vec4(0.0);
	TRANSFORM = mat4(1.0);
}

void process() {
	vec4 pos = USERDATA1;
	vec4 vel = USERDATA2;
	float age = USERDATA3.x + DELTA;
	float rand_a = USERDATA3.y;
	float rand_b = USERDATA3.z;
	float life = clamp(age / max(LIFETIME, 0.0001), 0.0, 1.0);

	// ---- Move in 4D ----
	vec4 acc = gravity;
	if (turbulence_strength > 0.0) {
		vec4 n = noise44(pos * turbulence_scale + vec4(1.3, 2.1, 3.7, 5.3) * (TIME * turbulence_speed));
		acc += (n * 2.0 - 1.0) * turbulence_strength;
	}
	vel += acc * DELTA;
	vel *= exp(-drag * DELTA);
	pos += vel * DELTA;

	if (dot(w_swirl, w_swirl) > 0.0) {
		vec4 off = pos - emitter_position;
		vec2 xw = rot2(vec2(off.x, off.w), w_swirl.x * DELTA);
		off = vec4(xw.x, off.y, off.z, xw.y);
		vec2 yw = rot2(vec2(off.y, off.w), w_swirl.y * DELTA);
		off = vec4(off.x, yw.x, off.z, yw.y);
		vec2 zw = rot2(vec2(off.z, off.w), w_swirl.z * DELTA);
		off = vec4(off.x, off.y, zw.x, zw.y);
		pos = emitter_position + off;
	}

	// ---- Slice the 4D ball with the camera's hyperplane ----
	vec4 rel = cam_basis_inv * (pos - cam_position);
	float ball = radius_4d * mix(1.0, size_end_scale, life) * mix(1.0 - size_random, 1.0, rand_a);
	ball = max(ball, 0.00001);
	float t = rel.w / ball;
	float inside = 1.0 - t * t; // > 0 where the hyperplane cuts the ball.
	float slice_radius = ball * sqrt(max(inside, 0.0));
	float pop = smoothstep(0.0, max(fade_in, 0.0001), life);
	float diameter = (inside > 0.0 ? 2.0 * slice_radius : 0.0) * pop;

	// ---- Colour over life ----
	vec4 col = life < 0.5 ? mix(color_start, color_mid, life * 2.0) : mix(color_mid, color_end, life * 2.0 - 1.0);
	float edge_alpha = clamp(inside, 0.0, 1.0);
	col.a *= pow(edge_alpha, slice_softness);
	col.a *= 1.0 - smoothstep(1.0 - max(fade_out, 0.0001), 1.0, life);

	TRANSFORM = mat4(vec4(diameter, 0.0, 0.0, 0.0), vec4(0.0, diameter, 0.0, 0.0), vec4(0.0, 0.0, diameter, 0.0), vec4(rel.xyz, 1.0));
	COLOR = col;
	CUSTOM = vec4(spin_speed * age + rand_b * TAU, life, t, 0.0);
	VELOCITY = vec3(0.0);

	USERDATA1 = pos;
	USERDATA2 = vel;
	USERDATA3 = vec4(age, rand_a, rand_b, 0.0);

	if (age >= LIFETIME) {
		ACTIVE = false;
	}
}
