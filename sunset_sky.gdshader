// Physically based sunset sky for godot-4d (WorldEnvironment4D).
// Single scattering through a spherical atmosphere: Rayleigh + Mie + ozone absorption.
// Distances are in kilometres. The sun is the first DirectionalLight4D; its direction and
// disk size are supplied by the renderer, so the sun fades out when it leaves the 3D slice.
shader_type sky;
render_mode use_debanding;

// Supplied by godot-4d immediately before rendering.
uniform vec4 world_up_direction_4d = vec4(0.0, 1.0, 0.0, 0.0);
uniform vec4 light0_direction_4d = vec4(0.0, 0.0, 1.0, 0.0);
uniform vec4 light0_color : source_color = vec4(1.0);
uniform float light0_energy = 1.0;
uniform float light0_angular_radius_radians = 0.0;
uniform bool light0_enabled = false;
uniform float energy_multiplier = 1.0;

uniform float sun_intensity = 20.0;
uniform float disk_brightness = 1.0;
uniform float haze = 1.0;
uniform float ozone = 1.0;
uniform float camera_height_m = 50.0;
uniform vec4 ground_color : source_color = vec4(0.12, 0.09, 0.07, 1.0);

const int PRIMARY_STEPS = 20;
const int LIGHT_STEPS = 6;
const float PLANET_RADIUS = 6360.0;
const float ATMOSPHERE_RADIUS = 6420.0;
const vec3 RAYLEIGH = vec3(5.8e-3, 13.5e-3, 33.1e-3);
const float MIE = 21e-3;
const float MIE_EXTINCTION = 21e-3 / 0.9;
const vec3 OZONE_ABSORPTION = vec3(0.65e-3, 1.881e-3, 0.085e-3);
const float RAYLEIGH_HEIGHT = 8.0;
const float MIE_HEIGHT = 1.2;
const float MIE_ANISOTROPY = 0.76;

vec3 layer_density(float h) {
	return vec3(
			exp(-h / RAYLEIGH_HEIGHT),
			exp(-h / MIE_HEIGHT) * haze,
			max(0.0, 1.0 - abs(h - 25.0) / 15.0) * ozone);
}

void sky() {
	vec4 eye = vec4(EYEDIR, 0.0);
	vec4 up = normalize(world_up_direction_4d);
	vec4 sun = light0_enabled ? normalize(light0_direction_4d) : -up;
	float mu = clamp(dot(eye, up), -1.0, 1.0);
	float cs = clamp(dot(eye, sun), -1.0, 1.0);
	float za = clamp(dot(up, sun), -1.0, 1.0);

	highp float r0 = PLANET_RADIUS + camera_height_m * 0.001;
	highp float b = r0 * mu;
	highp float disc_ground = b * b - (r0 - PLANET_RADIUS) * (r0 + PLANET_RADIUS);
	bool hit_ground = disc_ground > 0.0 && (-b - sqrt(max(disc_ground, 0.0))) > 0.0;
	highp float disc_atmosphere = b * b - (r0 - ATMOSPHERE_RADIUS) * (r0 + ATMOSPHERE_RADIUS);
	highp float t_max = hit_ground ? (-b - sqrt(max(disc_ground, 0.0))) : (-b + sqrt(max(disc_atmosphere, 0.0)));
	float dt = t_max / float(PRIMARY_STEPS);

	float phase_rayleigh = 3.0 / (16.0 * PI) * (1.0 + cs * cs);
	float g2 = MIE_ANISOTROPY * MIE_ANISOTROPY;
	float phase_mie = 3.0 / (8.0 * PI) * ((1.0 - g2) * (1.0 + cs * cs)) / ((2.0 + g2) * pow(1.0 + g2 - 2.0 * MIE_ANISOTROPY * cs, 1.5));

	vec3 optical_depth = vec3(0.0); // rayleigh, mie, ozone along the view ray
	vec3 sum_rayleigh = vec3(0.0);
	vec3 sum_mie = vec3(0.0);

	for (int i = 0; i < PRIMARY_STEPS; i++) {
		highp float t = (float(i) + 0.5) * dt;
		highp float pos_up = r0 + t * mu;
		highp float r = sqrt(pos_up * pos_up + t * t * (1.0 - mu * mu));
		vec3 d = layer_density(r - PLANET_RADIUS);
		optical_depth += d * dt;

		// Light ray from this sample toward the sun.
		highp float mus = (pos_up * za + t * (cs - mu * za)) / r;
		highp float bs = r * mus;
		highp float disc_sun_ground = bs * bs - (r - PLANET_RADIUS) * (r + PLANET_RADIUS);
		bool in_shadow = disc_sun_ground > 0.0 && (-bs - sqrt(max(disc_sun_ground, 0.0))) > 0.0;
		if (in_shadow) {
			continue;
		}
		highp float light_length = -bs + sqrt(max(bs * bs - (r - ATMOSPHERE_RADIUS) * (r + ATMOSPHERE_RADIUS), 0.0));
		float light_dt = light_length / float(LIGHT_STEPS);
		vec3 light_depth = vec3(0.0);
		for (int j = 0; j < LIGHT_STEPS; j++) {
			highp float tl = (float(j) + 0.5) * light_dt;
			highp float rl = sqrt(r * r + tl * tl + 2.0 * r * tl * mus);
			light_depth += layer_density(rl - PLANET_RADIUS) * light_dt;
		}
		vec3 total = optical_depth + light_depth;
		vec3 attenuation = exp(-(RAYLEIGH * total.x + MIE_EXTINCTION * total.y + OZONE_ABSORPTION * total.z));
		sum_rayleigh += attenuation * (d.x * dt);
		sum_mie += attenuation * (d.y * dt);
	}

	vec3 color = sun_intensity * (sum_rayleigh * RAYLEIGH * phase_rayleigh + sum_mie * MIE * phase_mie);
	vec3 transmittance = exp(-(RAYLEIGH * optical_depth.x + MIE_EXTINCTION * optical_depth.y + OZONE_ABSORPTION * optical_depth.z));

	if (light0_enabled && !hit_ground) {
		float radius = max(light0_angular_radius_radians, 0.001);
		float disk = smoothstep(cos(radius), cos(radius * 0.5), cs);
		color += sun_intensity * disk_brightness * disk * transmittance;
	}
	if (hit_ground) {
		color += ground_color.rgb * sun_intensity * 0.02 * (max(za, 0.0) * 0.6 + 0.15) * transmittance;
	}
	COLOR = color * energy_multiplier;
}
