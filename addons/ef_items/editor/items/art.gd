@tool
extends RefCounted
const S=preload("../skin.gd")
const COLORS={"common":S.SUB,"fine":S.GREEN,"rare":S.SKY,"epic":S.LILAC,"legend":S.GOLD}
const INK="#171829"
const GOLD="#ffc876"
const LIGHT="#fff5bf"
const SILVER="#d6f0ff"
const STEEL="#557599"
const FRUITS={"potion":"#ff526e","flask":"#49cdff"}
static var _cache:={}
static var _external:={}

static func _p(d:String,c:String,edge:=INK,w:=2.6)->String:
	return '<path d="%s" fill="%s" stroke="%s" stroke-width="%s" stroke-linejoin="round" stroke-linecap="round"/>'%[d,c,edge,w]

static func _art(k:String)->String:
	match k:
		"sword":
			return _p("M16 73 64 25 86 10 79 35 31 83Z",SILVER)+_p("M86 10 79 35 32 82 26 76Z","#ff7650",INK,1.5)+_p("M71 31 34 69","none",LIGHT,2)+_p("M34 68 16 89 8 81 27 62Z","#92384b")+_p("M16 81 10 77 5 84 12 91 19 87ZM9 48 22 54 40 72 48 86 37 82 24 69 13 61Z",GOLD)+_p("M20 58 31 59 36 67 26 73 19 67Z","#fa4c45")+_p("M25 63 28 62 30 65 26 68Z",LIGHT,"none")+_p("M53 21 58 8 59 20 66 22 58 25 54 33 55 24 48 22Z",LIGHT,"none")
		"shield":
			return _p("M48 6Q66 20 84 19L81 58Q73 78 48 90Q23 78 15 58L12 19Q30 20 48 6Z",GOLD)+_p("M48 16Q64 27 76 26L73 54Q68 70 48 81Q28 70 23 54L20 26Q32 27 48 16Z",STEEL)+_p("M48 18 48 79Q29 68 24 53L21 27Z","#89d9f3","none")+_p("M48 24 55 41 67 46 55 52 48 68 41 52 29 46 41 41Z",LIGHT)
		"rune":
			return _p("M29 10 66 7 81 28 70 77 49 89 18 78 13 31Z",STEEL)+_p("M30 17 61 14 73 32 62 69 47 80 24 71 21 33Z","#364960")+_p("M30 39 47 24 63 39 47 55 35 44M47 27V68M57 57 65 48","none","#79ffe0",5)
		"gem":
			return _p("M13 38 31 13 65 13 83 38 48 86Z","#608cfc")+_p("M13 38 31 13 65 13 83 38Z","#9ffaff")+_p("M13 38H83M31 13 35 38 48 86 61 38 65 13M35 38 48 13 61 38","none",INK,2)+_p("M35 39H59L48 80Z","#52e4fd","none")+_p("M20 54 22 64 32 67 22 70 20 80 17 70 7 67 17 64Z",LIGHT,"none")
		"book":
			return _p("M16 22 68 8 82 69 31 88Q21 87 21 77Z","#935a48")+_p("M25 75 75 57 81 69 30 86Q19 84 25 75Z",LIGHT)+_p("M16 21 68 8 78 59 25 76 20 80 12 29Z","#975ba8")+_p("M22 20 31 73M46 26 59 37 51 54 38 44Z","none",GOLD,4)+_p("M53 72 58 89 64 83 72 85 66 68Z","#f26467")
		"key":
			return _p("M52 42 44 30 51 13 70 8 88 25 81 44 66 51 59 48 40 66 47 73 39 81 32 74 28 78 34 84 27 91 8 78Z",GOLD)+_p("M67 20 77 29 68 39 57 30Z","#8afbe2")+_p("M19 75 49 45","none",LIGHT,3)
		"potion","flask":
			return _p("M35 11H61L57 30 63 37C94 55 76 90 48 88 16 90 6 52 33 37L39 30Z",SILVER)+_p("M24 52Q34 46 49 54T73 51C82 89 10 90 24 52Z",FRUITS[k],INK,1.8)+_p("M32 18H64V26H32ZM37 7H59V18H37Z",GOLD)+_p("M32 61Q33 71 44 73M51 39 57 43","none","#ffffff",5)+_p("M65 31 77 51 67 61 56 49Z",LIGHT)
		"chest":
			return _p("M10 40Q10 16 28 16H69Q86 16 86 40V78H10Z","#bf6943")+_p("M11 39H85V51H11ZM10 69H86V80H10ZM19 22 29 16V70H19ZM76 22 66 16V70H76Z",GOLD)+_p("M37 39H59V60H37Z",LIGHT)+_p("M46 47H50V54H46Z",INK)
		"lantern":
			return _p("M35 22Q36 2 48 5 60 2 61 22M22 29 30 77H66L74 29Z","#fd8047")+_p("M48 39Q14 70 48 74 76 69 48 39Z",LIGHT,"none")+_p("M13 32 37 17H59L83 32ZM31 33 37 72M65 33 59 72M23 83 30 72H66L73 83Z",GOLD,INK,4)
		"leaf":
			return _p("M20 72Q3 28 80 9 78 86 20 72Z","#72dc88")+_p("M13 84 68 25M34 59 36 36M44 52 62 50","none","#316352",4)
		"ring":
			return _p("M48 28A29 29 0 1 1 47 28M48 40A17 17 0 1 0 49 40",GOLD)+_p("M25 22 39 10H57L71 22 48 46Z","#c0a0ff")+_p("M25 22H71M40 11 48 45 56 11","none",INK,2)
	return ""

static func texture(key:String)->Texture2D:
	if key.begins_with("res://"):
		if _external.has(key):return _external[key]
		if ResourceLoader.exists(key):
			var resource=load(key)
			if resource is Texture2D:
				if _external.size()>=32:_external.erase(_external.keys()[0])
				_external[key]=resource
				return resource
		return S.ic("warn",S.RED,32)
	if not _cache.has(key):
		var svg:='<svg width="96" height="96" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 96">'+_art(key)+'</svg>'
		var img:=Image.new()
		if img.load_svg_from_string(svg,2.0)!=OK:return S.ic("warn",S.RED,32)
		img.generate_mipmaps()
		_cache[key]=ImageTexture.create_from_image(img)
	return _cache[key]

static func tile(parent:Control,key:String,color:Color,px:int,fn:Callable)->Button:
	var b:=S.btn(parent,"","",fn,"选择图标","quiet",color,px)
	style(b,key,color,px)
	return b

static func style(b:Button,key:String,color:Color,px:int):
	b.icon=texture(key)
	b.expand_icon=true
	b.icon_alignment=HORIZONTAL_ALIGNMENT_CENTER
	b.texture_filter=CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var pad:=roundi(px*.09)
	for state in ["normal","hover","pressed"]:
		b.add_theme_stylebox_override(state,S.box(S.BG.lerp(color,.14 if state=="normal" else .27),10,Color(color,.46),pad,pad))
