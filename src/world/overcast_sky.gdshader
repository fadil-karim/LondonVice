shader_type sky;
// A flat grey London sky: a pale band at the horizon, darker overhead, with soft
// unevenness in the cloud and a brighter patch where the sun is behind it. No textures.
// It has no moving parts, so the lighting it gives the city is worked out only when the
// hour changes.

uniform vec3 zenith : source_color = vec3(0.43, 0.46, 0.50);
uniform vec3 horizon : source_color = vec3(0.72, 0.74, 0.76);
uniform vec3 ground : source_color = vec3(0.56, 0.58, 0.60);
uniform vec3 sun_dir = vec3(0.3, 0.6, 0.5);
uniform float brightness = 1.0;
uniform float sun_glow = 0.35;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
	float total = 0.0;
	float gain = 0.5;
	for (int i = 0; i < 4; i++) {
		total += noise(p) * gain;
		p = p * 2.03 + vec2(17.0, 9.0);
		gain *= 0.5;
	}
	return total;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float up = dir.y;
	vec3 colour = mix(horizon, zenith, pow(clamp(up, 0.0, 1.0), 0.5));
	if (up > 0.0) {
		// Cloud seen from below: stretch it out towards the horizon.
		vec2 p = dir.xz / (up + 0.18) * 0.9;
		float cloud = fbm(p) + 0.5 * fbm(p * 3.1);
		colour *= 0.90 + 0.22 * cloud;
		float towards_sun = max(dot(dir, normalize(sun_dir)), 0.0);
		colour += vec3(1.0, 0.96, 0.88) * sun_glow * pow(towards_sun, 5.0) * 0.5;
	}
	colour = mix(colour, ground, smoothstep(0.0, -0.06, up));
	COLOR = colour * brightness;
}
