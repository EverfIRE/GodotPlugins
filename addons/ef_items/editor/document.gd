@tool
extends RefCounted
## All mutations use copy-on-write for the affected ability, so undoing a field
## edit doesn't copy the full library. Strings typed in one burst undo together.
const API=preload("res://addons/ef_items/runtime/ability_api.gd")
const Formula=preload("res://addons/ef_items/runtime/formula.gd")
const Tags=API.Tags
const Rules=API.Rules
const SECTIONS=["phases","effects","attributes","tags","events","chains","queries","costs","cues"]
const TYPES={"damage":"伤害","heal":"治疗","add":"加值","multiply":"乘值","set":"赋值","tag":"添加标签","event":"发送事件","custom":"自定义"}
const TARGETS={"self":"自身","target":"目标","area":"范围"}
const STACKING={"refresh":"刷新持续时间","add":"累加层数","independent":"独立计时"}
const TAG_MODES=Tags.MODES
const EVENTS={"listen":"监听","emit":"发出"}
const TITLES={"base":"能力信息","phases":"阶段","effects":"效果","attributes":"属性","tags":"标签","events":"事件","chains":"连锁","queries":"组合条件","costs":"消耗","cues":"表现"}
const GLYPHS={"base":"inspect","phases":"phase","effects":"effect","attributes":"formula","tags":"tag","events":"event","chains":"chain","queries":"filter","costs":"clock","cues":"effect"}
const TABS={"phases":0,"effects":0,"attributes":1,"tags":2,"events":2,"chains":3,"queries":2,"costs":4,"cues":5}
var catalog:Dictionary={"version":1,"abilities":[]}
var path:=API.DEFAULT_PATH
var current:=-1
var section:="base"
var index:=-1
var tab:=0
var issues:Array=[]
var _validation_cache:Dictionary={}
var history:Array=[]
var future:Array=[]
var stamp:=0
var saved_stamp:=0
var _seq:=0
var _coalesce:=""
var _last_edit:=0
var disk_hash:=""
var read_error:=""
var dirty:bool:
	get: return saved_stamp!=stamp
var ability:Dictionary:
	get: return catalog.abilities[current] if current>=0 and current<catalog.abilities.size() else {}
var item:Dictionary:
	get:
		if section=="base": return ability
		return ability[section][index] if has_row(section,index) else {}

func has_row(s:String,i:int) -> bool:
	return s in SECTIONS and i>=0 and i<ability.get(s,[]).size()

func find_id(id:String)->int:
	for i in catalog.abilities.size():
		if catalog.abilities[i].id==id:return i
	return -1

func find_ability(id:String)->Dictionary:
	var i:=find_id(id)
	return catalog.abilities[i] if i>=0 else {}

func select(i:int):
	if i==current or i<0 or i>=catalog.abilities.size():return
	current=i
	tab=0
	if not ability.effects.is_empty(): pick("effects",0)
	elif not ability.phases.is_empty(): pick("phases",0)
	else: pick("base",-1)

func pick(s:String,i:int):
	_coalesce=""
	section=s if has_row(s,i) else "base"
	index=i if section!="base" else -1
	if section in TABS and not (tab==1 and section=="effects"):tab=TABS[section]

func open_catalog(filename:=API.DEFAULT_PATH)->bool:
	path=filename
	var result:=API._load_checked(path,_validation_cache)
	if not result.ok:
		read_error=result.error
		return false
	read_error=""
	disk_hash=FileAccess.get_sha256(path)
	catalog=result.data
	_expand_legacy()
	issues=result.issues
	current=-1
	history.clear()
	future.clear()
	section="base"
	tab=0
	index=-1
	_seq+=1
	saved_stamp=_seq
	stamp=_seq
	select(0)
	return true

func check(immutable:=false)->Array:
	issues=API.Validator.new().check_catalog(catalog,API.VERSION,_validation_cache,immutable)
	return issues

