@tool
extends RefCounted
## One optional skin per component, independent from its base theme, input and
## motion. Decorative layers use a single internal canvas item, never a Control.
const META:=&"ef_ui_surface"
const MODES:={"":"原始样式","outline":"静态 · 细边","brackets":"静态 · 四角标记","glaze":"静态 · 玻璃高光",
	"pulse":"动态 · 呼吸边缘","sweep":"动态 · 掠光","scan":"动态 · 扫描",
	"duotone":"Shader · 双色映射","shader":"Shader · 项目资源"}
const TARGETS:={"content":"作用于控件内容","front":"叠在控件前方","back":"放在控件后方"}
const DYNAMIC:=["pulse","sweep","scan"]
const DEFAULTS:={"tint":"75ecd8","depth":"11243a","strength":70.,"speed":.7,"radius":6.,"width":2.}
const BOUNDS:={"strength":[0.,100.],"speed":[.05,8.],"radius":[0.,128.],"width":[.5,48.]}
const MAX_PARAMS:=32
static var _programs:={}

static func _color(value:Variant)->bool:
	return value is String and value.length() in [6,8] and Color.html_is_valid(value)

static func _numeric(value:Variant,lo:float,hi:float)->bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and is_finite(value) and value>=lo and value<=hi

static func project_shader(path:Variant)->Shader:
	if not path is String or not path.begins_with("res://") or not path.ends_with(".gdshader"):return null
	if path.contains("..") or path.contains("\\") or path.simplify_path()!=path or path.length()>512:return null
	if not ResourceLoader.exists(path,"Shader"):return null
	var resource:=ResourceLoader.load(path,"Shader") as Shader
	return resource if resource and resource.get_mode()==Shader.MODE_CANVAS_ITEM else null

## Uniform metadata is authoritative. Only colors, numbers and switches are
## exposed. The scene owns the Shader resource; layouts carry no shader source.
static func parameters(shader:Shader)->Dictionary:
	var values:={}
	for desc in shader.get_shader_uniform_list():
		if desc.type not in [TYPE_BOOL,TYPE_INT,TYPE_FLOAT,TYPE_COLOR]:continue
		var limits:=Vector2(-1000000.,1000000.)
		if desc.hint==PROPERTY_HINT_RANGE:
			var hint:PackedStringArray=desc.hint_string.split(",")
			if hint.size()>=2:limits=Vector2(hint[0].to_float(),hint[1].to_float())
		values[desc.name]={"type":desc.type,"limits":limits}
		if values.size()>=MAX_PARAMS:break
	return values

static func valid(data:Variant)->bool:
	if not data is Dictionary:return false
	if data.is_empty():return true
	var mode:Variant=data.get("mode")
	if not mode is String or mode.is_empty() or not MODES.has(mode):return false
	if mode=="shader":
		for key in data:
			if key not in ["mode","path","placement","params"]:return false
		var shader:=project_shader(data.get("path"))
		if not shader or not TARGETS.has(data.get("placement","content")):return false
		var params:Variant=data.get("params",{})
		if not params is Dictionary or params.size()>MAX_PARAMS:return false
		if params.is_empty():return true
		var specs:=parameters(shader)
		for key in params:
			if not specs.has(key):return false
			var value:Variant=params[key]
			var spec:Dictionary=specs[key]
			match spec.type:
				TYPE_COLOR:
					if not _color(value):return false
				TYPE_BOOL:
					if not value is bool:return false
				_:
					if not _numeric(value,spec.limits.x,spec.limits.y):return false
					if spec.type==TYPE_INT and roundf(value)!=value:return false
		return true
	for key in data:
		if key=="mode":continue
		if key in ["tint","depth"]:
			if not _color(data[key]):return false
		elif BOUNDS.has(key):
			if not _numeric(data[key],BOUNDS[key][0],BOUNDS[key][1]):return false
		else:return false
	return true

static func dependencies(data:Dictionary)->Array[Resource]:
	var result:Array[Resource]=[]
	if data.get("mode")=="shader":
		var shader:=project_shader(data.get("path"))
		if shader:result.append(shader)
	return result

