// Buildings as the corner map shows them: each a flat block, the tall ones a shade
// darker. The mesh is the world's own; UV2.y is the height of the building.
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;

uniform vec3 block = vec3(0.842, 0.815, 0.762);
uniform vec3 block_tall = vec3(0.790, 0.760, 0.705);
uniform float tall_from = 45.0;

varying flat float height;

void vertex() {
	height = UV2.y;
}

void fragment() {
	vec3 c = height > tall_from ? block_tall : block;
	ALBEDO = mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}
