float ly_value(vec2 q) {
 vec3 h=fract(q.xyx*vec3(.1031,.11369,.13787));
 h+=dot(h,h.yzx+19.19);
 return 2.*fract((h.x+h.y)*h.z)-1.;
}
float ly_patch(vec2 p){
 vec2 a=floor(p+dot(p,vec2(.3660254038)));
 vec2 d0=p-a+dot(a,vec2(.2113248654));
 vec2 i=d0.x>d0.y?vec2(1.,0.):vec2(0.,1.);
 vec2 d1=d0-i+vec2(.2113248654);
 vec2 d2=d0-vec2(.5773502692);
 vec3 r=max(vec3(0.),vec3(1.)-2.*vec3(dot(d0,d0),dot(d1,d1),dot(d2,d2)));
 r*=r;
 return dot(r,vec3(ly_value(a),ly_value(a+i),ly_value(a+1.)))/max(dot(r,vec3(1.)),.001);
}
vec2 ly_rotate(vec2 p){return vec2(.7547*p.x+.6560*p.y,-.6560*p.x+.7547*p.y);}
float fleck(vec2 pos) {
 return .72*ly_patch(pos*.79+vec2(34.12,16.25));
}
vec3 ly_loam(vec2 p) {
	float dry = .55 + .34*ly_patch(p*.9) + .18*ly_patch(p*2.8);
	return mix(vec3(.389,.319,.165),vec3(.532,.414,.243),clamp(dry,0.,1.));
}
