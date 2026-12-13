// Gravitational lensing + ray-traced accretion disk for godot-4d (Cross-section / Combined engines).
// Driven by black_hole_lens_4d.gd, which adds a full-screen quad with this shader into the 4D
// renderer's private World3D. It runs after the opaque pass, so it bends the sky AND every
// opaque 4D mesh behind the black hole, draws the shadow, and leaves things in front untouched.
//
// The accretion disk is not a mesh: each pixel traces a bent light path through the hole's
// gravity (Schwarzschild photon orbits), so the far side of the disk shows up arched over the
// top and under the shadow, with Doppler beaming, gravitational redshift and blackbody colour.
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, ambient_light_disabled, fog_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;

// ---- Set every frame by the script (view space = camera-relative 4D xyz) ----
uniform vec3 bh_position = vec3(0.0, 0.0, -10.0);
uniform float schwarzschild_radius = 1.0;
// Off until the script has sent a real position, so a failed update never shows a stray hole.
uniform bool lens_active = false;
uniform vec3 disk_normal = vec3(0.0, 1.0, 0.0);
uniform vec3 disk_tangent = vec3(1.0, 0.0, 0.0);
uniform float time = 0.0;

// ---- Lensing ----
uniform float lens_strength : hint_range(0.0, 5.0) = 1.0;
uniform float influence_radius : hint_range(2.0, 200.0) = 30.0;
uniform bool draw_shadow = true;
uniform vec4 shadow_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform vec4 photon_ring_color : source_color = vec4(1.0, 0.78, 0.5, 1.0);
uniform float photon_ring_intensity : hint_range(0.0, 20.0) = 0.6;
uniform float photon_ring_width : hint_range(0.001, 0.5) = 0.04;

// ---- Accretion disk (radii in Schwarzschild radii; 3 = innermost stable orbit) ----
uniform bool disk_enabled = true;
uniform float disk_inner_radius : hint_range(1.0, 20.0) = 3.0;
uniform float disk_outer_radius : hint_range(2.0, 60.0) = 12.0;
uniform float disk_temperature : hint_range(1000.0, 40000.0) = 7000.0; // Kelvin, hottest part
uniform float disk_brightness : hint_range(0.0, 50.0) = 2.0;
uniform float disk_opacity : hint_range(0.0, 1.0) = 0.9;
uniform float disk_turbulence : hint_range(0.0, 1.0) = 0.75;
uniform float disk_rotation_speed : hint_range(-10.0, 10.0) = 1.0; // Sign = spin direction
uniform float doppler_strength : hint_range(0.0, 1.0) = 1.0;
uniform float beaming_power : hint_range(0.0, 5.0) = 3.0;
uniform int march_steps : hint_range(16, 400) = 180;

const float B_CRIT_FACTOR = 2.598076211; // 3 * sqrt(3) / 2

void vertex() {
	// Cover the whole screen regardless of the camera (QuadMesh of size 1 -> [-1, 1] NDC).
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

// ------------------------------------------------------------------ screen helpers

vec3 view_pos_from_depth(vec2 uv, float depth, mat4 inv_proj) {
	vec4 v = inv_proj * vec4(uv * 2.0 - 1.0, depth, 1.0);
	return v.xyz / v.w;
}

float surface_distance(vec2 uv, mat4 inv_proj) {
	float d = textureLod(depth_tex, uv, 0.0).r;
	if (d <= 1e-7) {
		return 1e20; // Reversed-Z: 0 is the far plane / sky.
	}
	return length(view_pos_from_depth(uv, d, inv_proj));
}

vec3 project_dir(vec3 dir, mat4 proj) {
	vec4 clip = proj * vec4(dir, 1.0);
	if (clip.w <= 1e-5) {
		return vec3(0.5, 0.5, -1.0);
	}
	return vec3(clip.xy / clip.w * 0.5 + 0.5, 1.0);
}

vec3 bend_ray(vec3 bh_dir, vec3 perp, float theta, float bend) {
	float a = clamp(theta - bend, -3.0, 3.0);
	return normalize(bh_dir * cos(a) + perp * sin(a));
}

// ------------------------------------------------------------------ noise + colour

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash13(i), hash13(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash13(i + vec3(0.0, 1.0, 0.0)), hash13(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(hash13(i + vec3(0.0, 0.0, 1.0)), hash13(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash13(i + vec3(0.0, 1.0, 1.0)), hash13(i + vec3(1.0, 1.0, 1.0)), f.x), f.y),
		f.z);
}

float fbm(vec3 p) {
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		s += a * vnoise(p);
		p = p * 2.03 + vec3(1.7, 9.2, 3.1);
		a *= 0.5;
	}
	return s / 0.9375;
}

