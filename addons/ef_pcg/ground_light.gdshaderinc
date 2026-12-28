// Heights and trim use the same sky fill as the road. This shader family
// computes its own ambient in the Compatibility renderer.
vec3 ly_bounce(vec3 color, bool town) {
	vec3 sky = town ? vec3(.269,.345,.472) : vec3(.306,.356,.507);
	return mix(color,vec3(dot(color,vec3(.26,.67,.07))),.33)*sky;
}

vec3 ly_ground_sun(float sun, bool town, bool directional) {
	float wrap = .23+.77*sun;
	vec3 direct = town ? vec3(.790,.786,.716) : vec3(.719,.705,.617);
	return wrap * (directional ? direct : vec3(.86*sun));
}
