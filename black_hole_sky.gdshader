// Black hole sky for godot-4d (WorldEnvironment4D).
//
// A distant black hole with a gravitationally lensed accretion disk and a lensed
// starfield. Rays are traced through a Schwarzschild-style bending field
// (acceleration = -1.5 * h^2 * r / r^5, horizon radius = 1). In 4D a ray never leaves
// the plane spanned by its direction and the direction to the hole, so the whole
// trace is done in that plane. The shadow edge comes out at 2.6 horizon radii, as it should.
//
// The black hole sits where the first DirectionalLight4D points (its local +Z axis,
// like the sun in the sunset sky). The disk lies flat across the WorldEnvironment4D's
// up axis, tilted by disk_tilt_degrees towards the viewer.
shader_type sky;

// Supplied by godot-4d immediately before rendering.
uniform vec4 world_up_direction_4d = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec4 light0_direction_4d = vec4(0.0, 0.0, 1.0, 0.0);
uniform bool light0_enabled = false;
uniform float energy_multiplier = 1.0;

// Set by the material script every frame: the camera's rotation, so stars and the disk
// pattern stay fixed in the world. The identity makes them follow the camera instead.
uniform mat4 star_frame;

group_uniforms hole;
uniform float camera_distance : hint_range(4.0, 100.0) = 14.0;       // in horizon radii
uniform float disk_inner : hint_range(1.5, 20.0) = 3.0;              // 3 = innermost stable orbit
uniform float disk_outer : hint_range(2.0, 40.0) = 8.0;
uniform float disk_tilt_degrees : hint_range(0.0, 85.0) = 10.0;      // 0 = edge on
uniform int march_steps : hint_range(40, 256) = 140;
group_uniforms;

group_uniforms disk;
uniform float disk_brightness : hint_range(0.0, 20.0) = 4.5;
uniform float doppler : hint_range(0.0, 2.0) = 1.0;                  // 0 = no beaming
uniform float spin_speed : hint_range(0.0, 5.0) = 0.3;
uniform vec3 disk_hot : source_color = vec3(1.0, 0.72, 0.42);
uniform vec3 disk_cold : source_color = vec3(0.95, 0.16, 0.02);
group_uniforms;

group_uniforms stars;
uniform float star_density : hint_range(0.0, 4.0) = 1.0;
uniform float star_brightness : hint_range(0.0, 10.0) = 1.0;
uniform float star_size : hint_range(0.01, 0.3) = 0.05;
group_uniforms;

const int MAX_STEPS = 256;
const float STAR_CELLS = 30.0;

uvec3 pcg3d(uvec3 v) {
	v = v * uvec3(1664525u) + uvec3(1013904223u);
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v = v ^ (v >> uvec3(16u));
	v.x += v.y * v.z;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	return v;
}

// Random vector in [0, 1] for an integer cell (cells are shifted so they are never negative).
vec3 hash3(vec3 cell) {
	return vec3(pcg3d(uvec3(cell + vec3(256.0)))) * (1.0 / 4294967295.0);
}

float value_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = p - i;
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash3(i).x;
	float n100 = hash3(i + vec3(1.0, 0.0, 0.0)).x;
	float n010 = hash3(i + vec3(0.0, 1.0, 0.0)).x;
	float n110 = hash3(i + vec3(1.0, 1.0, 0.0)).x;
	float n001 = hash3(i + vec3(0.0, 0.0, 1.0)).x;
	float n101 = hash3(i + vec3(1.0, 0.0, 1.0)).x;
	float n011 = hash3(i + vec3(0.0, 1.0, 1.0)).x;
	float n111 = hash3(i + vec3(1.0, 1.0, 1.0)).x;
	return mix(mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
			mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y), f.z);
}

// Swirling, streaky texture for the disk. q is a point in the disk, in world axes.
float disk_texture(vec3 q, float rho, float spin) {
	float phase = spin / (pow(rho, 1.5) + 0.5);
	float cs = cos(phase);
	float sn = sin(phase);
	vec3 qq = vec3(q.x * cs - q.y * sn, q.x * sn + q.y * cs, q.z);
	float n = 0.6 * value_noise(qq * 1.4) + 0.3 * value_noise(qq * 3.1 + 7.0) + 0.1 * value_noise(qq * 7.3 + 3.0);
	return (0.45 + 0.9 * n) * (0.88 + 0.12 * sin(rho * 13.0));
}

// Stars are points on the sky sphere of the camera's 3D slice. A true 4D point would almost never
// lie inside the slice, so each star is a rod that runs along W, and only X, Y, Z are used.
vec3 star_field(vec3 dir) {
	vec3 n = normalize(dir);
	vec3 p = n * STAR_CELLS;
	vec3 cell = floor(p);
	vec3 local = p - cell;
	vec3 r0 = hash3(cell);
	if (r0.x > 0.06 * star_density) {
		return vec3(0.0);
	}
	vec3 r1 = hash3(cell + vec3(17.0));
	vec3 r2 = hash3(cell + vec3(41.0));
	vec3 delta = vec3(0.25) + 0.5 * r1 - local;
	delta -= dot(delta, n) * n; // only the sideways offset matters, the stars are infinitely far
	float size2 = star_size * star_size;
	float spot = exp(-dot(delta, delta) / size2);
	float magnitude = pow(r0.y, 4.0) * 18.0 + 1.5;
	vec3 tint = vec3(0.8 + 0.4 * r0.z, 0.9 + 0.1 * r2.x, 1.2 - 0.4 * r0.z);
	return tint * spot * magnitude * star_brightness;
}

