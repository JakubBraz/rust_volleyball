// Retro pixel art: big pixels, a fixed 16-colour palette and ordered (Bayer) dithering, like a
// 16-bit console. Full-screen post effect (style_switcher.gd).
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// Size of one big pixel in screen pixels at 720p screen height.
uniform float pixel_size = 4.0;
// How strongly the dither pattern mixes neighbouring palette colours.
uniform float dither_strength = 0.09;

// "Sweetie 16" palette by GrafxKid (free to use).
const vec3 PALETTE[16] = vec3[16](
	vec3(0.102, 0.110, 0.173), vec3(0.365, 0.153, 0.365), vec3(0.694, 0.243, 0.325), vec3(0.937, 0.490, 0.341),
	vec3(1.000, 0.804, 0.459), vec3(0.655, 0.941, 0.439), vec3(0.220, 0.718, 0.392), vec3(0.145, 0.443, 0.475),
	vec3(0.161, 0.212, 0.435), vec3(0.231, 0.365, 0.788), vec3(0.255, 0.651, 0.965), vec3(0.451, 0.937, 0.969),
	vec3(0.957, 0.957, 0.957), vec3(0.580, 0.690, 0.761), vec3(0.337, 0.424, 0.525), vec3(0.200, 0.235, 0.341)
);

const float BAYER[16] = float[16](
	0.0, 8.0, 2.0, 10.0,
	12.0, 4.0, 14.0, 6.0,
	3.0, 11.0, 1.0, 9.0,
	15.0, 7.0, 13.0, 5.0
);


void fragment() {
	vec2 screen_size = 1.0 / SCREEN_PIXEL_SIZE;
	float block = max(1.0, floor(pixel_size * screen_size.y / 720.0 + 0.5));
	vec2 cell = floor(SCREEN_UV * screen_size / block);
	vec3 color = textureLod(screen_tex, (cell + 0.5) * block / screen_size, 0.0).rgb;

	ivec2 b = ivec2(mod(cell, 4.0));
	float threshold = BAYER[b.y * 4 + b.x] / 16.0 - 0.5;
	color += threshold * dither_strength * 2.0;

	vec3 best = PALETTE[0];
	float best_distance = 1e9;
	for (int i = 0; i < 16; i++) {
		vec3 d = (color - PALETTE[i]) * vec3(0.30, 0.59, 0.11);
		float distance = dot(d, d);
		if (distance < best_distance) {
			best_distance = distance;
			best = PALETTE[i];
		}
	}
	COLOR = vec4(best, 1.0);
}