// Approximate blackbody colour (linear RGB, max channel ~1) for a temperature in Kelvin.
vec3 blackbody(float kelvin) {
	float t = clamp(kelvin, 1000.0, 40000.0) / 100.0;
	vec3 c;
	if (t <= 66.0) {
		c.r = 1.0;
		c.g = clamp(0.39008157877 * log(t) - 0.63184144378, 0.0, 1.0);
	} else {
		c.r = clamp(1.29293618606 * pow(t - 60.0, -0.1332047592), 0.0, 1.0);
		c.g = clamp(1.12989086089 * pow(t - 60.0, -0.0755148492), 0.0, 1.0);
	}
	if (t >= 66.0) {
		c.b = 1.0;
	} else if (t <= 19.0) {
		c.b = 0.0;
	} else {
		c.b = clamp(0.54320678911 * log(t - 10.0) - 1.19625408914, 0.0, 1.0);
	}
	return pow(c, vec3(2.2));
}

// ------------------------------------------------------------------ accretion disk

// Emission (rgb) and opacity (a) where a light path crosses the disk plane at q.
// q is relative to the hole in Schwarzschild radii; dir is the path direction (camera -> scene).
vec4 disk_sample(vec3 q, vec3 dir, vec3 n, vec3 t1) {
	float r = length(q);
	float rin = disk_inner_radius;
	float rout = max(disk_outer_radius, rin + 0.5);
	if (r < rin || r > rout) {
		return vec4(0.0);
	}
	vec3 t2 = cross(n, t1);
	float phi = atan(dot(q, t2), dot(q, t1));

	// Keplerian differential rotation: inner parts orbit faster, which winds the bands up.
	float omega = disk_rotation_speed * 2.0 * pow(r, -1.5);
	float phase = phi - mod(omega * time, TAU);
	vec2 ang = vec2(cos(phase), sin(phase));
	float big = fbm(vec3(ang * 1.6, r * 1.3));
	float fine = fbm(vec3(ang * 5.0, r * 7.0));
	float bands = 0.75 + 0.25 * sin(r * 9.0 + fine * 6.0);
	float clump = smoothstep(0.2, 0.85, big * 0.65 + fine * 0.45) * bands;
	float density = mix(1.0, clump * 1.4, disk_turbulence);
	density *= smoothstep(rin, rin * 1.06, r) * (1.0 - smoothstep(rout * 0.55, rout, r));

	// Thin-disk temperature profile (peaks just outside the inner edge, cools outward).
	float x = r / rin;
	float novikov = pow(x, -0.75) * pow(max(1.0 - inversesqrt(x), 0.0), 0.25) / 0.488;
	float tprof = mix(pow(x, -0.75), novikov, 0.5);

	// Relativistic Doppler (approaching side brighter + bluer) and gravitational redshift.
	float beta = clamp(sqrt(0.5 / max(r - 1.0, 0.01)), 0.0, 0.95) * sign(disk_rotation_speed);
	vec3 u = normalize(cross(n, q));
	float gamma = inversesqrt(1.0 - beta * beta);
	float g_dop = 1.0 / (gamma * (1.0 + beta * dot(u, dir)));
	float g_grav = sqrt(max(1.0 - 1.0 / r, 0.0));
	float g = mix(1.0, g_dop * g_grav, doppler_strength);

	vec3 col = blackbody(disk_temperature * tprof * g);
	col *= disk_brightness * tprof * tprof * pow(g, beaming_power);
	return vec4(col * density, clamp(density * disk_opacity, 0.0, 1.0));
}

// Traces the bent path of the light reaching the camera along `dir` and accumulates the disk.
// Units: Schwarzschild radius = 1. Uses the photon-orbit equation a = -1.5 h^2 p / r^5.
vec4 march_disk(vec3 cam_rel, vec3 dir) {
	vec4 acc = vec4(0.0);
	vec3 n = normalize(disk_normal);
	vec3 t1 = disk_tangent - n * dot(disk_tangent, n);
	t1 = length(t1) > 1e-4 ? normalize(t1) : normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));

	vec3 p = cam_rel;
	vec3 v = dir;
	float R = max(disk_outer_radius * 1.3, 8.0);
	float pp = dot(p, p);
	if (pp > R * R) {
		// Skip the straight part of the path: jump to where it enters the disk's sphere.
		float bq = dot(p, v);
		float disc = bq * bq - (pp - R * R);
		if (disc <= 0.0 || bq >= 0.0) {
			return acc;
		}
		p += v * (-bq - sqrt(disc));
	}
	vec3 hv = cross(p, v);
	float h2 = dot(hv, hv);

	for (int i = 0; i < march_steps; i++) {
		float r = length(p);
		if (r < 1.0) {
			break; // Fell through the horizon.
		}
		if (r > R * 1.01 && dot(p, v) > 0.0) {
			break; // Escaped.
		}
		float dt = clamp(0.12 * (r - 0.9), 0.015, 0.8);
		v += (-1.5 * h2 * p / pow(r, 5.0)) * dt;
		vec3 pn = p + v * dt;
		float h0 = dot(p, n);
		float h1 = dot(pn, n);
		if (h0 * h1 < 0.0) {
			vec3 q = mix(p, pn, h0 / (h0 - h1));
			vec4 d = disk_sample(q, normalize(v), n, t1);
			acc.rgb += (1.0 - acc.a) * d.rgb;
			acc.a += (1.0 - acc.a) * d.a;
			if (acc.a > 0.995) {
				break;
			}
		}
		p = pn;
	}
	return acc;
}

