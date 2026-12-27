shader_type spatial;
// Window glass on a modelled vehicle: a dark tint the cabin shows through, turning to a
// mirror of the sky the more edge-on it is seen.
render_mode blend_mix, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec3 tint : source_color = vec3(0.23, 0.27, 0.29);
uniform float opacity : hint_range(0.0, 1.0) = 0.45;

global uniform float wetness;

void fragment() {
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float edge = pow(1.0 - facing, 3.0);
	ALBEDO = tint;
	ROUGHNESS = mix(0.06, 0.03, wetness);
	METALLIC = 0.0;
	SPECULAR = 0.5;
	ALPHA = mix(opacity, 0.94, edge);
}
