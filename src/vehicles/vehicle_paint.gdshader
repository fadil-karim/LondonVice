shader_type spatial;
// One shader for every vehicle. A vertex's colour is its base colour and the colour's
// alpha says what it is made of; see the KIND_ values in body_kit.gd. Each vehicle sets
// its own paint and lamp levels, so hundreds of them share one material.
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

instance uniform vec3 paint : source_color = vec3(0.45, 0.47, 0.5);
instance uniform vec3 paint_two : source_color = vec3(0.9, 0.9, 0.9);
// Headlights, tail and brake lights, left indicator, right indicator; each 0 to 1.
instance uniform vec4 lamps = vec4(0.0);
// x: reversing light, y: roof beacon.
instance uniform vec2 extra_lamps = vec2(0.0);

global uniform float wetness;
global uniform float night;

void fragment() {
	int kind = int(round(COLOR.a * 20.0));
	vec3 base = COLOR.rgb;
	float rough = 0.6;
	float metal = 0.0;
	float spec = 0.5;
	vec3 glow = vec3(0.0);
	if (kind >= 20) {
		base = paint;
		rough = 0.30;
		metal = 0.30;
	} else if (kind == 19) {
		// Where markings were peeled off: the same paint, a shade fresher and duller.
		base = paint * 1.10 + vec3(0.010);
		rough = 0.46;
		metal = 0.25;
	} else if (kind == 18) {
		rough = 0.09;
		spec = 0.45;
	} else if (kind == 17) {
		base = paint_two;
		rough = 0.34;
		metal = 0.1;
	} else if (kind == 16) {
		rough = 0.82;
	} else if (kind == 14) {
		rough = 0.34;
		metal = 0.85;
	} else if (kind == 12) {
		rough = 0.45;
	} else if (kind == 10) {
		rough = 0.15;
		glow = vec3(1.0, 0.97, 0.90) * lamps.x * 3.0;
	} else if (kind == 8) {
		rough = 0.2;
		glow = vec3(1.0, 0.004, 0.0) * lamps.y * 0.6;
	} else if (kind == 6) {
		rough = 0.2;
		glow = vec3(1.0, 0.36, 0.01) * lamps.z * 2.0;
	} else if (kind == 4) {
		rough = 0.2;
		glow = vec3(1.0, 0.36, 0.01) * lamps.w * 2.0;
	} else if (kind == 2) {
		rough = 0.2;
		glow = vec3(1.0) * extra_lamps.x * 2.2;
	} else if (kind == 1) {
		rough = 0.2;
		glow = vec3(0.03, 0.18, 1.0) * extra_lamps.y * 5.0;
	}
	// Rain puts a film of water on everything.
	rough = mix(rough, rough * 0.55, wetness * 0.8);
	ALBEDO = base;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = spec;
	// Street lamps are not modelled yet: after dark the bodywork gets a warm wash from
	// above, strongest on the faces that look at the sky, so its shape still reads.
	vec3 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	float from_above = clamp(dot(normalize(NORMAL), up) * 0.6 + 0.4, 0.0, 1.0);
	EMISSION = glow + base * vec3(1.0, 0.76, 0.50) * night * 0.34 * from_above;
}
