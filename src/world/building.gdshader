// Buildings: walls with generated windows and shopfronts, plus flat roofs. No textures.
//
// Per vertex, written by tools/map/buildings.py:
//   COLOR.rgb  wall (or roof) colour, sRGB
//   COLOR.a    ground-floor style: 0 plain, 0.5 shopfront, 1 glass curtain wall
//   UV         x = metres along the wall (scaled so whole bays fit), y = metres above the pavement
//   UV2        x = bay width in metres, y = building height in metres
//   CUSTOM0    x = ground floor height, y = upper floor height, z = random seed 0..1,
//              w = 0 wall with windows, 1 blank wall, 2 roof, 3 underside
shader_type spatial;

global uniform float wetness;
global uniform float night;

// constant over a building, so not interpolated: interpolation would add
// floating point noise that the hashes below turn into sparkle
varying flat vec4 info;
varying flat vec2 bay_h;
varying vec3 world_pos;

void vertex() {
	info = CUSTOM0;
	bay_h = UV2;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float hash11(float x) {
	return fract(sin(x * 127.1 + 311.7) * 43758.5453);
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

// 1 inside [a, b], 0 outside, edges softened by `aa`.
float band(float x, float a, float b, float aa) {
	return smoothstep(a - aa, a + aa, x) * (1.0 - smoothstep(b - aa, b + aa, x));
}

// An invented shopfront colour from a seed: deep, slightly dusty hues.
vec3 fascia_colour(float seed) {
	float h = hash11(seed * 91.7);
	vec3 a = vec3(0.10, 0.16, 0.14);
	if (h < 0.14) { a = vec3(0.32, 0.07, 0.08); }
	else if (h < 0.28) { a = vec3(0.07, 0.12, 0.25); }
	else if (h < 0.40) { a = vec3(0.05, 0.05, 0.06); }
	else if (h < 0.52) { a = vec3(0.50, 0.46, 0.38); }
	else if (h < 0.62) { a = vec3(0.38, 0.24, 0.06); }
	else if (h < 0.72) { a = vec3(0.08, 0.22, 0.24); }
	else if (h < 0.82) { a = vec3(0.26, 0.10, 0.22); }
	else if (h < 0.91) { a = vec3(0.46, 0.14, 0.05); }
	return a;
}

void fragment() {
	vec3 wall = pow(COLOR.rgb, vec3(2.2));
	float style = COLOR.a;
	float kind = info.w;
	float seed = floor(info.z * 4096.0 + 0.5) / 4096.0;
	vec3 col = wall;
	float rough = 0.9;
	float spec = 0.4;
	vec3 emit = vec3(0.0);
	float wet = clamp(wetness, 0.0, 1.0);

	if (kind > 1.5) {
		// roof or underside: flat felt and gravel with a little mottling
		float m = vnoise(world_pos.xz * 0.35) * 0.6 + vnoise(world_pos.xz * 2.3) * 0.4;
		col = wall * (0.82 + 0.32 * m);
		rough = mix(0.92, 0.35, wet * step(kind, 2.5));
		col *= mix(1.0, 0.7, wet * step(kind, 2.5));
	} else {
		float u = UV.x;
		float h = UV.y;
		float bay = max(bay_h.x, 0.5);
		float top = bay_h.y;
		float gf = info.x;
		float fh = max(info.y, 2.2);
		float px = max(max(abs(dFdx(u)), abs(dFdy(u))), max(abs(dFdx(h)), abs(dFdy(h))));
		float aa = clamp(px, 0.002, 0.5);
		float detail = clamp(1.5 - px * 1.1, 0.0, 1.0);       // fades the pattern out far away

		// weathering: darker near the pavement, faint streaks down the face
		float streak = vnoise(vec2(u * 0.9, h * 0.08) + seed * 17.0);
		col *= (0.90 + 0.14 * streak) * mix(0.86, 1.0, smoothstep(0.0, 5.0, h));

		vec3 glass = vec3(0.035, 0.045, 0.055);
		vec3 frame = mix(vec3(0.75, 0.74, 0.70), vec3(0.06, 0.06, 0.07), step(0.5, hash11(seed * 7.3)));
		float glass_mask = 0.0;
		float frame_mask = 0.0;
		float lit = 0.0;
		float bi = floor(u / bay);
		float bu = fract(u / bay) * bay;                       // metres inside the bay

		if (kind < 0.5) {
			if (h < gf) {
				if (style > 0.75) {
					// curtain wall lobby: glass almost to the ground
					glass_mask = band(bu, 0.08, bay - 0.08, aa) * band(h, 0.25, gf - 0.25, aa);
					lit = step(0.35, hash21(vec2(bi, seed * 53.0)));
				} else if (style > 0.25) {
					// shopfront: stall riser, glazing between pilasters, coloured fascia above
					float pil = 0.28;
					float glazing = band(bu, pil, bay - pil, aa) * band(h, 0.45, gf - 1.05, aa);
					float mullion = band(bu, bay * 0.5 - 0.035, bay * 0.5 + 0.035, aa) * step(3.4, bay);
					glass_mask = glazing * (1.0 - mullion);
					frame_mask = glazing * mullion;
					float fascia = band(h, gf - 1.0, gf - 0.32, aa);
					vec3 fc = fascia_colour(seed + floor(u / (bay * 2.0)) * 0.37);
					col = mix(col, fc, fascia * detail);
					// a thin cornice over the fascia
					col = mix(col, wall * 1.12, band(h, gf - 0.32, gf - 0.20, aa) * detail);
					lit = step(0.2, hash21(vec2(floor(u / (bay * 2.0)), seed * 31.0)));
				} else {
					// plain ground floor: tall windows, the odd door
					float door = step(0.82, hash21(vec2(bi, seed * 11.0)));
					float w0 = mix(bay * 0.24, bay * 0.30, door);
					float sill = mix(1.0, 0.05, door);
					glass_mask = band(bu, w0, bay - w0, aa) * band(h, sill, gf - 0.75, aa);
					col = mix(col, vec3(0.05, 0.07, 0.06) + fascia_colour(seed) * 0.35, glass_mask * door * detail);
					glass_mask *= (1.0 - door);
					lit = step(0.6, hash21(vec2(bi, seed * 13.0)));
				}
			} else if (h < top - 0.9) {
				float fy = (h - gf) / fh;
				float fi = floor(fy);
				float fv = fract(fy) * fh;                       // metres above this floor
				if (style > 0.75) {
					// curtain wall: glass in a metal grid, spandrel band at each floor
					glass_mask = band(bu, 0.06, bay - 0.06, aa) * band(fv, 0.75, fh - 0.12, aa);
					col = mix(col, wall * 0.55, band(fv, 0.0, 0.75, aa) * 0.6 * detail);
				} else {
					float ww = mix(0.22, 0.30, hash11(seed * 3.1)) * bay;   // pier width each side
					float sill = mix(0.75, 1.0, hash11(seed * 5.7));
					float head = fh - mix(0.45, 0.7, hash11(seed * 9.9));
					float win = band(bu, ww, bay - ww, aa) * band(fv, sill, head, aa);
					float inner = band(bu, ww + 0.07, bay - ww - 0.07, aa) * band(fv, sill + 0.07, head - 0.07, aa);
					float bar = band(fv, (sill + head) * 0.5 - 0.03, (sill + head) * 0.5 + 0.03, aa);
					glass_mask = inner * (1.0 - bar);
					frame_mask = win - glass_mask;
					// string course at each floor line
					col = mix(col, wall * 0.84, band(fv, 0.0, 0.07, aa) * 0.7 * detail);
				}
				lit = step(0.66, hash21(vec2(bi + seed * 97.0, fi)));
			} else {
				// parapet and coping
				col = mix(col, wall * 1.10, band(h, top - 0.16, top + 0.2, aa) * detail);
				col = mix(col, wall * 0.80, band(h, top - 0.9, top - 0.82, aa) * detail);
			}
		}
		// far away the pattern melts into an average tone instead of shimmering
		float gshare = mix(0.26, 0.62, step(0.75, style)) * step(kind, 0.5) * step(0.0, h);
		vec3 far_col = mix(col, glass * 2.2, gshare);
		vec3 near_col = mix(col, frame, clamp(frame_mask, 0.0, 1.0));
		near_col = mix(near_col, glass, clamp(glass_mask, 0.0, 1.0));
		col = mix(far_col, near_col, detail);
		float g = mix(gshare, clamp(glass_mask, 0.0, 1.0), detail);
		rough = mix(0.88, 0.07, g);
		spec = mix(0.35, 0.75, g);
		// lit windows after dark
		vec3 warm = mix(vec3(1.0, 0.74, 0.42), vec3(0.75, 0.86, 1.0), step(0.8, hash11(seed * 2.3 + bi)));
		emit = warm * g * lit * night * 0.42;
		// rain darkens the masonry a little and leaves the glass glossy
		col *= mix(1.0, 0.86, wet * (1.0 - g));
		rough = mix(rough, rough * 0.75, wet);
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = 0.0;
	// street lamps are not modelled yet: after dark the lower floors get an even warm wash.
	// How far above the pavement: up a wall, the height of a roof, or just over the street
	// for the underside of a part that bridges it.
	float above = kind > 2.5 ? 4.0 : (kind > 1.5 ? bay_h.y : UV.y);
	float lamp = mix(0.07, 0.30, smoothstep(16.0, 3.0, above));
	EMISSION = emit + col * vec3(1.0, 0.76, 0.50) * night * lamp;
}
