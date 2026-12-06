// Pencil sketch: off-white paper, a light watercolour wash of the original colours, pencil
// cross-hatching that gets denser in darker areas, and ink lines on edges. The lines wobble a
// little and redraw a few times per second ("line boil"), like hand-drawn animation.
// Full-screen post effect (style_switcher.gd).
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform vec3 paper = vec3(0.96, 0.94, 0.88);
uniform vec3 pencil = vec3(0.18, 0.17, 0.22);
// How much of the original colour shows through as a wash (0 = black and white).
uniform float wash = 0.45;
// Hatch line spacing in pixels at 720p screen height.
uniform float hatch_spacing = 6.0;
// Redraws per second of the wobble; 0 = still.
uniform float boil_rate = 6.0;


float luminance(vec3 c) {
	return dot(c, vec3(0.299, 0.587, 0.114));
}


float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}


// Parallel pencil lines at `angle`: 1 on a line, 0 between lines.
float hatch(vec2 px, float angle, float spacing) {
	vec2 dir = vec2(cos(angle), sin(angle));
	float d = abs(fract(dot(px, dir) / spacing) - 0.5) * spacing;
	return 1.0 - smoothstep(0.35 * spacing * 0.25, 0.35 * spacing * 0.25 + 0.9, d);
}


void fragment() {
	vec2 screen_size = 1.0 / SCREEN_PIXEL_SIZE;
	float scale = screen_size.y / 720.0;
	float frame = boil_rate > 0.0 ? floor(TIME * boil_rate) : 0.0;

	// Wobble the lookup a little, differently on each redraw.
	vec2 px = SCREEN_UV * screen_size;
	vec2 wobble = vec2(sin(px.y * 0.05 / scale + frame * 1.7), cos(px.x * 0.05 / scale + frame * 2.3)) * 1.2 * scale;
	vec2 uv = (px + wobble) / screen_size;

	vec3 color = textureLod(screen_tex, uv, 0.0).rgb;
	float lum = luminance(color);

	// Ink lines: Sobel on brightness.
	vec2 s = SCREEN_PIXEL_SIZE * scale;
	float tl = luminance(textureLod(screen_tex, uv + s * vec2(-1, -1), 0.0).rgb);
	float t  = luminance(textureLod(screen_tex, uv + s * vec2( 0, -1), 0.0).rgb);
	float tr = luminance(textureLod(screen_tex, uv + s * vec2( 1, -1), 0.0).rgb);
	float l  = luminance(textureLod(screen_tex, uv + s * vec2(-1,  0), 0.0).rgb);
	float r  = luminance(textureLod(screen_tex, uv + s * vec2( 1,  0), 0.0).rgb);
	float bl = luminance(textureLod(screen_tex, uv + s * vec2(-1,  1), 0.0).rgb);
	float b  = luminance(textureLod(screen_tex, uv + s * vec2( 0,  1), 0.0).rgb);
	float br = luminance(textureLod(screen_tex, uv + s * vec2( 1,  1), 0.0).rgb);
	float gx = -tl - 2.0 * l - bl + tr + 2.0 * r + br;
	float gy = -tl - 2.0 * t - tr + bl + 2.0 * b + br;
	float ink = smoothstep(0.15, 0.45, length(vec2(gx, gy)));

	// Hatching: more layers the darker it gets.
	float spacing = hatch_spacing * scale;
	vec2 hp = px + wobble * 2.0;
	float shade = 0.0;
	shade = max(shade, hatch(hp, radians(45.0), spacing) * step(lum, 0.45));
	shade = max(shade, hatch(hp, radians(-45.0), spacing) * step(lum, 0.3));
	shade = max(shade, hatch(hp + spacing * 0.5, radians(45.0), spacing) * step(lum, 0.18));
	shade = max(shade, hatch(hp, radians(90.0), spacing * 0.7) * step(lum, 0.15));

	// Paper grain and the watercolour wash.
	float grain = hash(floor(px / max(1.0, scale))) * 0.06;
	vec3 tint = mix(vec3(1.0), color / max(max(max(color.r, color.g), color.b), 0.2), wash);
	vec3 col = (paper - grain) * tint;
	col = mix(col, pencil, clamp(shade * 0.55 + ink, 0.0, 1.0));
	COLOR = vec4(col, 1.0);
}
