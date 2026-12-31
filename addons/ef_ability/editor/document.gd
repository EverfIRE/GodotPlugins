@tool
extends RefCounted
## All mutations use copy-on-write for the affected ability, so undoing a field
## edit doesn't copy the full library. Strings typed in one burst undo together.
const API=preload("res://addons/ef_ability/runtime/ability_api.gd")
const Formula=preload("res://addons/ef_ability/runtime/formula.gd")
const Tags=API.Tags
const TagEdit=preload("tag_edit.gd")
const Registry=preload("tag_registry.gd")
const Migration=preload("tag_migration.gd")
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
## Optional project adapter. Standalone editing never loads host catalogs.
var tag_guard:Callable
var tag_project:Callable
var tag_refresh:Callable
var _saved_catalog:Dictionary={}
var _published_index:Dictionary={}
var _reference_cache:Dictionary={}
var _reference_stamp:=-1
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
	_mark_published()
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
	var tag_error:=registration_error()
	if not tag_error.is_empty():return tag_error
	if tag_guard.is_valid() and not _saved_catalog.is_empty():
		var before:=_saved_catalog
		if force and FileAccess.get_sha256(path)!=disk_hash:
			var latest:=API.load_catalog(path)
			if not latest.ok:return "无法核对磁盘上的标签引用，草稿已保留"
			before=latest.data
		var removed:=TagEdit.removed_paths(before,catalog)
		if not removed.is_empty():
			var blocked:Array=tag_guard.call(before,catalog,removed)
			if not blocked.is_empty():return "外部标签引用将失效 · "+"\n".join(blocked)
	var result:=API.save_catalog(catalog,path)
	if not result.ok:return result.error
	_mark_published()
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

func _mark_published():
	_saved_catalog=catalog
	_published_index=Registry.index(catalog)
	reset_tag_refs()

func tag_report(data:Dictionary={})->Dictionary:
	return Registry.report(catalog if data.is_empty() else data,_published_index,_saved_catalog.get("tag_dictionary",{}))

func unregistered_tags()->Dictionary:
	return tag_report().missing

func registration_error(data:Dictionary={})->String:
	var report:=tag_report(data)
	if not report.invalid.is_empty():return report.invalid.values().front()
	if not report.required.is_empty():return "请先登记新增标签或事件 · "+"、".join(report.required.keys())
	return ""

func register_tags(entries:Dictionary)->String:
	if entries.is_empty():return ""
	var defs:Dictionary=catalog.get("tag_dictionary",{}).duplicate()
	var events:Dictionary=Registry.index(catalog).events
	for key in entries:
		if not Tags.valid(key) or not entries[key] is String or entries[key].strip_edges().is_empty():
			return "请填写有效路径与显示名称"
		if Registry.declared(key,defs):return "路径已经登记 · "+key
		var message:=Registry.event_error(key,events.has(key),_published_index)
		if not message.is_empty():return message
		defs[key]=entries[key].strip_edges()
	_begin("",false)
	catalog["tag_dictionary"]=defs
	return ""

func reset_tag_refs():
	_reference_cache.clear()
	_reference_stamp=stamp
	if tag_refresh.is_valid():tag_refresh.call([])

func external_tag_refs(key:String)->Array:
	if key=="" or not tag_project.is_valid():return []
	if stamp!=_reference_stamp:reset_tag_refs()
	if not _reference_cache.has(key):
		var info:Dictionary=tag_project.call(catalog,catalog,key,"")
		var refs:Array=info.get("refs",[]).duplicate()
		if info.get("error","")!="":refs.append({"label":info.error,"open":Callable()})
		_reference_cache[key]=refs
	return _reference_cache[key]

func _tag_plan(old:String,key:String,title:String,remove:bool)->Dictionary:
	var plan:=TagEdit.prepare(catalog,old,key,title,remove,TITLES)
	plan.merge({"migration":false,"files":[],"diff":[],"token":""})
	# Two unused paths can have the same empty impact list.
	plan.operation=[old,key,title,remove]
	plan.external_checked=false
	if remove and not plan.references.is_empty() and tag_guard.is_valid():
		# Show both kinds of dependency even when local usage already blocks removal.
		plan.external=tag_guard.call(catalog,catalog,[old])
		plan.external_checked=true
	if plan.error!="":return plan
	if not remove and old!=key:
		var is_event:bool=old!="" and Registry.index(catalog).events.has(old)
		plan.error=Registry.event_error(key,is_event,_published_index)
		if plan.error!="":return plan
	if old=="" or (not remove and old==key):return plan
	if not remove:
		# Reuse only untouched copy-on-write rows. Keep preview entries out
		# of the document cache. Saving always revalidates the entire file.
		var cache:=_validation_cache.duplicate()
		for issue in API.Validator.new().check_catalog(plan.updated,API.VERSION,cache,true):
			if issue.severity=="error":
				plan.error=issue.message
				return plan
	if not remove and tag_project.is_valid():
		Migration.review(self,plan,old,key)
	elif tag_guard.is_valid():
		plan.external=tag_guard.call(catalog,plan.updated,[old])
		plan.external_checked=true
		if not plan.external.is_empty():plan.error="外部引用将失效，请先处理依赖"
	return plan

