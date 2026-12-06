// Cartoon (cel) shading with a rim light, for the players and the ball.
// toon.gd builds one ShaderMaterial per imported material and copies its colour,
// texture and UV settings into the uniforms below. Works in Mobile and in
// Compatibility (Web), so it uses only a custom light() and emission.
shader_type spatial;

group_uniforms surface;
uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D albedo_texture : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform vec3 uv_scale = vec3(1.0);
uniform vec3 uv_offset = vec3(0.0);
uniform bool use_vertex_color = false;

group_uniforms shading;
// Number of light steps between full shadow and full light (2 = shadow / half / lit).
uniform float bands : hint_range(1.0, 6.0, 1.0) = 2.0;
// Width of the edge between two bands: 0 = hard comic edge, higher = softer.
uniform float band_softness : hint_range(0.0, 0.5) = 0.00;
// Small sharp highlight; 0 turns it off.
uniform float specular_strength : hint_range(0.0, 1.0) = 0.25;
uniform float specular_size : hint_range(0.0, 1.0) = 0.15;

group_uniforms rim;
uniform vec4 rim_color : source_color = vec4(1.0);
uniform float rim_strength : hint_range(0.0, 2.0) = 0.35;
// How far the rim reaches in from the silhouette (higher = thinner rim).
uniform float rim_threshold : hint_range(0.0, 1.0) = 0.7;
uniform float rim_softness : hint_range(0.0, 0.5) = 0.05;


void fragment() {
	vec2 uv = UV * uv_scale.xy + uv_offset.xy;
	vec4 color = albedo * texture(albedo_texture, uv);
	if (use_vertex_color) {
		color *= COLOR;
	}
	ALBEDO = color.rgb;
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;

	// Rim: brighten where the surface turns away from the camera (the silhouette).
	float fresnel = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float rim = smoothstep(rim_threshold - rim_softness, rim_threshold + rim_softness, fresnel);
	EMISSION = rim_color.rgb * rim * rim_strength;
}


void light() {
	float n_dot_l = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	// ATTENUATION carries shadows (and falloff for omni/spot lights).
	float intensity = n_dot_l * ATTENUATION;

	// Snap the light into flat steps, with a slightly soft edge between them.
	float x = intensity * bands;
	float step_index = floor(x);
	step_index += smoothstep(0.5 - band_softness, 0.5 + band_softness, fract(x));
	float stepped = step_index / bands;

	// LIGHT_COLOR already includes energy * PI; Godot multiplies DIFFUSE_LIGHT by ALBEDO afterwards.
	DIFFUSE_LIGHT += LIGHT_COLOR / PI * stepped;

	if (specular_strength > 0.0) {
		vec3 half_dir = normalize(LIGHT + VIEW);
		float n_dot_h = clamp(dot(NORMAL, half_dir), 0.0, 1.0);
		float threshold = 1.0 - specular_size * 0.1;
		float highlight = smoothstep(threshold - 0.005, threshold + 0.005, n_dot_h);
		SPECULAR_LIGHT += LIGHT_COLOR / PI * highlight * specular_strength * ATTENUATION;
	}
}
