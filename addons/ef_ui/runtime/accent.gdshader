shader_type canvas_item;

// Sample project shader for UI designs. Use on component content.
uniform vec4 accent : source_color = vec4(0.22, 0.93, 0.82, 1.);
uniform float strength : hint_range(0., 1., 0.01) = 0.65;
uniform float speed : hint_range(0., 3., 0.05) = 0.45;
uniform int bands : hint_range(1, 8, 1) = 2;
uniform bool animate = true;

void fragment() {
	float phase = animate ? TIME * speed : 0.0;
	float band = 0.5 + 0.5 * cos(6.2831853 * (dot(UV, vec2(0.8, 0.2)) * float(bands) - phase));
	float light = dot(COLOR.rgb, vec3(0.2126, 0.7152, 0.0722));
	COLOR.rgb = mix(COLOR.rgb, accent.rgb * (0.25 + light), accent.a * strength * band);
}
