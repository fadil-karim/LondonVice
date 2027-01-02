// The ground as the corner map shows it: flat colour by the kind of surface, as in a
// printed street atlas. The mesh is the world's own (see src/world/ground.gdshader for
// what each point carries); `palette` is the atlas colour of each kind, sRGB.
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;

uniform vec3 palette[16];

varying flat float kind;

void vertex() {
	kind = floor(CUSTOM0.z * 127.0 + 0.5);
}

void fragment() {
	vec3 c = palette[int(clamp(kind, 0.0, 15.0) + 0.5)];
	// sRGB to linear, exactly, so that what comes out is the colour that went in
	ALBEDO = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}
