shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, world_vertex_coords, specular_schlick_ggx;

// Rain water standing on the flat triangles GSSnowCover picked. depth is how much water there is, 0..1.
// Where it stands is the noise of gs-sim's puddle.rs, so what is seen is what slows and splashes: change both together.

uniform float depth = 0.0;
uniform sampler2D heights : filter_nearest, repeat_disable;
uniform vec2 corner;
uniform float cell = 0.5;
uniform float clearance = 0.4;
// Rain rings up close. 0 leaves still water.
uniform float detail = 1.0;

varying vec3 spot;
varying vec3 facing;

void vertex() {
	spot = VERTEX;
	facing = NORMAL;
	VERTEX.y += 0.006;
	VERTEX += (CAMERA_POSITION_WORLD - VERTEX) * 0.0008;
}

float lot(ivec2 at) {
	uint h = uint(at.x) * 374761393u + uint(at.y) * 668265263u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	h ^= h >> 16u;
	return float(h >> 8u) / 16777215.0;
}

float value_noise(vec2 p) {
	ivec2 low = ivec2(floor(p));
	vec2 f = p - floor(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(lot(low), lot(low + ivec2(1, 0)), f.x),
		mix(lot(low + ivec2(0, 1)), lot(low + ivec2(1, 1)), f.x), f.y);
}

float open_at(ivec2 at, ivec2 size) {
	return step(texelFetch(heights, clamp(at, ivec2(0), size - 1), 0).r - clearance, spot.y);
}

// The slope one falling drop's ring gives this spot.
vec2 ring(vec2 p, int layer) {
	ivec2 at = ivec2(floor(p)) + ivec2(layer * 57, layer * 113);
	float seed = lot(at);
	vec2 from = fract(p) - (vec2(seed, lot(at.yx)) * 0.5 + 0.25);
	float age = fract(TIME * 1.7 + seed * 7.0);
	float off = length(from) - age * 0.3;
	float wave = sin(off * 70.0) * (1.0 - smoothstep(0.0, 0.07, abs(off))) * (1.0 - age);
	return from / max(length(from), 0.001) * wave;
}

void fragment() {
	ivec2 size = textureSize(heights, 0);
	float open = open_at(ivec2(floor((spot.xz - corner) / cell)), size);
	vec3 up = normalize(facing);
	float flat_enough = smoothstep(0.93, 0.99, up.y);
	float water = 0.7 * value_noise(spot.xz / 3.5) + 0.3 * value_noise(spot.xz / 1.3 + vec2(17.0, 31.0));
	float edge = mix(0.78, 0.55, depth);
	float pool = smoothstep(edge - 0.015, edge + 0.015, water);
	// Soaked ground around the standing water.
	float damp = smoothstep(edge - 0.09, edge, water);
	ALPHA = (damp * 0.3 + pool * 0.38) * open * flat_enough * step(0.05, depth);
	vec3 bent = up;
	if (detail > 0.0 && pool > 0.0) {
		float near = 1.0 - smoothstep(10.0, 25.0, distance(spot, CAMERA_POSITION_WORLD));
		if (near > 0.0) {
			vec2 slope = ring(spot.xz * 2.6, 0) + ring(spot.xz * 3.7 + 0.5, 1);
			bent = normalize(bent + vec3(slope.x, 0.0, slope.y) * 0.35 * near * detail * pool);
		}
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(bent, 0.0)).xyz);
	ALBEDO = vec3(0.045, 0.052, 0.06);
	ROUGHNESS = mix(0.5, 0.03, pool);
	SPECULAR = mix(0.3, 0.6, pool);
}