# Keep TIME out of the static programs so an idle editor can remain idle.
const TONE:="""
shader_type canvas_item;
uniform vec4 tint : source_color;
uniform vec4 depth : source_color;
uniform float strength;
void fragment(){
	float y=dot(COLOR.rgb,vec3(0.2126,0.7152,0.0722));
	COLOR.rgb=mix(COLOR.rgb,mix(depth.rgb,tint.rgb,y),strength*tint.a);
}
"""
const SHAPE:="""
shader_type canvas_item;
uniform vec2 pixels;
uniform vec4 tint : source_color;
uniform float strength;
uniform float radius;
uniform float width;
uniform int variant_id;
void fragment(){
	vec2 p=UV*pixels;
	vec2 half_size=pixels*0.5;
	float r=min(radius,min(half_size.x,half_size.y));
	vec2 q=abs(p-half_size)-half_size+vec2(r);
	float d=length(max(q,vec2(0.0)))+min(max(q.x,q.y),0.0)-r;
	float aa=max(0.25,0.5*fwidth(d));
	float mask=1.0-smoothstep(-aa,aa,d);
	float edge=smoothstep(-width-aa,-width+aa,d);
	float shine=0.0;
"""
const STILL:="""
	if(variant_id==0){
		shine=edge;
	}else if(variant_id==1){
		vec2 inset=min(p,pixels-p);
		float limit=min(min(half_size.x,half_size.y),max(r+3.0,width*5.5));
		shine=edge*(1.0-smoothstep(limit-aa,limit+aa,max(inset.x,inset.y)));
	}else{
		float slope=UV.y+0.23*UV.x;
		shine=max(edge*0.6,(1.0-smoothstep(0.0,0.95,slope))*0.32);
	}
"""
const MOVING:="""
	float phase=fract(TIME*speed);
	if(variant_id==0){
		float wave=0.58+0.42*cos(phase*6.2831853);
		shine=wave*(edge+0.45*exp(min(d,0.0)*0.25));
	}else if(variant_id==1){
		float dx=UV.x+0.25*UV.y-mix(-0.3,1.55,phase);
		shine=(1.0-smoothstep(0.0,0.17,abs(dx)))*0.45+edge*0.18;
	}else{
		float dy=phase*1.42-0.05-UV.y;
		shine=0.09*edge+0.65*exp(-abs(dy)*43.0)+0.12*exp(-abs(dy-0.09)*12.0);
	}
"""
const OUTPUT:="""
	COLOR*=vec4(tint.rgb,tint.a*strength*mask*clamp(shine,0.0,1.0));
}
"""

static func _program(mode:String)->Shader:
	var kind:="tone" if mode=="duotone" else ("dynamic" if mode in DYNAMIC else "static")
	if not _programs.has(kind):
		var shader:=Shader.new()
		if kind=="tone":shader.code=TONE
		elif kind=="static":shader.code=SHAPE+STILL+OUTPUT
		else:shader.code=SHAPE.replace("void fragment()","uniform float speed;\nvoid fragment()")+MOVING+OUTPUT
		_programs[kind]=shader
	return _programs[kind]

class Decoration extends Node2D:
	var extent:Vector2
	var builtin:=false

	func attach(widget:Control,skin:ShaderMaterial)->void:
		material=skin
		widget.add_child(self,false,Node.INTERNAL_MODE_BACK)
		widget.resized.connect(resize_layer)
		resize_layer()

	func resize_layer()->void:
		extent=get_parent().size
		if builtin:material.set_shader_parameter("pixels",extent)
		queue_redraw()

	func _draw()->void:
		if extent.x>0. and extent.y>0.:draw_rect(Rect2(Vector2.ZERO,extent),Color.WHITE)

class Applied extends RefCounted:
	var data:={}
	var original:Material
	var inherited:=false
	var skin:=ShaderMaterial.new()
	var decoration:Decoration

	func clear(node:Control)->void:
		if is_instance_valid(decoration):
			decoration.free()
			decoration=null
		elif node.material==skin:
			node.material=original
			node.use_parent_material=inherited

static func _configure(skin:ShaderMaterial,data:Dictionary)->void:
	var mode:String=data.mode
	if mode=="shader":
		var shader:=project_shader(data.path)
		skin.shader=shader
		var specs:=parameters(shader)
		for key in data.get("params",{}):
			var value:Variant=data.params[key]
			match specs[key].type:
				TYPE_COLOR:value=Color(value)
				TYPE_INT:value=int(value)
				TYPE_FLOAT:value=float(value)
			skin.set_shader_parameter(key,value)
		return
	skin.shader=_program(mode)
	skin.set_shader_parameter("tint",Color(data.get("tint",DEFAULTS.tint)))
	skin.set_shader_parameter("strength",data.get("strength",DEFAULTS.strength)*.01)
	if mode=="duotone":
		skin.set_shader_parameter("depth",Color(data.get("depth",DEFAULTS.depth)))
		return
	var kinds:=DYNAMIC if mode in DYNAMIC else ["outline","brackets","glaze"]
	skin.set_shader_parameter("variant_id",kinds.find(mode))
	if mode in DYNAMIC:skin.set_shader_parameter("speed",data.get("speed",DEFAULTS.speed))
	for key in ["radius","width"]:skin.set_shader_parameter(key,data.get(key,DEFAULTS[key]))

static func apply(node:Control,data:Dictionary)->void:
	if not node.has_meta(META) and data.is_empty():return
	var active:Applied
	if node.has_meta(META):
		active=node.get_meta(META)
		if active.data==data:return
	if data.is_empty() or not valid(data):
		if active:
			active.clear(node)
			node.remove_meta(META)
		return
	var overlay:bool=data.mode!="duotone" and (data.mode!="shader" or data.get("placement","content")!="content")
	if active and (active.data.mode!=data.mode or is_instance_valid(active.decoration)!=overlay or data.mode=="shader"):
		active.clear(node)
		active=null
	var fresh:=not active
	if fresh:
		active=Applied.new()
		node.set_meta(META,active)
	active.data=data.duplicate(true)
	_configure(active.skin,data)
	if not fresh:return
	if overlay:
		active.decoration=Decoration.new()
		active.decoration.builtin=data.mode!="shader"
		active.decoration.show_behind_parent=data.get("placement","front")=="back"
		active.decoration.attach(node,active.skin)
	else:
		active.original=node.material
		active.inherited=node.use_parent_material
		node.use_parent_material=false
		node.material=active.skin