func preview_tag(old:String,key:String,title:String,remove:=false)->Dictionary:
	return Migration.public_plan(_tag_plan(old,key,title,remove))

func commit_tag_migration(old:String,key:String,title:String,previous:Dictionary)->Dictionary:
	return Migration.submit(self,_tag_plan(old,key,title,false),previous)

## Recheck external readers once, immediately before applying this exact plan.
func confirm_tag(old:String,key:String,title:String,remove:bool,previous:Dictionary)->Dictionary:
	var plan:=_tag_plan(old,key,title,remove)
	var impact:=Migration.public_plan(plan)
	if impact.error!="" or impact.migration or previous!=impact:return impact
	_apply_tag(plan)
	return {}

func _apply_tag(plan:Dictionary)->String:
	if plan.error!="":return plan.error
	if plan.migration:return "请在标签字典预览跨库迁移，逐项确认后提交"
	if plan.updated.get("tag_dictionary",{})==catalog.get("tag_dictionary",{}):return ""
	_begin("",false)
	catalog=plan.updated
	return ""

func edit_tag(old:String,key:String,title:String)->String:
	return _apply_tag(_tag_plan(old,key,title,false))

func remove_tag(key:String)->bool:
	return _apply_tag(_tag_plan(key,"","",true))==""

func unique(prefix:String,rows:Array,key:String)->String:
	var set0:={}
	for r in rows:set0[r[key]]=true
	if not set0.has(prefix):return prefix
	var i:=2
	while set0.has(prefix+"_"+str(i)):i+=1
	return prefix+"_"+str(i)

func create(id:String,title:String,source:Dictionary={}):
	_begin("",false)
	var a:=API.empty_ability(id,title) if source.is_empty() else source.duplicate(true)
	for section_name in API.EXTENSIONS:
		if not a.has(section_name):a[section_name]=[]
	for ch in a.chains:
		if ch.to==a.id:ch.to=id
	a.id=id
	a.name=title
	catalog.abilities.append(a)
	select(catalog.abilities.size()-1)
	pick("base",-1)

func refs_to(id:String)->int:
	var count:=0
	for a in catalog.abilities:
		if a.id==id:continue
		for ch in a.chains:
			if ch.to==id:count+=1
	return count

func remove_ability():
	if current<0:return
	var key:String=ability.id
	_begin("",false)
	catalog.abilities.remove_at(current)
	for j in catalog.abilities.size():
		var a:Dictionary=catalog.abilities[j]
		var kept:Array=a.chains.filter(func(ch):return ch.to!=key)
		if kept.size()!=a.chains.size():
			catalog.abilities[j]=a.duplicate(true)
			catalog.abilities[j].chains=kept.duplicate(true)
	var next:=mini(current,catalog.abilities.size()-1)
	current=-1
	pick("base",-1)
	select(next)

func add(s:String,phase:="",target:="",mode:=""):
	_begin()
	var a:=ability
	if s=="effects" and a.phases.is_empty():
		a.phases.append({"id":"main","name":"执行","duration":0.5,"condition":""})
	if phase=="" and a.phases.size()>0:
		phase=item.id if section=="phases" else (item.phase if section=="effects" else a.phases.back().id)
	var row:Dictionary
	match s:
		"phases":
			row={"id":unique("stage",a.phases,"id"),"name":"新阶段","duration":0.5,"condition":""}
		"effects":
			if a.attributes.is_empty():a.attributes.append({"key":"hp","name":"生命值","value":100.0})
			var key:String="hp" if variables().has("hp") else a.attributes.front().key
			row={"id":unique("effect",a.effects,"id"),"name":"新效果","phase":phase,"type":"damage","target":"target","key":key,"delay":0.0,"duration":0.0,"interval":0.0,"condition":"","formula":"10","stacks":1,"stacking":"refresh"}
		"attributes":row={"key":unique("param",a.attributes,"key"),"name":"新属性","value":1.0}
		"tags":row={"key":unique("State.New",a.tags,"key"),"mode":mode if mode!="" else "owned"}
		"events":row={"key":unique("Event.Ability.Trigger",a.events,"key"),"mode":mode if mode!="" else "emit","phase":"","condition":""}
		"queries":
			row={"scope":"owner","op":"none","match":"tree","keys":["State.Dead"]}
		"costs":
			row={"kind":"attribute","key":"","phase":"","formula":"10","condition":""}
			_init_cost(row,mode if mode!="" else "attribute")
		"cues":
			row={"key":"GameplayCue.FX.Cast","channel":"vfx","binding":"fx.cast","trigger":"activate","ref":"",
				"target":"self","socket":"","delay":0.0,"duration":0.0,"formula":"1","condition":""}
			if mode!="":
				row.trigger=mode
				row.ref=phase
		"chains":
			if emitted().is_empty():a.events.append({"key":"Event.Ability.Complete","mode":"emit","phase":"","condition":""})
			row={"event":mode if mode!="" else emitted()[0],"to":target,"delay":0.0,"chance":1.0,"condition":""}
	a[s].append(row)
	pick(s,a[s].size()-1)