func save(force:=false)->String:
	check()
	if API.has_errors(issues):return "存在未修复的错误，已保留草稿"
	if not force and (not read_error.is_empty() or FileAccess.get_sha256(path)!=disk_hash):
		return "conflict"
	var result:=API.save_catalog(catalog,path)
	if not result.ok:return result.error
	read_error=""
	disk_hash=FileAccess.get_sha256(path)
	saved_stamp=stamp
	_coalesce=""
	return ""

func variables()->Dictionary:
	var vars:={}
	for attr in ability.get("attributes",[]):vars[attr.key]=attr.value
	return vars

func emitted()->Array:
	var keys:=[]
	for e in ability.events:
		if e.mode=="emit" and not e.key in keys:keys.append(e.key)
	for fx in ability.effects:
		if fx.type=="event" and not fx.key in keys:keys.append(fx.key)
	return keys

func phase_name(id:String)->String:
	for p in ability.phases:
		if p.id==id:return p.name
	return id

func snapshot()->Dictionary:
	return {"catalog":catalog,"current":current,"section":section,"index":index,"tab":tab,"stamp":stamp}

func _restore(s:Dictionary):
	catalog=s.catalog
	current=s.current
	section=s.section
	index=s.index
	tab=s.tab
	stamp=s.stamp
	_coalesce=""

func undo():
	if history.is_empty():return
	future.push_back(snapshot())
	_restore(history.pop_back())

func redo():
	if future.is_empty():return
	history.push_back(snapshot())
	_restore(future.pop_back())

func _begin(field:="",clone_current:=true):
	var now:=Time.get_ticks_msec()
	if field=="" or field!=_coalesce or now-_last_edit>750 or future.size()>0:
		history.append(snapshot())
		if history.size()>100:history.pop_front()
	future.clear()
	_last_edit=now
	_coalesce=field
	_seq+=1
	stamp=_seq
	catalog=catalog.duplicate()
	catalog.abilities=catalog.abilities.duplicate()
	if clone_current and current>=0:catalog.abilities[current]=ability.duplicate(true)

func replace(data:Dictionary):
	_begin("",false)
	catalog=data.duplicate(true)
	_expand_legacy()
	current=-1
	index=-1
	section="base"
	tab=0
	select(0)

func _expand_legacy():
	for definition in catalog.abilities:
		for section_name in API.EXTENSIONS:
			if not definition.has(section_name):definition[section_name]=[]

func edit_tag(old:String,key:String,title:String)->String:
	var definitions:Dictionary=catalog.get("tag_dictionary",{}).duplicate()
	if not Tags.valid(key) or title.strip_edges().is_empty():return "请填写有效路径与中文名称"
	if key!=old and Tags.dictionary(catalog).has(key):return "目录中已存在该路径"
	if old!="" and old!=key and (Tags.STANDARD.has(old) or Tags.FAMILIES.has(old)):
		return "通用标签可修改显示名称，路径由标准库维护"
	var updated:Dictionary=catalog.duplicate()
	updated.abilities=catalog.abilities.duplicate()
	if old!="" and old!=key:
		definitions.erase(old)
		for i in catalog.abilities.size():
			var source:Dictionary=catalog.abilities[i]
			for ref in Tags.references(source):
				if ref[0]!=old:continue
				if is_same(source,updated.abilities[i]):updated.abilities[i]=source.duplicate(true)
				var row:Dictionary=updated.abilities[i][ref[1]][ref[2]]
				if ref[4]<0:row[ref[3]]=key
				else:row[ref[3]][ref[4]]=key
	definitions[key]=title.strip_edges()
	updated.tag_dictionary=definitions
	if old!="" and old!=key:
		for issue in API.validate(updated):
			if issue.severity=="error":return issue.message
	_begin("",false)
	catalog=updated
	return ""

func remove_tag(key:String)->bool:
	if not catalog.get("tag_dictionary",{}).has(key):return false
	for a in catalog.abilities:
		for ref in Tags.references(a):
			if ref[0]==key:return false
	_begin("",false)
	catalog.tag_dictionary=catalog.tag_dictionary.duplicate()
	catalog.tag_dictionary.erase(key)
	return true
