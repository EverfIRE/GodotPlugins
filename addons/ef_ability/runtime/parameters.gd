@tool
extends RefCounted
## External addresses are generated from the definition, never stored as a second
## rule table. A binding contains numbers only. Changing the order of phases or
## effects does not change any of their keys.
const LABELS := {"duration":"持续时间","delay":"延迟","interval":"周期间隔","stacks":"层数",
	"magnitude":"强度","amount":"消耗量","chance":"触发概率"}
const NUMERIC := [TYPE_INT,TYPE_FLOAT]
const EMPTY := {}
static var _tokens:=RegEx.create_from_string("(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?|[A-Za-z_][A-Za-z_0-9]*")

static func attribute_key(key:String) -> String:
	if not key.contains("."):return key
	if key.begins_with("phase.") and key.get_slice_count(".")==4 and key.get_slice(".",2)=="attr":
		return key.get_slice(".",3)
	return ""

static func attributes(_ability:Dictionary, overrides:Dictionary, phase_id:="")->Dictionary:
	var values:={}
	var prefix:="phase."+phase_id+".attr."
	for key in overrides:
		if key is String:
			if not key.contains("."):
				if not values.has(key):values[key]=overrides[key]
			elif phase_id!="" and key.begins_with(prefix):
				values[key.trim_prefix(prefix)]=overrides[key]
	return values

static func _entry(name:String,section:String,index:int,field:String,phase:String,value:Variant,formula:="",attr:="")->Dictionary:
	return {"name":name,"section":section,"index":index,"field":field,"phase":phase,
		"default":value,"formula":formula,"attribute":attr}

static func _fields(result:Dictionary,prefix:String,section:String,i:int,row:Dictionary,phase:String,title:String,fields:Array):
	for field in fields:
		var f:String=row.get("formula","") if field in ["magnitude","amount"] else ""
		var value:Variant=row.get(field)
		if field in ["magnitude","amount"]:
			if f.strip_edges()=="":value=1.0
			elif f.is_valid_float():value=f.to_float()
		result[prefix+"."+field]=_entry(title+" · "+LABELS[field],section,i,field,phase,value,f)

static func cue_phase(a:Dictionary,trigger:String,ref:String)->String:
	if trigger in ["phase_start","phase_end"]:return ref
	if trigger=="effect":
		for fx in a.effects:
			if fx.id==ref:return fx.phase
	if trigger=="event":
		# A shared event can originate in several phases. Only infer an
		# unambiguous origin, otherwise the scheduler supplies phase_id.
		var origin:Variant=null
		for r in a.events:
			if r.mode!="emit" or r.key!=ref:continue
			if origin!=null and origin!=r.phase:return ""
			origin=r.phase
		for fx in a.effects:
			if fx.type!="event" or fx.key!=ref:continue
			if origin!=null and origin!=fx.phase:return ""
			origin=fx.phase
		if origin!=null:return origin
	return ""

# v1 costs, cues and links have no row IDs. Use their logical identity, with
# occurrence numbers only between otherwise indistinguishable bindings.
static func _unique(prefix:String,seen:Dictionary)->String:
	var n:int=seen.get(prefix,0)+1
	seen[prefix]=n
	return prefix if n==1 else prefix+"#"+str(n)

static func describe(a:Dictionary)->Dictionary:
	var result:={}
	if a.is_empty():return result
	for i in a.attributes.size():
		var r:Dictionary=a.attributes[i]
		result[r.key]=_entry(r.name,"attributes",i,"value","",r.value,"",r.key)
	for i in a.phases.size():
		var p:Dictionary=a.phases[i]
		var prefix:String="phase."+p.id
		_fields(result,prefix,"phases",i,p,p.id,p.name,["duration"])
		for attr in a.attributes:
			result[prefix+".attr."+attr.key]=_entry(p.name+" · "+attr.name,"phases",i,"attr."+attr.key,p.id,attr.value,"",attr.key)
	for i in a.effects.size():
		var fx:Dictionary=a.effects[i]
		_fields(result,"effect."+fx.id,"effects",i,fx,fx.phase,fx.name,["magnitude","delay","duration","interval","stacks"])
	var seen:={}
	for i in a.get("costs",[]).size():
		var row:Dictionary=a.costs[i]
		var prefix:=_unique("cost."+("@" if row.phase=="" else row.phase)+"."+row.kind+"."+row.key,seen)
		_fields(result,prefix,"costs",i,row,row.phase,row.key,["amount"])
	for i in a.get("cues",[]).size():
		var row:Dictionary=a.cues[i]
		var prefix:=_unique("cue."+row.trigger+":"+row.ref+":"+row.channel+":"+row.key,seen)
		_fields(result,prefix,"cues",i,row,cue_phase(a,row.trigger,row.ref),row.key,["magnitude","delay","duration"])
	for i in a.chains.size():
		var row:Dictionary=a.chains[i]
		var prefix:=_unique("chain."+row.event+":"+row.to,seen)
		_fields(result,prefix,"chains",i,row,cue_phase(a,"event",row.event),row.event+" → "+row.to,["chance","delay"])
	return result

