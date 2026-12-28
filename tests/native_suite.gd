extends RefCounted
## Also used by the isolated Windows and Android export smoke tests.
const API=preload("res://addons/ef_ability/runtime/ability_api.gd")
var checks := 0
var failures := 0
var left := API.new(false)
var right := API.new()
var finished := false

func check(valid:bool,info:String):
	checks+=1
	if not valid:
		failures+=1
		if failures<=12: push_error("Native parity failed: "+info)

func same(a,b,info:String):
	if a==b:
		check(true,info)
	else:
		check(false,info+" expected "+str(a).left(390)+" got "+str(b).left(390))

func fixture() -> Dictionary:
	var a:=API.empty_ability("test.primary","原生判定")
	a.attributes=[{"key":"power","name":"力量","value":8},{"key":"mana","name":"法力","value":24.0}]
	a.tags=[
		{"mode":"owned","key":"Ability.Active.Child"},{"mode":"grant","key":"State.Casting"},
		{"mode":"cancel","key":"Ability.Channel"},{"mode":"block_ability","key":"Ability.Defense"},
		{"mode":"require","key":"State.Ready"},{"mode":"block","key":"State.Stun"},
		{"mode":"source_require","key":"Source.Skill"},{"mode":"source_block","key":"Source.Forbidden"},
		{"mode":"target_require","key":"Target.Hostile"},{"mode":"target_block","key":"State.Dead"}]
	a.queries=[{"scope":"source","op":"any","match":"exact","keys":["Source.Skill","Source.Weapon"]},
		{"scope":"target","op":"none","match":"tree","keys":["State.Immune","State.Hidden"]},
		{"scope":"owner","op":"all","match":"tree","keys":["State","Status.Stack"]}]
	a.events=[{"phase":"","key":"Event.A","mode":"listen","condition":""},{"phase":"main","key":"Event.A","mode":"listen","condition":"power>2"},
		{"phase":"main","key":"Event.B","mode":"emit","condition":"true"}]
	a.chains=[{"to":"test.legacy","chance":0.5,"delay":0.1,"condition":"power>0","event":"Event.B"}]
	a.costs=[
		{"kind":"attribute","phase":"","key":"mana","formula":"power+1","condition":""},
		{"kind":"attribute","phase":"","key":"mana","formula":"mana*0.25","condition":"power > 0"},
		{"kind":"stack","phase":"","key":"Status.Stack.X","formula":"power/4","condition":""},
		{"kind":"cooldown","phase":"","key":"Cooldown.Group","formula":"2.5","condition":""},
		{"kind":"attribute","phase":"main","key":"mana","formula":"8/power","condition":"true"}]
	var effect:={"id":"first","name":"施加","phase":"main","type":"damage","key":"mana","target":"target",
		"delay":0.01,"duration":3,"interval":0.5,"stacking":"add","stacks":3,"condition":"power != 0","formula":"max(2, 8/power)"}
	a.effects=[effect,effect.merged({"id":"second","type":"tag","key":"State.Burn","condition":"","formula":""},true)]
	var cue:={"trigger":"activate","ref":"","key":"GameplayCue.FX.Test","channel":"vfx","socket":"Hand","target":"self",
		"duration":2,"delay":0.25,"binding":"fx.test","formula":"if(power>0,power,1/0)","condition":"power>=0"}
	a.cues=[cue,cue.merged({"delay":0.1,"duration":0,"channel":"audio"},true),
		cue.merged({"delay":0.1,"duration":0.15,"channel":"animation"},true)]
	var b:=API.empty_ability("test.legacy","旧格式")
	b.tags=[{"mode":"owned","key":"Ability.Active.Second"}]
	for k in API.EXTENSIONS:b.erase(k)
	return {"version":1,"abilities":[a,b]}

func compare_catalog(data:Dictionary):
	var l:=left.configure(data)
	var r:=right.configure(data)
	check(not API.has_errors(l) and not API.has_errors(r),"valid catalog "+str(l).left(150))
	check(left.backend()=="gdscript" and right.backend()=="cpp","native class active")
	same(left.list_ids(),right.list_ids(),"ids")
	same(left.snapshot(),right.snapshot(),"snapshot")
	same(left.tag_dictionary(),right.tag_dictionary(),"dictionary")
	for id in left.list_ids():
		var a:=left.get_ability(id)
		same(a,right.get_ability(id),"definition")
		for row in a.tags:
			for exact in [true,false]:
				for key in [row.key,row.key.get_slice(".",0)]:
					same(left.ids_with_tag(key,row.mode,exact),right.ids_with_tag(key,row.mode,exact),"tag "+key)
		for row in a.events:
			same(left.listeners_for(row.key),right.listeners_for(row.key),"listen")
			same(left.chains_for(id,row.key),right.chains_for(id,row.key),"chains")
		for index in range(-1,a.effects.size()+1):
			same(left.effect_spec(id,index),right.effect_spec(id,index),"effect")
		for phase in a.phases:
			same(left.plan_activation(id,{},phase.id),right.plan_activation(id,{},phase.id),"phase")
		same(left.plan_activation(id),right.plan_activation(id),"plan")
		for cue in a.get("cues",[]):
			same(left.cue_packets(id,cue.trigger,cue.ref),right.cue_packets(id,cue.trigger,cue.ref),"cue "+cue.key)

