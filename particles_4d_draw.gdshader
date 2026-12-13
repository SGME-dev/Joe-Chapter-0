// Draws the 4D particles as camera-facing soft discs. The sizes were already cut down to the
// camera's 3D slice by particles_4d_process.gdshader, so this only has to draw billboards.
// The node swaps `blend_add` for `blend_mix` at load time if you pick Mix blending.
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// Optional sprite. Leave empty for a plain soft disc.
uniform sampler2D particle_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform float energy : hint_range(0.0, 20.0) = 1.0;
// 0 = hard edge, 1 = fully soft glow.
uniform float edge_softness : hint_range(0.0, 1.0) = 0.6;

void vertex() {
	// Face the camera but keep the per-particle scale and spin angle (INSTANCE_CUSTOM.x).
	float a = INSTANCE_CUSTOM.x;
	float c = cos(a);
	float s = sin(a);
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	mat4 face_camera = mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	mat4 scale_spin = mat4(
			vec4(c * sx, s * sx, 0.0, 0.0),
			vec4(-s * sy, c * sy, 0.0, 0.0),
			vec4(0.0, 0.0, 1.0, 0.0),
			vec4(0.0, 0.0, 0.0, 1.0));
	MODELVIEW_MATRIX = VIEW_MATRIX * face_camera * scale_spin;
}

void fragment() {
	float d = length(UV * 2.0 - 1.0);
	float shape = 1.0 - smoothstep(1.0 - edge_softness, 1.0, d);
	vec4 tex = texture(particle_texture, UV);
	ALBEDO = COLOR.rgb * tex.rgb * energy;
	ALPHA = COLOR.a * tex.a * shape;
}
