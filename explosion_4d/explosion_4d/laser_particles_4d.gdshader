// Laser bolts for godot-4d's Cross-section renderer.
//
// The mesh is a field of tiny needles (a tetrahedron stretched along a segment), each parked at its
// own point of a lattice. The lattice point is only the particle's identity: the shader hashes it
// for random numbers, then flies the needle out from the emitter along a random 4D direction.
// Bolts that leave the visible slice (the camera's W = 0) vanish, and flash back in if they cross it.
// The slicing code follows godot-4d's tetra_cross_section_shader.glsl (Unlicense).
shader_type spatial;
render_mode skip_vertex_transform, unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;

// Set by godot-4d for every MeshInstance4D.
instance uniform vec4 modelview_origin;
instance uniform vec4 modelview_basis_x;
instance uniform vec4 modelview_basis_y;
instance uniform vec4 modelview_basis_z;
instance uniform vec4 modelview_basis_w;

// Must match the mesh built in laser_particles_4d.gd.
const float LATTICE = 0.14;
const float NEEDLE_HALF_LENGTH = 0.05;
const float NEEDLE_HALF_WIDTH = 0.02;

// Everything below is in mesh units, where the whole effect fits in a ball of radius 1.
uniform float age = 0.0;
uniform float lifetime = 1.0;
uniform float burst_spread = 0.0; // 0 = everything at once, 1 = spread over a full lifetime.
uniform bool repeat = false;
uniform float start_radius = 0.0;
uniform float travel = 0.8;
uniform float speed_random : hint_range(0.0, 1.0) = 0.4;
uniform float bolt_length = 0.1;
uniform float bolt_width = 0.004;
uniform float w_width = 0.03;
uniform float w_spread : hint_range(0.0, 1.0) = 0.25;
uniform float seed = 0.0;
uniform float glow = 2.5;
uniform vec4 color_head : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 color_tail : source_color = vec4(1.0, 0.1, 0.15, 1.0);
uniform float color_variation : hint_range(0.0, 1.0) = 0.0;

varying float v_along;
varying float v_fade;
varying vec3 v_head;
varying vec3 v_tail;

const int EDGES[] = {0, 1, 0, 2, 0, 3, 1, 2, 1, 3, 2, 3};
// 16 above/below cases, up to two triangles (six edge indices) each.
const int LOOKUP[] = {
	-1, -1, -1, -1, -1, -1,  0, 1, 2, -1, -1, -1,  0, 4, 3, -1, -1, -1,  2, 4, 1, 3, 1, 4,
	1, 3, 5, -1, -1, -1,     0, 3, 2, 5, 2, 3,     1, 0, 5, 4, 5, 0,     2, 4, 5, -1, -1, -1,
	2, 5, 4, -1, -1, -1,     1, 5, 0, 4, 0, 5,     0, 2, 3, 3, 2, 5,     1, 5, 3, -1, -1, -1,
	2, 1, 4, 4, 1, 3,        0, 3, 4, -1, -1, -1,  0, 2, 1, -1, -1, -1,  -1, -1, -1, -1, -1, -1
};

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

// Where one vertex of a needle ends up. `along` runs from 0 at the tail to 1 at the head.
// Returns false when the bolt is not alive. All four vertices of a needle agree on that.
bool place(vec4 local, out vec4 position, out float along, out float fade, out vec3 head, out vec3 tail) {
	ivec4 cell = ivec4(floor(local / LATTICE + 0.5));
	vec4 offset = local - vec4(cell) * LATTICE;

	vec4 r = random4(cell, 1u, 0u);
	float delay = r.x * burst_spread * lifetime;
	float t = age - delay;
	float cycle = 0.0;
	if (repeat) {
		cycle = floor(t / lifetime);
		t -= cycle * lifetime;
	}
	float progress = t / lifetime;
	if (t < 0.0 || progress >= 1.0) {
		return false;
	}

	vec4 s = random4(cell, 2u, uint(max(cycle, 0.0)) + uint(seed * 100.0));
	vec4 s2 = random4(cell, 3u, uint(max(cycle, 0.0)) + uint(seed * 100.0));
	vec4 direction = s + s2 + random4(cell, 4u, uint(max(cycle, 0.0)) + uint(seed * 100.0)) - 1.5;
	direction.w *= w_spread;
	direction = normalize(direction);

	// A frame for the bolt: forward is `direction`, one side is as close to W as it can be, so the
	// bolt can be given a different thickness in W than in the other directions.
	vec4 f1 = vec4(0.0, 0.0, 0.0, 1.0);
	f1 -= dot(f1, direction) * direction;
	f1 = length(f1) < 0.001 ? vec4(0.0, 1.0, 0.0, 0.0) - direction.y * direction : f1;
	f1 = normalize(f1);
	vec4 axis = vec4(1.0, 0.0, 0.0, 0.0);
	vec4 a = abs(direction);
	if (a.y < a.x && a.y < a.z) { axis = vec4(0.0, 1.0, 0.0, 0.0); }
	if (a.z < a.x && a.z < a.y) { axis = vec4(0.0, 0.0, 1.0, 0.0); }
	vec4 f2 = axis - dot(axis, direction) * direction - dot(axis, f1) * f1;
	f2 = normalize(f2);
	vec4 f3 = normalize(cross4(direction, f1, f2));

	float speed = 1.0 - speed_random * s2.w;
	float distance_travelled = start_radius + travel * progress * speed;
	along = clamp(offset.x / NEEDLE_HALF_LENGTH * 0.5 + 0.5, 0.0, 1.0);
	vec3 side = offset.yzw / NEEDLE_HALF_WIDTH;
	position = direction * (distance_travelled + (along - 1.0) * bolt_length)
			+ f2 * side.x * bolt_width + f3 * side.y * bolt_width + f1 * side.z * w_width;

	// Fade in quickly, hold, then fade out over the last part of the flight.
	fade = smoothstep(0.0, 0.06, progress) * (1.0 - smoothstep(0.65, 1.0, progress));

	// Each bolt can lean towards a different hue.
	vec3 shift = (s.xyz - 0.5) * color_variation;
	head = clamp(color_head.rgb + shift * 0.5, 0.0, 4.0);
	tail = clamp(color_tail.rgb + shift, 0.0, 4.0);
	return true;
}

void vertex() {
	mat4 basis = mat4(modelview_basis_x, modelview_basis_y, modelview_basis_z, modelview_basis_w);
	vec4 local[] = {CUSTOM0, CUSTOM1, CUSTOM2, CUSTOM3};
	vec4 view[4];
	float along[4];
	float fade;
	vec3 head;
	vec3 tail;
	bool alive = true;
	for (int i = 0; i < 4; i++) {
		vec4 position;
		float f;
		vec3 h;
		vec3 tl;
		float al;
		alive = place(local[i], position, al, f, h, tl) && alive;
		along[i] = al;
		view[i] = basis * position + modelview_origin;
		fade = f;
		head = h;
		tail = tl;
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
		v_along = mix(along[a], along[b], t);
		v_fade = fade;
		v_head = head;
		v_tail = tail;
	}
}

void fragment() {
	// A hot white core at the front, trailing off into the tail colour and then nothing.
	float front = smoothstep(0.55, 1.0, v_along);
	vec3 color = mix(v_tail, v_head, front);
	float body = pow(v_along, 1.4);
	ALBEDO = color * glow;
	ALPHA = clamp(body * v_fade, 0.0, 1.0);
}
