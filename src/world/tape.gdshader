shader_type spatial;
render_mode cull_disabled, shadows_disabled;
// Cordon tape: slanted blue and white stripes. One material, any length.

instance uniform float length_m = 6.0;

void fragment() {
	float along = UV.x * length_m;
	float stripe = step(0.5, fract((along + UV.y * 0.085) / 0.22));
	ALBEDO = mix(vec3(0.86, 0.87, 0.88), vec3(0.04, 0.10, 0.36), stripe);
	ROUGHNESS = 0.55;
}
