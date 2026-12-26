// Road paint: white and yellow lines, crossings and arrows. COLOR is the paint colour (sRGB).
shader_type spatial;

global uniform float wetness;
global uniform float night;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// The paint lies 2 cm above the road. Far away that is too little for the depth buffer at a
	// grazing angle, so it rises a little with distance (3 cm at 100 m): no shimmer, no visible shift.
	VERTEX.y += min(distance(world_pos, CAMERA_POSITION_WORLD) * 0.0003, 0.15);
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

void fragment() {
	vec3 col = pow(COLOR.rgb, vec3(2.2));
	// worn paint: thinner in patches
	float wear = vnoise(world_pos.xz * 0.9) * 0.6 + vnoise(world_pos.xz * 6.0) * 0.4;
	col *= 0.78 + 0.22 * smoothstep(0.25, 0.7, wear);
	float wet = clamp(wetness, 0.0, 1.0);
	col *= mix(1.0, 0.72, wet);
	ALBEDO = col;
	EMISSION = col * vec3(1.0, 0.76, 0.50) * night * 0.30;
	ROUGHNESS = mix(0.8, 0.3, wet);
	SPECULAR = 0.4;
}