func _init_cost(row:Dictionary,kind:String):
	row.kind=kind
	match kind:
		"attribute":
			if ability.attributes.is_empty():ability.attributes.append({"key":"energy","name":"能量","value":100.0})
			row.key="energy" if variables().has("energy") else ability.attributes.front().key
		"stack":
			row.key="Status.Stack.Charge"
			row.formula="1"
		"cooldown":
			row.key=unique("Cooldown.Global",ability.costs,"key")
			row.formula="3"

func clone_row():
	if section=="base":return
	_begin()
	var dup:=item.duplicate(true)
	var rows:Array=ability[section]
	if dup.has("id"):dup.id=unique(dup.id,rows,"id")
	elif dup.has("key") and section not in ["costs","cues"]:dup.key=unique(dup.key,rows,"key")
	if dup.has("name"):dup.name+=" 副本"
	rows.insert(index+1,dup)
	pick(section,index+1)

func remove_row():
	if section=="base":return
	_begin()
	var rows:Array=ability[section]
	var old:=item
	rows.remove_at(index)
	if section=="phases":
		var replacement:String=rows[mini(index,rows.size()-1)].id if rows.size()>0 else ""
		for fx in ability.effects:
			if fx.phase==old.id:fx.phase=replacement
		for ev in ability.events:
			if ev.phase==old.id:ev.phase=""
		for cost in ability.costs:
			if cost.phase==old.id:cost.phase=replacement
		for cue in ability.cues:
			if cue.trigger in ["phase_start","phase_end"] and cue.ref==old.id:
				cue.ref=replacement
				if replacement=="":cue.trigger="activate"
	pick(section,mini(index,rows.size()-1))

func adjacent(direction:int)->int:
	if section=="base":return -1
	var next:=index+direction
	while has_row(section,next):
		if section!="effects" or tab!=0 or ability.effects[next].phase==item.phase:return next
		next+=direction
	return -1

func move(s:String,from:int,to:int,match_phase:=false):
	if not has_row(s,from) or not has_row(s,to) or from==to:return
	_begin()
	var rows:Array=ability[s]
	if match_phase and s=="effects" and tab==0:rows[from].phase=rows[to].phase
	var r=rows.pop_at(from)
	rows.insert(to,r)
	pick(s,to)

func change(field:String,value,typing:=false):
	if item.is_empty() or item.get(field)==value:return
	_begin(str(current,section,index,field) if typing else "")
	var old=item[field]
	item[field]=value
	if section=="costs" and field=="kind":_init_cost(item,value)
	if section=="cues" and field=="trigger":
		item.ref=""
		if value in ["phase_start","phase_end"] and not ability.phases.is_empty():item.ref=ability.phases.front().id
		if value=="effect" and not ability.effects.is_empty():item.ref=ability.effects.front().id
		if value=="event" and not emitted().is_empty():item.ref=emitted().front()
	if section=="effects" and field=="type" and old!=value:
		if value in ["tag","event","custom"]:
			item.key={"tag":"State.New","event":"Event.Ability.Trigger","custom":"Custom.Apply"}[value]
		elif old in ["tag","event","custom"]:
			if ability.attributes.is_empty():ability.attributes.append({"key":"hp","name":"生命值","value":100.0})
			item.key=ability.attributes[0].key
			if item.formula=="":item.formula="1"
	if field=="id" and section=="base":
		for j in catalog.abilities.size():
			var a:Dictionary=catalog.abilities[j]
			for k in a.chains.size():
				if a.chains[k].to==old:
					if j!=current and is_same(a,catalog.abilities[j]):catalog.abilities[j]=a.duplicate(true)
					catalog.abilities[j].chains[k].to=value
	if field=="id" and section=="phases":
		for r in ability.effects+ability.events+ability.costs:
			if r.phase==old:r.phase=value
		for cue in ability.cues:
			if cue.trigger in ["phase_start","phase_end"] and cue.ref==old:cue.ref=value
	if field=="id" and section=="effects":
		for cue in ability.cues:
			if cue.trigger=="effect" and cue.ref==old:cue.ref=value
	if field!="key":return
	if section=="attributes":
		var regex:=RegEx.create_from_string("\\b"+old+"\\b(?!\\s*\\()")
		for r in ability.effects+ability.phases+ability.chains+ability.events+ability.costs+ability.cues:
			for k in ["condition","formula"]:
				if r.has(k):r[k]=regex.sub(r[k],value,true)
		for fx in ability.effects:
			if fx.type not in ["event","tag","custom"] and fx.key==old:fx.key=value
		for cost in ability.costs:
			if cost.kind=="attribute" and cost.key==old:cost.key=value
	if (section=="events" and item.mode=="emit") or (section=="effects" and item.type=="event"):
		if old not in emitted():
			for ch in ability.chains:
				if ch.event==old:ch.event=value
			for cue in ability.cues:
				if cue.trigger=="event" and cue.ref==old:cue.ref=value
	if section=="tags":
		for fx in ability.effects:
			if fx.type=="tag" and fx.key==old:fx.key=value
