shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, world_vertex_coords, specular_schlick_ggx;

// Snow lying on the up-facing triangles GSSnowCover picked, drawn over a map's own materials.
// Per pixel it asks the height field what covers this spot, so snow stops at a roof's edge and not at a triangle's.

uniform float depth = 0.0;
uniform sampler2D heights : filter_nearest, repeat_disable;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform vec2 corner;
uniform float cell = 0.5;
uniform float clearance = 0.4;
uniform float up_min = 0.5;
uniform vec3 shade_tint : source_color = vec3(0.84, 0.88, 0.94);
uniform vec3 light_tint : source_color = vec3(0.95, 0.97, 1.0);

varying vec3 spot;
varying vec3 facing;

void vertex() {
	spot = VERTEX;
	facing = NORMAL;
	VERTEX.y += 0.01 + 0.04 * depth;
	// Far away the lift is less than a step of the depth buffer: come a little closer to the eye as well.
	VERTEX += (CAMERA_POSITION_WORLD - VERTEX) * 0.0008;
}

float open_at(ivec2 at, ivec2 size) {
	return step(texelFetch(heights, clamp(at, ivec2(0), size - 1), 0).r - clearance, spot.y);
}

float openness(vec2 jitter) {
	ivec2 size = textureSize(heights, 0);
	vec2 at = (spot.xz - corner) / cell - 0.5 + jitter;
	ivec2 low = ivec2(floor(at));
	vec2 f = at - floor(at);
	return mix(
		mix(open_at(low, size), open_at(low + ivec2(1, 0), size), f.x),
		mix(open_at(low + ivec2(0, 1), size), open_at(low + ivec2(1, 1), size), f.x), f.y);
}

void fragment() {
	float broad = texture(grain, spot.xz * 0.0031).r;
	float middle = texture(grain, spot.xz * 0.013 + 0.37).r;
	float fine = texture(grain, spot.xz * 0.071 + 0.71).r;
	float patchy = clamp((broad * 0.5 + middle * 0.32 + fine * 0.18 - 0.5) * 1.9 + 0.5, 0.0, 1.0);
	vec3 up = normalize(facing);
	float slope = smoothstep(up_min, up_min + 0.3, up.y);
	float open = openness(vec2(middle, fine) - 0.5);
	float lies = depth * 1.35 * slope * smoothstep(0.15, 0.75, open);
	ALPHA = smoothstep(patchy * 0.8, patchy * 0.8 + 0.3, lies) * step(0.001, depth);
	vec3 bent = normalize(mix(up, vec3(0.0, 1.0, 0.0), 0.5) + vec3(middle - 0.5, 0.0, broad - 0.5) * 0.35);
	NORMAL = normalize((VIEW_MATRIX * vec4(bent, 0.0)).xyz);
	ALBEDO = mix(shade_tint, light_tint, clamp(patchy * 0.7 + fine * 0.4, 0.0, 1.0));
	ROUGHNESS = 0.9;
	SPECULAR = 0.25;
}
