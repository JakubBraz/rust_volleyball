// Landing marker under the ball: a soft dark disc with a crisper ring at its edge, drawn on a
// flat quad (ball_marker.gd moves and scales it). Unshaded and transparent, so it looks the same
// in sun and shade, and it never casts or receives shadows.
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

uniform vec4 color : source_color = vec4(0.12, 0.06, 0.02, 1.0);
// Disc darkness in the middle and at the ring (before `opacity`).
uniform float fill_alpha : hint_range(0.0, 1.0) = 0.55;
uniform float ring_alpha : hint_range(0.0, 1.0) = 0.9;
// Ring thickness as a fraction of the marker's radius.
uniform float ring_width : hint_range(0.0, 0.5) = 0.15;
// Overall strength; ball_marker.gd lowers it as the ball goes up.
uniform float opacity : hint_range(0.0, 1.0) = 1.0;


void fragment() {
	float d = length(UV - 0.5) * 2.0;  // 0 in the centre, 1 at the edge
	float aa = fwidth(d) * 1.5;
	float inside = 1.0 - smoothstep(1.0 - aa, 1.0, d);
	float ring = inside * smoothstep(1.0 - ring_width - aa, 1.0 - ring_width, d);
	float fill = inside * mix(fill_alpha, fill_alpha * 0.7, d);
	ALBEDO = color.rgb;
	ALPHA = max(fill, ring * ring_alpha) * opacity;
}
