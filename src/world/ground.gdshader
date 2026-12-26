// Ground: asphalt, paving, kerb, pavement, plaza and grass in one material.
// UV.x carries the surface kind, COLOR the base colour (sRGB). No textures.
shader_type spatial;

global uniform float wetness;
global uniform float night;

varying vec3 world_pos;
varying float kind;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	kind = UV.x;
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
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// Dark joint lines of a slab grid, `size` metres per slab, every other row shifted.
float joints(vec2 p, vec2 size, float width, float px) {
	vec2 q = p / size;
	q.x += step(1.0, mod(floor(q.y), 2.0)) * 0.5;
	vec2 f = abs(fract(q) - 0.5) * size;            // distance to slab centre, metres
	vec2 d = size * 0.5 - f;                         // distance to the nearest joint, metres
	float w = width + px;
	float line = 1.0 - smoothstep(width * 0.5, w, min(d.x, d.y));
	return line * clamp(1.0 - px / (min(size.x, size.y) * 0.35), 0.0, 1.0);
}

void fragment() {
	vec3 base = pow(COLOR.rgb, vec3(2.2));
	vec2 p = world_pos.xz;
	float px = max(length(dFdx(p)), length(dFdy(p)));   // metres covered by one pixel
	float near = clamp(1.0 - px * 6.0, 0.0, 1.0);       // fine grain only close up
	float patch = vnoise(p * 0.21);
	float grain = vnoise(p * 9.0);
	vec3 col = base;
	float rough = 0.9;
	float soak = 1.0;                                   // how much rain darkens and glosses it
	if (kind < 0.5) {
		// asphalt: worn patches, fine aggregate up close
		col *= 0.86 + 0.26 * patch;
		col *= 1.0 + (grain - 0.5) * 0.22 * near;
		rough = 0.93;
	} else if (kind < 1.5) {
		// pedestrianised street: small setts
		col *= 0.92 + 0.14 * patch;
		col *= 1.0 - 0.30 * joints(p, vec2(0.40, 0.20), 0.012, px);
		rough = 0.88;
	} else if (kind < 2.5) {
		// kerb stone
		col *= 0.95 + 0.10 * grain * near;
		rough = 0.82;
	} else if (kind < 3.5) {
		// pavement flags
		col *= 0.93 + 0.12 * patch;
		col *= 1.0 - 0.28 * joints(p, vec2(0.90, 0.60), 0.012, px);
		rough = 0.9;
	} else if (kind < 4.5) {
		// plaza paving
		col *= 0.94 + 0.10 * patch;
		col *= 1.0 - 0.24 * joints(p, vec2(0.60, 0.60), 0.012, px);
		rough = 0.86;
	} else {
		// grass
		col *= 0.80 + 0.36 * patch;
		col *= 1.0 + (grain - 0.5) * 0.35 * near;
		rough = 0.97;
		soak = 0.25;
	}
	float wet = clamp(wetness, 0.0, 1.0) * soak;
	float puddle = smoothstep(0.52, 0.78, vnoise(p * 0.16 + 31.7)) * wet * step(kind, 1.5);
	col *= mix(1.0, 0.58, wet);
	rough = mix(rough, mix(0.34, 0.06, puddle), wet);
	ALBEDO = col;
	// street lamps are not modelled yet: after dark the ground gets an even warm wash
	EMISSION = col * vec3(1.0, 0.76, 0.50) * night * 0.30;
	ROUGHNESS = rough;
	SPECULAR = mix(0.4, 0.6, wet);
	METALLIC = 0.0;
}
