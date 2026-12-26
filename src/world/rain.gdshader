shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;
// A streak of rain: a thin pale sliver, soft at both ends.

void fragment() {
	float along = 1.0 - abs(UV.y * 2.0 - 1.0);
	ALBEDO = vec3(0.80, 0.84, 0.88);
	ALPHA = 0.20 * smoothstep(0.0, 0.5, along);
}
