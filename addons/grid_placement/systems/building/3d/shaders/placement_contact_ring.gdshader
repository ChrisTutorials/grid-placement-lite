shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled;

// Contact ring drawn under a 3D placement preview. The footprint stays
// readable over light, dark, and textured ground without touching the ghost.
uniform vec4 ring_color : source_color = vec4(0.45, 1.0, 0.55, 0.5);
uniform float ring_inner : hint_range(0.0, 1.0) = 0.78;
uniform float ring_softness : hint_range(0.001, 0.5) = 0.06;
uniform float pulse_speed : hint_range(0.0, 8.0) = 2.5;
uniform float pulse_amount : hint_range(0.0, 1.0) = 0.25;

void fragment() {
	float dist = distance(UV, vec2(0.5)) * 2.0;
	float outer = 1.0 - smoothstep(1.0 - ring_softness, 1.0, dist);
	float inner = smoothstep(ring_inner - ring_softness, ring_inner, dist);
	float pulse = 1.0 - pulse_amount * (0.5 - 0.5 * sin(TIME * pulse_speed));
	ALBEDO = ring_color.rgb;
	ALPHA = outer * inner * ring_color.a * pulse;
}
