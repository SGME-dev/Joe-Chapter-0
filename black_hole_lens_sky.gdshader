shader_type sky;

uniform vec3 black_hole_dir = vec3(0.0, 0.0, -1.0);
uniform float schwarzschild_radius = 0.06;
uniform float lensing_strength = 0.03;
uniform vec3 sky_top_color : source_color = vec3(0.02, 0.03, 0.08);
uniform vec3 sky_horizon_color : source_color = vec3(0.08, 0.09, 0.16);
uniform float star_density : hint_range(50.0, 800.0) = 350.0;

float hash31(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 bh_dir = normalize(black_hole_dir);

	vec3 diff = dir - bh_dir;
	float dist = length(diff);

	if (lensing_strength > 0.00001 && dist > 0.0001) {
		float deflection = lensing_strength / (dist * dist + 0.01);
		dir = normalize(dir - normalize(diff) * deflection);
	}

	float horizon_mix = clamp(dir.y * 0.5 + 0.5, 0.0, 1.0);
	vec3 col = mix(sky_horizon_color, sky_top_color, horizon_mix);

	vec3 star_cell = floor(dir * star_density);
	float star_seed = hash31(star_cell);
	if (star_seed > 0.996) {
		float brightness = (star_seed - 0.996) * 260.0;
		col += vec3(brightness);
	}

	if (dist < schwarzschild_radius) {
		col = vec3(0.0);
	}

	COLOR = col;
}