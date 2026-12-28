shader_type sky;
// The sky under cloud, and at any time of day but the map's own: GSSimSkyLight sets these and swaps it in.

uniform float overcast = 1.0;
uniform float storm = 0.0;
// 1 in day, 0 at night; `warm` 1 with the sun on the horizon.
uniform float day = 1.0;
uniform float warm = 0.0;
uniform vec3 sun_dir = vec3(0.4, 0.7, 0.3);

// No sine: a driver may round it differently for the same corner of two cells, which draws hard edges in the clouds.
float cell_hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(cell_hash(i), cell_hash(i + vec2(1.0, 0.0)), u.x), mix(cell_hash(i + vec2(0.0, 1.0)), cell_hash(i + vec2(1.0)), u.x), u.y);
}

void sky() {
	float up = clamp(EYEDIR.y, 0.0, 1.0);
	float rise = pow(up, 0.5);
	vec3 blue = mix(vec3(0.62, 0.74, 0.88), vec3(0.2, 0.42, 0.75), rise);
	vec3 dusk = mix(vec3(0.95, 0.5, 0.25), vec3(0.22, 0.25, 0.45), rise);
	// Nearly grey: the ambient light is taken from it, and a deep blue paints every pale wall blue.
	vec3 night = mix(vec3(0.052, 0.06, 0.072), vec3(0.0135, 0.0165, 0.0215), rise);
	vec3 colour = mix(night, mix(blue, dusk, warm), day);

	// Thin cloud already hides the blue and the sun: rain never starts under a clear sky.
	float veil = smoothstep(0.0, 0.04, overcast);
	colour = mix(colour, vec3(dot(colour, vec3(0.299, 0.587, 0.114))) * vec3(0.97, 1.0, 1.04), veil);

	float sun = max(dot(EYEDIR, normalize(sun_dir)), 0.0);
	vec3 disc = mix(vec3(0.7, 0.75, 0.85), mix(vec3(1.0, 0.93, 0.8), vec3(1.0, 0.55, 0.25), warm), day);
	colour += disc * (smoothstep(0.9995, 0.9998, sun) * 2.0 + pow(sun, 64.0) * 0.25 * day) * (1.0 - veil);
	if (day < 1.0 && EYEDIR.y > 0.0) {
		// One star at most in a cell, anywhere in it and of any brightness, so no rows show.
		vec2 field = EYEDIR.xz / (EYEDIR.y + 0.35) * 70.0;
		vec2 cell = floor(field);
		vec2 spot = vec2(cell_hash(cell), cell_hash(cell + 57.0)) * 0.7 + 0.15;
		float lit = cell_hash(cell + 113.0);
		float star = (1.0 - smoothstep(0.05, 0.11, distance(field - cell, spot))) * smoothstep(0.86, 1.0, lit);
		colour += vec3(star * 0.7 * (1.0 - smoothstep(0.0, 0.5, day)) * (1.0 - veil));
	}

	// The cloud deck: flat grey with folds, no blue and no sun through it. No TIME here: it would redraw
	// the reflection cube every frame.
	vec2 p = EYEDIR.xz / (up + 0.18);
	float fold = noise(p * 1.3) * 0.5 + noise(mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8)) * p * 2.9 + 11.0) * 0.32 + noise(p * 6.7 + 31.0) * 0.18;
	vec3 deck = mix(vec3(0.35, 0.37, 0.4), vec3(0.24, 0.26, 0.29), rise);
	deck = mix(deck, deck * vec3(0.5, 0.52, 0.57), storm);
	deck *= 1.0 + (fold - 0.5) * mix(0.5, 0.8, storm) * smoothstep(0.0, 0.25, up);
	deck *= mix(0.09, 1.0, day);

	COLOR = mix(colour, deck, smoothstep(0.0, 0.85, overcast));
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	// This renderer reads a sky's colour as sRGB: linear values there make a rain sky nearly black.
	COLOR = mix(COLOR * 12.92, 1.055 * pow(max(COLOR, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), COLOR));
#endif
}
