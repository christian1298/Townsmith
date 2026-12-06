shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Procedural voxel surface detail (docs/94 §31).
//
// The editor and blueprint volume meshes carry one vertex colour per material
// and no useful UVs, so this shader rebuilds detail from world position and
// normal instead of sampling a texture atlas. It is deliberately cheap: three
// triplanar taps (one per axis), each using `fract` cells and one hash. Detail
// only modulates the vertex colour; it never replaces it.

// Multiplied into the vertex colour. Default is neutral; a caller may tint a
// whole surface (hover, selection, construction state) without editing colours.
uniform vec3 tint : source_color = vec3(1.0);
// Cells per metre. 6 gives ~17 cm brick-ish cells on a 10 cm voxel grid.
uniform float detail_scale = 6.0;
// How strongly per-cell grain varies. 0 disables grain, 1 is full contrast.
uniform float grain_strength : hint_range(0.0, 1.0) = 0.16;
// How strongly the soft seam darkens the cell edge. 0 disables mortar lines.
uniform float mortar_strength : hint_range(0.0, 1.0) = 0.14;

varying vec3 world_pos;
varying vec3 world_normal;

// Cheap 2D hash. One multiply-add chain, no trigonometric calls.
float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

// One triplanar tap: a soft rectangular seam plus per-cell grain. Returns a
// multiplier around 1.0 so the material colour stays recognisable.
float cell_detail(vec2 uv) {
	vec2 f = fract(uv);
	vec2 edge = min(f, 1.0 - f);
	float seam = smoothstep(0.015, 0.075, min(edge.x, edge.y));
	float grain = mix(0.9, 1.1, hash21(floor(uv)));
	float base = mix(1.0 - mortar_strength, 1.0, seam);
	return base * mix(1.0, grain, grain_strength);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	// Sharpen the axis weights: a face is mostly one plane, so the projection
	// does not smear across corners. Normalised so the three taps sum to 1.
	vec3 weight = pow(abs(normalize(world_normal)), vec3(4.0));
	weight = max(weight, vec3(0.0001));
	weight /= (weight.x + weight.y + weight.z);

	float detail = cell_detail(world_pos.zy * detail_scale) * weight.x
		+ cell_detail(world_pos.xz * detail_scale) * weight.y
		+ cell_detail(world_pos.xy * detail_scale) * weight.z;

	ALBEDO = COLOR.rgb * tint * detail;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.25;
}
