shader_type sky;
// The sky under cloud, and at any time of day but the map's own: GSSimSkyLight sets these and swaps it in.

uniform float overcast = 1.0;
uniform float storm = 0.0;
// 1 in day, 0 at night; `warm` 1 with the sun on the horizon.
uniform float day = 1.0;
uniform float warm = 0.0;
uniform vec3 sun_dir = vec3(0.4, 0.7, 0.3);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), u.x), u.y);
}

void sky() {
	float up = clamp(EYEDIR.y, 0.0, 1.0);
	float rise = pow(up, 0.5);
	vec3 blue = mix(vec3(0.62, 0.74, 0.88), vec3(0.2, 0.42, 0.75), rise);
	vec3 dusk = mix(vec3(0.95, 0.5, 0.25), vec3(0.22, 0.25, 0.45), rise);
	vec3 night = mix(vec3(0.045, 0.06, 0.1), vec3(0.008, 0.012, 0.035), rise);
	vec3 colour = mix(night, mix(blue, dusk, warm), day);

	float sun = max(dot(EYEDIR, normalize(sun_dir)), 0.0);
	vec3 disc = mix(vec3(0.7, 0.75, 0.85), mix(vec3(1.0, 0.93, 0.8), vec3(1.0, 0.55, 0.25), warm), day);
	colour += disc * (smoothstep(0.9995, 0.9998, sun) * 2.0 + pow(sun, 64.0) * 0.25 * day);
	if (day < 1.0 && EYEDIR.y > 0.0) {
		float star = step(0.9975, hash(floor(EYEDIR.xz / (EYEDIR.y + 0.35) * 220.0)));
		colour += vec3(star * 0.5 * (1.0 - day));
	}

	// The cloud deck: flat grey with slow folds, no blue and no sun through it.
	vec2 p = EYEDIR.xz / (up + 0.18);
	float fold = noise(p * 1.3 + TIME * 0.008) * 0.6 + noise(p * 3.7 - TIME * 0.013) * 0.4;
	vec3 deck = mix(vec3(0.55, 0.58, 0.62), vec3(0.42, 0.45, 0.5), rise);
	deck = mix(deck, deck * vec3(0.4, 0.42, 0.47), storm);
	deck *= 1.0 + (fold - 0.5) * mix(0.3, 0.7, storm) * smoothstep(0.0, 0.25, up);
	deck *= mix(0.09, 1.0, day);

	COLOR = mix(colour, deck, smoothstep(0.0, 0.85, overcast));
}
