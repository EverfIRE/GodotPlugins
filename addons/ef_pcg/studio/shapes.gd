@tool
extends RefCounted
## Tiny built-in meshes for a new scene. All vertices are in metres, rooted at y = 0.
enum Kind { PINE, ASPEN, BOULDER, TUFT, BEACON }
const LABELS := ["常绿乔木","金叶树","砾石","草丛","路灯"]

static func _tri(st:SurfaceTool,a:Vector3,b:Vector3,c:Vector3,col:Color):
	st.set_color(col)
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)

static func _band(st:SurfaceTool,sides:int,center:Vector3,r0:float,r1:float,h:float,color:Color,
		aspect:=1.0,lean:=Vector2.ZERO):
	var top := center + Vector3(lean.x,h,lean.y)
	for i in sides:
		var a := TAU*i/sides
		var b := TAU*(i+1)/sides
		var va := Vector3(cos(a),0,sin(a)*aspect)
		var vb := Vector3(cos(b),0,sin(b)*aspect)
		var c := color.darkened((i*37%13)*0.009)
		var p := center + va*r0
		var q := center + vb*r0
		var u := top + va*r1
		var v := top + vb*r1
		_tri(st,p,q,v,c)
		if r1>0:
			_tri(st,p,v,u,c)
			_tri(st,top,u,v,color)
		_tri(st,center,q,p,color.darkened(0.22))

static func make(kind:int) -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	match kind:
		Kind.PINE:
			_band(st,7,Vector3.ZERO,.135,.08,2.2,Color("7f533f"))
			_band(st,9,Vector3.UP*.62,.88,.12,1.6,Color("326858"))
			_band(st,9,Vector3.UP*1.38,.75,.06,1.62,Color("438363"))
			_band(st,9,Vector3.UP*2.16,.51,0,1.45,Color("66a269"))
		Kind.ASPEN:
			_band(st,7,Vector3.ZERO,.12,.075,2.65,Color("826146"))
			_band(st,8,Vector3.UP*1.13,.47,.82,1.0,Color("d28735"))
			_band(st,8,Vector3.UP*2.13,.82,.25,1.16,Color("e8af3c"),1.0,Vector2(.16,-.08))
		Kind.BOULDER:
			_band(st,7,Vector3.DOWN*.09,.64,.38,.54,Color("93958b"),.74,Vector2(.12,.05))
		Kind.TUFT:
			for i in 5:
				var dir := Vector2.from_angle(i*2.4)
				_band(st,3,Vector3(dir.x,0,dir.y)*.11,.055,0,.23+i*.032,
					Color("abc065"),1.0,dir*.18)
		Kind.BEACON:
			_band(st,8,Vector3.ZERO,.29,.23,.32,Color("676e6c"))
			_band(st,6,Vector3.UP*.32,.09,.075,1.52,Color("544a40"))
			_band(st,6,Vector3.UP*1.84,.31,.31,.09,Color("433a33"))
			_band(st,6,Vector3.UP*1.93,.195,.24,.42,Color("ffea98"))
			_band(st,6,Vector3.UP*2.35,.34,.04,.24,Color("456359"))
	st.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = .93
	st.set_material(mat)
	return st.commit()
