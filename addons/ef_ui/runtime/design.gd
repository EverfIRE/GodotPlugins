@tool
extends "geometry.gd"
const PATH:="res://ui_layout.json"
const VERSION:=4
const STATES:=EventBus.STATES
const NUMBERS:=EventBus.NUMBERS
const PULSES:=EventBus.PULSES
const HOME:="canvas"
const PAGES:={"canvas":"界面设计"}
const PAGE_ICONS:={"canvas":"grid"}
const GROUP:=""
const SUBPAGES:={}
const SHORTCUT:=""
const ACTIONS:={}
const ICONS:={}
const KINDS:={"label":"文本","image":"图标","panel":"底板","button":"动作按钮","progress":"进度条","slider":"滑块","check":"复选框","input":"输入框"}

static func hotkeys(_screen:String)->Dictionary:
	var options:={}
	for id in Keys.DEFAULTS:
		options[id]="%s  ·  %s"%[Keys.LABELS[id],Keys.key_name(Keys.DEFAULTS[id])]
	return options

static func can_press(_screen:String,_id:String,row:Dictionary)->bool:
	return row.get("kind") in ["button","check"]

static func kinds(_screen:String)->Dictionary:
	return KINDS

static func capabilities(_screen:String,_id:String)->Array:
	return []

static func art(key:String)->Texture2D:
	return load(key) as Texture2D if valid_image(key) else null

static func valid_art(key:String)->bool:
	return key.is_empty() or valid_image(key)

static func layers(_screen:String,page:Dictionary={})->Dictionary:
	var result:={}
	for id in page:
		var title:String=page[id].get("alias",page[id].text)
		result[id]=title.left(20) if title else KINDS.get(page[id].kind,"容器")
	return result

static func defaults()->Dictionary:
	return {HOME:{}}

static func initial(_screen:String,_id:String)->Dictionary:
	return BASE.duplicate()

static func validate(data:Dictionary)->String:
	if not data.get(HOME) is Dictionary:return "缺少画布"
	if data[HOME].size()>1000:return "单个画布最多 1000 个组件"
	for id in data[HOME]:
		var o:Variant=data[HOME][id]
		if not id is String or not is_custom(id) or not id.trim_prefix("widget_").is_valid_int():return "无效组件标识"
		if not o is Dictionary or not valid_transform(o) or (not KINDS.has(o.get("kind")) and o.get("kind")!="frame"):return "无效组件 · "+id
		if not valid_widget(data[HOME],id,true):return "组件关系或动效无效 · "+id
		if not o.get("text") is String or o.text.length()>128:return "无效文本 · "+id
		if not o.get("icon","") is String or not valid_art(o.get("icon","")):return "找不到图片 · "+id
		if not o.get("action","") is String or o.get("action","").length()>80:return "无效动作 · "+id
		if not _number(o.get("value",50),0,100):return "数值超出范围 · "+id
	return EventBus.validate(data[HOME],HOME,hotkeys(HOME),can_press,STATES,NUMBERS,PULSES,true)

static func read(path:=PATH)->Dictionary:
	var result:={"data":defaults(),"error":""}
	if not FileAccess.file_exists(path):return result
	var json:=JSON.new()
	if json.parse(FileAccess.get_file_as_string(path))!=OK or not json.data is Dictionary or (json.data.get("version")!=1 and json.data.get("version")!=2 and json.data.get("version")!=3 and json.data.get("version")!=VERSION) or not json.data.get("pages") is Dictionary:
		result.error="无法读取此布局或版本不受支持"
		return result
	result.error=validate(json.data.pages)
	if result.error=="":result.data=json.data.pages
	return result

static func save(data:Dictionary,path:=PATH)->String:
	return publish(data,path,VERSION,validate,read)
