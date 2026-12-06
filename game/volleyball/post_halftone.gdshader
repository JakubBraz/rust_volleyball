// Pop-art halftone: the picture is reprinted as rotated grids of cyan, magenta, yellow and
// black dots on off-white paper, like an old comic book. Full-screen post effect
// (style_switcher.gd puts it on a ColorRect over the 3D view).
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// Dot grid spacing in pixels at 720p screen height.
uniform float cell_size = 7.0;
uniform vec3 paper = vec3(1.0, 0.97, 0.9);
// Pushes colours apart before printing, for punchier pop-art colours.
uniform float saturation = 1.4;


vec4 to_cmyk(vec3 c) {
	float gray = dot(c, vec3(0.299, 0.587, 0.114));
	c = clamp(mix(vec3(gray), c, saturation), 0.0, 1.0);
	float k = 1.0 - max(max(c.r, c.g), c.b);
	vec3 cmy = (1.0 - c - k) / max(1.0 - k, 1e-4);
	return vec4(cmy, k);
}


// How much of one ink channel covers this pixel (0..1): one dot per grid cell, sized by the
// ink amount sampled at the cell's centre.
float dot_coverage(vec2 px, float angle, int channel, float cell, vec2 screen_size) {
	mat2 rot = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle)));
	vec2 p = rot * px;
	vec2 cell_center = (floor(p / cell) + 0.5) * cell;
	vec2 center_px = transpose(rot) * cell_center;
	vec3 color = textureLod(screen_tex, center_px / screen_size, 0.0).rgb;
	float ink = to_cmyk(color)[channel];
	float radius = sqrt(ink) * cell * 0.65;
	return 1.0 - smoothstep(radius - 0.7, radius + 0.7, length(p - cell_center));
}


void fragment() {
	vec2 screen_size = 1.0 / SCREEN_PIXEL_SIZE;
	vec2 px = SCREEN_UV * screen_size;
	float cell = cell_size * screen_size.y / 720.0;

	float c = dot_coverage(px, radians(15.0), 0, cell, screen_size);
	float m = dot_coverage(px, radians(75.0), 1, cell, screen_size);
	float y = dot_coverage(px, radians(0.0), 2, cell, screen_size);
	float k = dot_coverage(px, radians(45.0), 3, cell, screen_size);

	// Each ink absorbs its opposite colour from the paper.
	vec3 col = paper;
	col *= vec3(1.0 - 0.95 * c, 1.0, 1.0);
	col *= vec3(1.0, 1.0 - 0.95 * m, 1.0);
	col *= vec3(1.0, 1.0, 1.0 - 0.95 * y);
	col *= 1.0 - 0.9 * k;
	COLOR = vec4(col, 1.0);
}