static func _problem(a:Dictionary,info:Dictionary,v:Variant)->String:
	if typeof(v) not in NUMERIC or not is_finite(v):return "须为有限数值"
	match info.field:
		"duration","delay","interval":
			if v<0:return "时间不能为负"
		"stacks":
			if v<1 or floor(v)!=v or v>9007199254740991:return "层数须为可精确表示的正整数"
		"chance":
			if v<0 or v>1:return "概率须在 0 和 1 之间"
		"amount":
			if v<0:return "消耗须为非负数"
			if a.costs[info.index].kind=="stack" and (floor(v)!=v or v>9007199254740991):return "消耗层数须为整数"
	return ""

static func check(a:Dictionary,overrides:Dictionary)->String:
	if overrides.is_empty():return ""
	for key in overrides:
		if not key is String or key.contains("."):return compile_inputs(a,overrides,describe(a)).get("error","")
		if typeof(overrides[key]) not in NUMERIC or not is_finite(overrides[key]):return key+" · 须为有限数值"
		var found:=false
		for attr in a.get("attributes",[]):
			if attr.key==key:found=true;break
		if not found:return "未知能力参数 · "+key
	return ""

## Compile only fields actually supplied. Row indices are private to this catalog
## revision. Global and phase values are formula inputs, not actor pool balances.
static func compile_inputs(a:Dictionary,overrides:Dictionary,schema:Dictionary)->Dictionary:
	var output:={"values":{},"locals":{},"scoped":{},"times":{},"effects":{},"costs":{},"cues":{},"chains":{}}
	for key in overrides:
		if not key is String or not schema.has(key):return {"error":"未知能力参数 · "+str(key)}
		var info:Dictionary=schema[key]
		var v:Variant=overrides[key]
		var issue:=_problem(a,info,v)
		if issue!="":return {"error":key+" · "+issue}
		match info.section:
			"attributes":output.values[key]=v
			"phases":
				if info.field=="duration":
					output.times[info.index]=v
				else:
					if not output.locals.has(info.phase):output.locals[info.phase]={}
					output.locals[info.phase][info.attribute]=v
			"costs":output.costs[info.index]=v
			_:
				var rows:Dictionary=output[info.section]
				if not rows.has(info.index):rows[info.index]={}
				rows[info.index][info.field]=v
	for i in output.effects:
		var row:Dictionary=a.effects[i]
		var patch:Dictionary=output.effects[i]
		if patch.get("interval",row.interval)>0 and patch.get("duration",row.duration)==0:
			return {"error":"周期效果需设置持续时间 · "+row.id}
	for phase in output.locals:
		output.scoped[phase]=output.values.merged(output.locals[phase],true)
	return output

static func apply(a:Dictionary,overrides:Dictionary)->Dictionary:
	if overrides.is_empty():return a.duplicate(true)
	var compiled:=compile_inputs(a,overrides,describe(a))
	if compiled.has("error"):return {}
	return materialize(a,compiled)

static func _literal(value:Variant)->String:
	return JSON.stringify(value,"",false,true)

# Tokenize numeric literals including their exponents, identifier tokens and calls.
# Never replace "atk" inside "atk_bonus", "e" in 1e-4 or a function name.
static func _substitute(source:String,locals:Dictionary,live:Dictionary,pattern:RegEx)->String:
	if source=="" or locals.is_empty():return source
	var pos:=0
	var result:=""
	for token in pattern.search_all(source):
		var name:String=token.get_string()
		if not locals.has(name) or live.has(name):continue
		if source.substr(token.get_end()).lstrip(" \t\r\n").begins_with("("):continue
		result+=source.substr(pos,token.get_start()-pos)+"("+_literal(locals[name])+")"
		pos=token.get_end()
	return result+source.substr(pos) if pos>0 else source

## Only needed for human-readable previews, external handles and host scheduling.
## Real-time spec/cost/cue lookups use the compiled numeric slots directly.
static func materialize(a:Dictionary,p:Dictionary,live:Dictionary=EMPTY)->Dictionary:
	var out:=a.duplicate(true)
	for r in out.attributes:
		if p.values.has(r.key):r.value=p.values[r.key]
	for i in p.times:out.phases[i].duration=p.times[i]
	for i in p.costs:out.costs[i].formula=_literal(p.costs[i])
	for section in ["effects","cues","chains"]:
		for i in p[section]:
			for key in p[section][i]:
				var v:Variant=p[section][i][key]
				if key=="magnitude":out[section][i].formula=_literal(v)
				else:out[section][i][key]=v
	if not p.locals.is_empty():
		for section in ["phases","effects","events","costs","cues","chains"]:
			for r in out.get(section,[]):
				var phase:String=r.get("phase","")
				if section=="phases":phase=r.id
				if section=="cues":phase=cue_phase(a,r.trigger,r.ref)
				if section=="chains":phase=cue_phase(a,"event",r.event)
				if not p.locals.has(phase):continue
				var locals:Dictionary=p.locals[phase]
				for key in ["condition","formula"]:
					if r.has(key):r[key]=_substitute(r[key],locals,live,_tokens)
	return out
