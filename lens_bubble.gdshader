shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float lens_strength : hint_range(0.0, 0.25) = 0.05;
uniform float radius : hint_range(0.05, 1.0) = 0.35;

void fragment() {
	// UV from 0..1 across the quad/sphere surface
	vec2 centered = UV * 2.0 - 1.0;
	float dist = length(centered);
	if (dist > radius) {
		discard;
	}

	float falloff = 1.0 - smoothstep(0.0, radius, dist);
	vec2 dir = dist > 0.0001 ? centered / dist : vec2(0.0);
	vec2 warped_uv = clamp(SCREEN_UV - dir * lens_strength * falloff, vec2(0.001), vec2(0.999));

	ALBEDO = texture(screen_tex, warped_uv).rgb;
}