void sky() {
	if (AT_CUBEMAP_PASS) {
		// Ambient light and reflections only: a very dim space colour, no ray tracing.
		COLOR = vec3(0.004, 0.005, 0.008) * energy_multiplier;
	} else {
	}
	vec4 e = vec4(EYEDIR, 0.0);
	if (!light0_enabled) {
		COLOR = star_field((star_frame * e).xyz) * energy_multiplier;
	} else {
	}

	// Frame of the trace: h points at the hole, t is the sideways direction of this ray.
	vec4 h = normalize(light0_direction_4d);
	float c = clamp(dot(e, h), -1.0, 1.0);
	float s = sqrt(max(0.0, 1.0 - c * c));
	vec4 up = normalize(world_up_direction_4d);
	vec4 up_side = up - dot(up, h) * h;
	if (length(up_side) < 1e-4) {
		up_side = vec4(1.0, 0.0, 0.0, 0.0) - h.x * h;
	}
	up_side = normalize(up_side);
	vec4 side_vec = e - c * h;
	vec4 t = s > 1e-5 ? side_vec / s : up_side;

	// Disk axis: perpendicular to the viewing direction when the tilt is 0.
	float tilt = radians(disk_tilt_degrees);
	vec4 u = normalize(up_side * cos(tilt) + h * sin(tilt));
	vec2 ud = vec2(dot(h, u), dot(t, u));

	// Direction of the disk's rotation: a plane inside the disk, with a fixed world axis.
	vec4 a1 = -sin(tilt) * up_side + cos(tilt) * h;
	vec4 world_x = transpose(star_frame) * vec4(1.0, 0.0, 0.0, 0.0);
	vec4 a2 = world_x - dot(world_x, h) * h - dot(world_x, up_side) * up_side;
	if (length(a2) < 1e-4) {
		vec4 world_w = transpose(star_frame) * vec4(0.0, 0.0, 0.0, 1.0);
		a2 = world_w - dot(world_w, h) * h - dot(world_w, up_side) * up_side;
	}
	a2 = normalize(a2);

	float spin = TIME * spin_speed;
	vec2 pos = vec2(-camera_distance, 0.0);
	vec2 vel = vec2(c, s);
	float h2 = camera_distance * camera_distance * s * s;
	float side_prev = dot(pos, ud);
	vec3 light = vec3(0.0);
	float transmittance = 1.0;
	bool escaped = false;
	bool captured = false;
	float inner_temp = pow(3.6, -0.75) * pow(max(1.0 - sqrt(disk_inner / 3.6), 0.0), 0.25) + 1e-6;

	for (int i = 0; i < MAX_STEPS; i++) {
		if (i >= march_steps) {
			break;
		}
		float r = length(pos);
		float dt = clamp(0.07 * (r - 0.6) + 0.01, 0.02, 0.7);
		vec2 next_pos = pos + vel * dt;
		float r2 = length(next_pos);
		float r5 = r2 * r2 * r2 * r2 * r2;
		vec2 next_vel = vel - 1.5 * h2 * next_pos / max(r5, 1e-6) * dt;

		// Did this step cross the disk plane?
		float side = dot(next_pos, ud);
		if (side_prev * side < 0.0 && transmittance > 0.01) {
			vec2 hit = mix(pos, next_pos, side_prev / (side_prev - side));
			float rho = length(hit);
			if (rho > disk_inner && rho < disk_outer) {
				vec4 point4 = hit.x * h + hit.y * t;
				vec4 dir4 = normalize(vel.x * h + vel.y * t);
				vec4 orbit = a1 * dot(point4, a2) - a2 * dot(point4, a1);
				orbit = orbit / max(length(orbit), 1e-4);
				float beta = sqrt(0.5 / max(rho, 1.0)) * doppler;
				float gamma = 1.0 / sqrt(1.0 - beta * beta);
				float shift = 1.0 / (gamma * (1.0 + beta * dot(dir4, orbit)));
				float temp = pow(rho, -0.75) * pow(max(1.0 - sqrt(disk_inner / rho), 0.0), 0.25);
				temp = clamp(temp / inner_temp * shift, 0.0, 3.0);
				float heat = clamp((temp - 0.35) / 1.3, 0.0, 1.0);
				vec3 colour = mix(disk_cold, disk_hot, heat);
				float glow = pow(disk_inner / rho, 2.2) * max(1.0 - sqrt(disk_inner / rho), 0.0) * 3.0;
				vec4 world_point = star_frame * point4;
				float tex = disk_texture(vec3(world_point.x, world_point.z, world_point.w), rho, spin);
				vec3 emission = colour * glow * disk_brightness * shift * shift * shift * tex;
				float alpha = clamp((rho - disk_inner) / 0.25, 0.0, 1.0) * clamp((disk_outer - rho) / 1.5, 0.0, 1.0) * 0.92;
				light += transmittance * alpha * emission;
				transmittance *= 1.0 - alpha;
			}
		}

		pos = next_pos;
		vel = next_vel;
		side_prev = side;
		if (r2 < 1.0) {
			captured = true;
			break;
		}
		if (r2 > camera_distance * 0.999 && dot(pos, vel) > 0.0) {
			escaped = true;
			break;
		}
	}
	// Rays that are still circling when the steps run out are almost on the photon sphere: treat as shadow.
	if (!escaped && !captured) {
		captured = true;
	}
	if (!captured) {
		vec4 out_dir = normalize(vel.x * h + vel.y * t);
		light += transmittance * star_field((star_frame * out_dir).xyz);
	}
	COLOR = light * energy_multiplier;
}
