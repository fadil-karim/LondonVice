shader_type spatial;
// The soft dark patch under a vehicle. Vertex alpha is how dark it is.
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = COLOR.a * COLOR.a * (3.0 - 2.0 * COLOR.a);
}
