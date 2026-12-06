// Black comic outline ("inverted hull"): the mesh is drawn a second time, pushed outward along
// its normals and with only its back faces visible, so a dark border shows around the object.
// The push is done on screen, so the line is the same thickness near and far.
// Used as material_overlay by comic_outlines.gd. Works in Mobile and Compatibility (Web).
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled, fog_disabled;

uniform vec4 outline_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
// Line thickness in pixels at 720p screen height; scales with the window size.
uniform float width : hint_range(0.0, 10.0) = 2.5;


void vertex() {
	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	vec3 view_normal = normalize(mat3(MODELVIEW_MATRIX) * NORMAL);
	vec2 screen_dir = (PROJECTION_MATRIX * vec4(view_normal, 0.0)).xy;
	if (dot(screen_dir, screen_dir) > 1e-8) {
		screen_dir = normalize(screen_dir);
		// Correct for aspect ratio so the line is equally thick horizontally and vertically.
		screen_dir.x *= VIEWPORT_SIZE.y / VIEWPORT_SIZE.x;
		// clip.w turns the screen-space offset into clip space (undoes the perspective divide).
		clip.xy += screen_dir * (width / 720.0) * 2.0 * clip.w;
	}
	POSITION = clip;
}


void fragment() {
	ALBEDO = outline_color.rgb;
}
