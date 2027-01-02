// Finishes the corner map's picture: a thin line along the edge of every street, where
// street meets anything that is not street, as a printed atlas has.
shader_type canvas_item;

uniform vec3 street = vec3(1.0, 0.995, 0.985);
uniform vec3 walk = vec3(0.975, 0.965, 0.945);
uniform vec3 casing = vec3(0.560, 0.540, 0.505);
// one pixel of the screen, measured across the picture
uniform vec2 pixel = vec2(0.003, 0.003);

// 1 where the picture shows a street or a paved way, 0 where it shows anything else
float way(vec3 c) {
	return step(min(distance(c, street), distance(c, walk)), 0.03);
}

void fragment() {
	vec3 c = texture(TEXTURE, UV).rgb;
	float here = way(c);
	float near = max(
			max(way(texture(TEXTURE, UV + vec2(pixel.x, 0.0)).rgb), way(texture(TEXTURE, UV - vec2(pixel.x, 0.0)).rgb)),
			max(way(texture(TEXTURE, UV + vec2(0.0, pixel.y)).rgb), way(texture(TEXTURE, UV - vec2(0.0, pixel.y)).rgb)));
	COLOR = vec4(mix(c, casing, (1.0 - here) * near * 0.9), 1.0);
}