// ------------------------------------------------------------------ main

void fragment() {
	if (!lens_active) {
		discard;
	}
	// Already in view space: the 4D meshes skip VIEW_MATRIX too (POSITION = PROJECTION * view pos).
	vec3 bh = bh_position;
	float D = length(bh);
	if (D < 1e-4 || schwarzschild_radius <= 0.0) {
		discard;
	}
	vec3 bh_dir = bh / D;

	vec3 ray = normalize(view_pos_from_depth(SCREEN_UV, 1.0, INV_PROJECTION_MATRIX));
	float cos_t = dot(ray, bh_dir);
	float rs = schwarzschild_radius;
	float disk_reach = disk_enabled ? max(disk_outer_radius, disk_inner_radius + 0.5) * rs * 1.6 : 0.0;
	// Inside the disk's reach we always trace (the camera may be close or even inside the disk).
	bool near_hole = D < disk_reach;
	if (cos_t <= 0.0 && !near_hole) {
		discard; // Looking away from the hole.
	}
	float theta = acos(clamp(cos_t, -1.0, 1.0));
	float b = cos_t > 0.0 ? D * sin(theta) : D; // Impact parameter (closest approach).

	float b_crit = B_CRIT_FACTOR * rs;
	float b_max = influence_radius * b_crit;
	if (b > max(b_max, disk_reach) && !near_hole) {
		discard;
	}

	// Whatever this pixel hits before reaching the hole is in front of it: leave it alone.
	float t_closest = D * max(cos_t, 0.0);
	float pixel_dist = surface_distance(SCREEN_UV, INV_PROJECTION_MATRIX);
	if (pixel_dist < t_closest - b_crit * 0.5) {
		discard;
	}

	// ---- Background: shadow or lensed scene ----
	vec3 bg;
	if (draw_shadow && b <= b_crit && cos_t > 0.0) {
		bg = shadow_color.rgb;
	} else if (b > b_max || cos_t <= 0.0) {
		bg = textureLod(screen_tex, SCREEN_UV, 0.0).rgb;
	} else {
		float x = b_crit / max(b, b_crit);
		float alpha = (2.0 * rs / max(b, 1e-4)) * (1.0 + 1.5 * x * x * x * x);
		alpha *= lens_strength;
		alpha *= 1.0 - smoothstep(0.55 * b_max, b_max, b);

		vec3 perp = ray - bh_dir * cos_t;
		float perp_len = length(perp);
		perp = perp_len > 1e-6 ? perp / perp_len : vec3(0.0, 1.0, 0.0);

		vec3 src = bend_ray(bh_dir, perp, theta, alpha);
		vec3 suv = project_dir(src, PROJECTION_MATRIX);
		if (suv.z > 0.0) {
			float ds = surface_distance(clamp(suv.xy, 0.0, 1.0), INV_PROJECTION_MATRIX);
			float ratio = clamp((ds - D) / max(ds, 1e-4), 0.0, 1.0);
			if (ratio < 0.999) {
				src = bend_ray(bh_dir, perp, theta, alpha * ratio);
				suv = project_dir(src, PROJECTION_MATRIX);
			}
		}
		if (suv.z > 0.0) {
			vec2 c = clamp(suv.xy, vec2(0.001), vec2(0.999));
			bg = textureLod(screen_tex, c, 0.0).rgb;
			bg *= 1.0 - smoothstep(0.0, 0.25, length(suv.xy - c)) * 0.6;
		} else {
			bg = textureLod(screen_tex, SCREEN_UV, 0.0).rgb * 0.2;
		}
		float ring = (b - b_crit) / (photon_ring_width * b_crit);
		bg += photon_ring_color.rgb * photon_ring_intensity * exp(-ring * ring);
	}

	// ---- Accretion disk, composited over the background ----
	vec4 disk = vec4(0.0);
	if (disk_enabled && (b < disk_reach || near_hole)) {
		disk = march_disk(-bh / rs, ray);
	}

	ALBEDO = disk.rgb + (1.0 - disk.a) * bg;
	ALPHA = 1.0;
}