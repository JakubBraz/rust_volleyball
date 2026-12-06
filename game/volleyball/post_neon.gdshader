// Neon: everything goes dark and only the edges of objects glow, each in its own (boosted)
// colour, with CRT-style scanlines and a vignette. Full-screen post effect (style_switcher.gd).
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// How much of the original picture stays visible under the glow.
uniform float base_brightness = 0.07;
uniform float glow_strength = 1.6;
uniform float scanline_strength = 0.18;


vec3 sample_color(vec2 uv) {
	return textureLod(screen_tex, uv, 0.0).rgb;
}


// Sobel edge strength at `uv`, comparing pixels `step_uv` apart.
float edge(vec2 uv, vec2 step_uv) {
	vec3 tl = sample_color(uv + step_uv * vec2(-1.0, -1.0));
	vec3 t  = sample_color(uv + step_uv * vec2( 0.0, -1.0));
	vec3 tr = sample_color(uv + step_uv * vec2( 1.0, -1.0));
	vec3 l  = sample_color(uv + step_uv * vec2(-1.0,  0.0));
	vec3 r  = sample_color(uv + step_uv * vec2( 1.0,  0.0));
	vec3 bl = sample_color(uv + step_uv * vec2(-1.0,  1.0));
	vec3 b  = sample_color(uv + step_uv * vec2( 0.0,  1.0));
	vec3 br = sample_color(uv + step_uv * vec2( 1.0,  1.0));
	vec3 gx = -tl - 2.0 * l - bl + tr + 2.0 * r + br;
	vec3 gy = -tl - 2.0 * t - tr + bl + 2.0 * b + br;
	return length(gx) + length(gy);
}


void fragment() {
	vec2 screen_size = 1.0 / SCREEN_PIXEL_SIZE;
	float scale = screen_size.y / 720.0;
	vec2 uv = SCREEN_UV;
	vec3 color = sample_color(uv);

	// Thin bright core plus a wider, softer halo.
	float core = smoothstep(0.25, 0.8, edge(uv, SCREEN_PIXEL_SIZE * scale));
	float halo = smoothstep(0.2, 1.2, edge(uv, SCREEN_PIXEL_SIZE * scale * 3.0));

	// Full-brightness version of the pixel's own colour, so dark reds still glow red.
	vec3 neon = color / max(max(max(color.r, color.g), color.b), 0.15);
	neon = mix(neon, vec3(1.0), 0.15);

	vec3 col = color * base_brightness + neon * (core * glow_strength + halo * 0.45);

	float scanline = 0.5 + 0.5 * sin(uv.y * screen_size.y * PI / max(1.0, floor(2.0 * scale)));
	col *= 1.0 - scanline_strength * scanline;
	vec2 v = uv - 0.5;
	col *= 1.0 - dot(v, v) * 1.2;
	COLOR = vec4(col, 1.0);
}
