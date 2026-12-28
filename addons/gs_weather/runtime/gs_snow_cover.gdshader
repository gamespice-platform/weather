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
uniform vec3 shade_tint : source_color = vec3(0.74, 0.8, 0.9);
uniform vec3 light_tint : source_color = vec3(0.95, 0.97, 1.0);
// Drifts, clumps, crystal grain and glints up close. 0 leaves the flat cover and its fewer samples.
uniform float detail = 1.0;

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

// The slope of the grain at a spot: value noise, one texel a lump.
vec2 lumps(vec2 uv, float base) {
	float step_uv = 1.0 / float(textureSize(grain, 0).x);
	return vec2(
		texture(grain, uv + vec2(step_uv, 0.0)).r - base,
		texture(grain, uv + vec2(0.0, step_uv)).r - base);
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
	float tone = clamp(patchy * 0.7 + fine * 0.4, 0.0, 1.0);
	float glint = 0.0;
	if (detail > 0.0) {
		float far = distance(spot, CAMERA_POSITION_WORLD);
		// About a metre, twenty and two and a half centimetres a lump.
		vec2 drift_uv = spot.xz * vec2(0.011, 0.019) + 0.19;
		vec2 clump_uv = spot.xz * 0.071 + 0.71;
		vec2 grit_uv = spot.xz * 0.61 + 0.43;
		float drift = texture(grain, drift_uv).r;
		float grit = texture(grain, grit_uv).r;
		float near = 1.0 - smoothstep(6.0, 18.0, far);
		vec2 slopes = lumps(drift_uv, drift) * 0.5 + lumps(clump_uv, fine) * 0.35 + lumps(grit_uv, grit) * 0.3 * near;
		bent = normalize(bent - vec3(slopes.x, 0.0, slopes.y) * detail);
		tone = clamp(tone + ((drift - 0.5) * 0.9 + (fine - 0.5) * 0.45 + (grit - 0.5) * 0.3 * near) * detail, 0.0, 1.0);
		// A few crystals catch the light; which ones turns with the eye.
		vec3 eye = normalize(CAMERA_POSITION_WORLD - spot);
		vec2 crystal = floor(spot.xz * 55.0);
		float lot = fract(sin(dot(crystal, vec2(12.9898, 78.233))) * 43758.5453);
		glint = step(0.985, lot) * step(0.6, fract(lot * 91.0 + dot(eye.xz, vec2(7.0, 11.0)))) * near * detail;
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(bent, 0.0)).xyz);
	ALBEDO = mix(shade_tint, light_tint, tone);
	EMISSION = light_tint * glint * 0.6;
	ROUGHNESS = mix(0.9, 0.35, glint);
	SPECULAR = 0.25;
}
