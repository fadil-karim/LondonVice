// The ground of a tile too far off to be drawn in full: the 8 m grid of heights with a
// small picture of the ground laid over it (4 m a pixel, made by tools/map/tile.py).
shader_type spatial;

global uniform float wetness;
global uniform float night;

uniform sampler2D picture : source_color, filter_linear_mipmap, repeat_disable;

void fragment() {
	vec3 col = texture(picture, UV).rgb;
	float wet = clamp(wetness, 0.0, 1.0);
	col *= mix(1.0, 0.62, wet);
	ALBEDO = col;
	// the same even wash after dark as the ground near by gets
	EMISSION = col * vec3(1.0, 0.76, 0.50) * night * 0.30;
	ROUGHNESS = mix(0.92, 0.55, wet);
	SPECULAR = 0.4;
	METALLIC = 0.0;
}
