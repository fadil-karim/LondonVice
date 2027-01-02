// Water: the river, the docks and canals, lakes and fountains. Dark, smooth and a little
// restless, so that it takes its look from the sky it reflects. No textures.
shader_type spatial;

global uniform float wetness;
global uniform float night;

uniform vec3 tint : source_color = vec3(0.165, 0.250, 0.275);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
			mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

// the height of the ripples at a spot, in no particular unit
float ripples(vec2 p, float t) {
	return vnoise(p * 0.55 + vec2(t * 0.30, t * 0.18)) * 0.6
		+ vnoise(p * 1.7 - vec2(t * 0.42, t * 0.55)) * 0.3
		+ vnoise(p * 4.3 + vec2(t * 0.9, -t * 0.7)) * 0.1;
}

void fragment() {
	vec2 p = world_pos.xz;
	float px = max(length(dFdx(p)), length(dFdy(p)));
	// ripples only where a pixel is small enough to show them; far off the water is flat
	float near = clamp(1.0 - px * 1.5, 0.0, 1.0);
	float h = ripples(p, TIME);
	vec2 slope = vec2(ripples(p + vec2(0.12, 0.0), TIME) - h, ripples(p + vec2(0.0, 0.12), TIME) - h) / 0.12;
	vec3 n = normalize(vec3(-slope.x * 0.10 * near, 1.0, -slope.y * 0.10 * near));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	vec3 col = tint * (0.85 + 0.3 * vnoise(p * 0.05));
	ALBEDO = col;
	EMISSION = col * vec3(1.0, 0.76, 0.50) * night * 0.12;
	ROUGHNESS = mix(0.10, 0.06, clamp(wetness, 0.0, 1.0));
	SPECULAR = 0.6;
	METALLIC = 0.0;
}