func run():
	compare_catalog(fixture())
	if right.backend()!="cpp":
		push_error("GDExtension missing, native execution required")
		return
	var id:="test.primary"
	var ctx:={"attributes":{"power":8},"stacks":{"Status.Stack.X":3},"cooldowns":{},
		"tags":PackedStringArray(["State.Ready.Child"]),"source_tags":{"Source.Skill":true},
		"target_tags":["Target.Hostile.NPC"],"active_tags":["Ability.Channel.Two","Ability.Channel.One","Ability.Channel.Two"],
		"source_id":"origin","source_type":"Source.Skill","target_id":31,"instance":"p1","payload":{"nested":[1]}}
	var inputs:=[{},{"tags":["State.Ready","State.Stun.Child"]},{"tags":["State.Ready2"]},{"source_tags":[]},
		{"source_tags":["Source.Skill.A"]},{"source_tags":["Source.Skill","Source.Forbidden"]},
		{"target_tags":["Target.Hostile","State.Dead"]},{"target_tags":["Target.Hostile","State.Immune.Fire"]},
		{"target_tags":["Target.Ally"]},{"blocked_tags":["Ability"]},{"tags":null},{"tags":["a..b"]},
		{"tags":[1]},{"tags":["x".repeat(257)]},{"stacks":{"Status.Stack.X":0}},{"stacks":{"Status.Stack.X":1}},
		{"stacks":{"Status.Stack.X":1.5}},{"stacks":{"Status.Stack.X":-1}},{"stacks":[]},{"attributes":null},
		{"attributes":{"mana":-1}},{"attributes":{"mana":9}},{"attributes":{"power":0}},
		{"attributes":{"power":3}},{"attributes":{"power":-2}},{"attributes":{"power":INF}},
		{"cooldowns":{"Cooldown.Group":1.25}},{"cooldowns":{"Cooldown.A":-1}},{"cooldowns":42},{"payload":"bad"}]
	for extra in inputs:
		var current:=ctx.merged(extra,true)
		for phase in ["","main","missing"]:
			same(left.plan_activation(id,current,phase),right.plan_activation(id,current,phase),"plan "+str(extra)+phase)
		for trigger in ["activate","unknown","finish"]:
			same(left.cue_packets(id,trigger,"",current),right.cue_packets(id,trigger,"",current),"cue "+str(extra))
		same(left.effect_spec(id,0,current),right.effect_spec(id,0,current),"spec "+str(extra))
	check(right.plan_activation(id,ctx).ok,"valid activation")
	var result:=right.plan_activation(id,ctx)
	check(result.state.attributes.mana==9 and result.state.cooldowns["Cooldown.Group"]==2.5,"cost batch")
	result.state.stacks.clear()
	result.changes[0].amount=0
	var packets:Array=right.cue_packets(id,"activate","",ctx).packets
	packets[0].payload.nested[0]=7
	check(packets[1].payload.nested[0]==1 and ctx.payload.nested[0]==1 and ctx.stacks["Status.Stack.X"]==3,"private copies")
	same(left.plan_activation(id,ctx),right.plan_activation(id,ctx),"immutable templates")
	var reference:=right.make_reference(id,"Source.Skill","test",{"power":4})
	same(left.resolve_reference(reference,ctx),right.resolve_reference(reference,ctx),"external source")
	for expr in ["-2^2+2^3^2","2^-3","4/2/2","power%3","1.e2-.5+2e-1","if(0,sqrt(-1),if(true,power,1/0))",
		"1/0","power % 0","pow(1e200,2)","clamp(1,2,1)","2^2000","sqrt(-1)","true and not power==8 or 0",
		"1 || sqrt(-1)","false && 1/0","!0 && (mana>=0)","abs(-2)+floor(1.5)+ceil(1.5)+round(-1.5)",
		"sign(-0.5)*sqrt(81)+lerp(0,100,.9)","clamp(min(3,4),1,max(2,8))","power!=0 and 24/power>1",
		"max("+("2,".repeat(100))+"4)","unknown","3.2.0","1+","invalid(1)","1#"]:
		for value in [-3,0,8]:
			same(left.evaluate(id,expr,{"power":value}),right.evaluate(id,expr,{"power":value}),expr)
	for i in 100:
		var expr:="if(power != 0 && %d > 15, max(0, %d/power - 0.25*mana), abs(power-2)) + 2^3^2"%[i,i]
		same(left.evaluate(id,expr,{"power":i%6}),right.evaluate(id,expr,{"power":i%6}),expr)
	check(API.has_errors(right.configure({"version":1,"abilities":[{}]})) and right.backend()=="cpp","reject broken replacement")
	same(left.plan_activation(id,ctx),right.plan_activation(id,ctx),"previous index retained")
	var data:=API.load_catalog()
	check(data.ok,"published data")
	if data.ok: compare_catalog(data.data)
	compare_catalog({"version":1,"abilities":[]})
	same(left.plan_activation(id),right.plan_activation(id),"old IDs removed")
	same(left.cue_packets(id,"activate"),right.cue_packets(id,"activate"),"old cues removed")
	finished=true
