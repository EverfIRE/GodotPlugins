@tool
extends RefCounted
## Keep editable inputs, RNG and batch snapshots independent of the host game.
const Art=preload("../items/art.gd")
const S=Art.S
const API=preload("../../runtime/loot_api.gd")
var host
var seed_text:="12345"
var trials:=10000
var report:={}
var single:={}
var worker:=Thread.new()
var _generation:=0
var _pending:=-1
var _api:API
var _running_api:API
var _items:Dictionary
var _id:String
var _body:VBoxContainer
var _result:VBoxContainer
var _seed:LineEdit
var _run:Button
var _limit:=0
var _page:=0
const PAGE_SIZE:=24

func invalidate():
	_generation+=1
	report={}
	single={}
	_page=0
	_api=null

func build(owner_view,parent:VBoxContainer):
	host=owner_view
	_body=parent
	var pool:Dictionary=host.doc.pool()
	if not host.issue.is_empty():
		S.note(parent,host.issue.message,S.RED)
		S.btn(parent,"定位并修复","inspect",host.locate_issue,"","tint")
		return
	_id=pool.id
	_items=host.item_index
	_api=API.new()
	var issues:=_api.configure({"version":1,"pools":[pool]},_items)
	if not issues.is_empty():S.note(parent,issues.front().message,S.RED);return
	_limit=_api.max_trials(_id)
	trials=mini(trials,_limit)
	var bar:=S.row(parent,6)
	S.label(bar,"种子",13,S.SUB)
	_seed=S.entry(bar,seed_text,"整数",true)
	_seed.name="LootSeed"
	_seed.text_changed.connect(_change_seed)
	S.btn(bar,"","repeat",_random_seed,"换一个随机种子","tint",S.ACCENT,30)
	S.btn(bar,"试抽一次","play",_once,"相同种子和配置会产生相同的首抽","outline").name="RollOnce"
	var line:=S.row(parent,6)
	var opts:={}
	for n in [100,1000,10000,100000]:
		if n<=_limit:opts[str(n)]="%d 次"%n
	if not opts.has(str(_limit)):opts[str(_limit)]="%d 次"%_limit
	if not opts.has(str(trials)):trials=mini(10000,_limit)
	var selector:=S.btn(line,opts[str(trials)],"down",Callable(),"批量模拟次数","outline")
	selector.icon_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	S.fill(selector)
	selector.pressed.connect(func():host.ui.choices(selector,opts,func(k):
		selector.text=opts[k]
		trials=k.to_int()
		report={}
		_render(),str(trials)))
	_run=S.btn(line,"批量模拟","event",_batch,"只统计掉落结果，不发放物品","primary")
	_run.name="SimulateLoot"
	_run.disabled=worker.is_started()
	S.line(parent)
	_result=S.col(parent,9)
	_render()

func _random_seed():
	var rng:=RandomNumberGenerator.new()
	rng.randomize()
	_seed.text=str(rng.randi())
	_change_seed(_seed.text)

func _change_seed(text:String):
	_generation+=1
	seed_text=text
	single={}
	report={}
	_seed.add_theme_color_override("font_color",S.INK if text.is_valid_int() else S.RED)
	_render()

func _valid()->bool:
	if seed_text.is_valid_int():return true
	host.notify_user("请输入有效的整数种子",S.RED)
	host.ui.focus(_seed)
	return false

func _once():
	if not _valid():return
	single=_api.plan_drop(_id,seed_text.to_int())
	_render()

func _batch():
	if worker.is_started() or not _valid():return
	_run.disabled=true
	_run.text="模拟中…"
	_pending=_generation
	report={}
	_running_api=_api
	var err:=worker.start(_running_api.simulate.bind(_id,seed_text.to_int(),trials))
	if err!=OK:
		_run.disabled=false
		_run.text="批量模拟"
		host.notify_user("无法启动后台模拟",S.RED)
	else:host.set_process(true)

func poll()->bool:
	if worker.is_alive():return true
	if not worker.is_started():return false
	var result:Dictionary=worker.wait_to_finish()
	_running_api=null
	if _pending==_generation and result.get("trials",0)==trials:report=result
	if not result.get("ok",false):host.notify_user(result.get("error","模拟失败"),S.RED)
	if is_instance_valid(_run) and _run.is_inside_tree():
		_run.disabled=false
		_run.text="批量模拟"
		_render()
	return false

func dispose():
	if worker.is_started():worker.wait_to_finish()

static func percent(value:float)->String:
	if value>0 and value<.0001:return "<0.0001%"
	if value<100 and value>99.9999:return ">99.9999%"
	return S.dec(value,4)+"%"

static func expected_count(value:float)->String:
	return "<0.00001" if value>0 and value<.00001 else S.dec(value,5)

func _cell(line:Control,text:String,color:Color)->Label:
	var t:=S.cut(S.label(line,text,13,color,false,true))
	t.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT
	t.mouse_filter=Control.MOUSE_FILTER_PASS
	t.tooltip_text=text
	return t

func _row(title:String,odds:float,expected:String,actual:String,item:Dictionary={}):
	var box:=S.col(_result,4)
	var line:=S.row(box,3)
	var color:Color=Art.COLORS.get(item.get("rarity",""),S.SUB)
	var icon:=S.icon(line,"minus",S.FAINT,20)
	if not item.is_empty():
		icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.custom_minimum_size=Vector2(20,20)
		icon.texture=Art.texture(item.icon)
	var label:=S.cut(S.label(line,title,13,color,true))
	label.size_flags_stretch_ratio=1.45
	label.mouse_filter=Control.MOUSE_FILTER_PASS
	label.tooltip_text=title+"  "+item.get("id","")
	_cell(line,percent(odds),S.INK)
	_cell(line,actual,S.GOLD)
	_cell(line,expected,S.ACCENT)
	var strip:=Control.new()
	strip.custom_minimum_size.y=4
	strip.draw.connect(func():
		strip.draw_style_box(S.box(S.EDGE,2),Rect2(Vector2.ZERO,strip.size))
		if odds>0:strip.draw_style_box(S.box(color,2),Rect2(0,0,maxf(2,strip.size.x*odds/100),4)))
	box.add_child(strip)

func _render():
	S.clear(_result)
	if not single.is_empty():
		var result:=S.col(S.panel(_result,S.CARD,11,9,7),5)
		S.label(result,"单次结果  ·  "+seed_text,13,S.ACCENT,true)
		if single.drops.is_empty():
			S.note(result,"本次没有命中物品" if single.triggered else "本次未触发掉落池")
		else:
			var names:=[]
			for d in single.drops:names.append("%s × %d"%[_items[d.item_id].name,d.count])
			S.note(result,"、".join(names),S.INK)
	var analysis:Dictionary=host.analysis
	if analysis.is_empty():return
	var summary:=S.row(_result)
	S.cut(S.label(summary,"掉落分布",15,S.INK,true))
	S.label(summary,"模拟 %d 次"%report.trials if not report.is_empty() else "每次开启",12,S.SUB)
	var heading:=S.row(_result,3)
	S.gap(heading,20,1)
	S.cut(S.label(heading,"物品",12,S.SUB)).size_flags_stretch_ratio=1.45
	for caption in ["理论率","实测率","期望件数"]:_cell(heading,caption,S.SUB)
	var actual:="—" if report.is_empty() else percent(100.0*report.empty/report.trials)
	_row("空掉落",analysis.empty,"—",actual)
	var ids:Array=analysis.items.keys()
	ids.sort_custom(func(a,b):return analysis.items[a].chance>analysis.items[b].chance)
	var offset:=_page*PAGE_SIZE
	for i in range(offset,mini(offset+PAGE_SIZE,ids.size())):
		var id:String=ids[i]
		var row:Dictionary=analysis.items[id]
		var item:Dictionary=_items.get(id,{})
		actual="—" if report.is_empty() else percent(100.0*report.items.get(id,{}).get("hits",0)/report.trials)
		_row(item.get("name",id),row.chance,expected_count(row.expected),actual,item)
	if ids.size()>PAGE_SIZE:
		var line:=S.row(_result)
		S.btn(line,"上一页","back",_turn.bind(-1),"","tint").disabled=_page==0
		S.gap(line)
		S.label(line,"%d / %d"%[_page+1,ceili(float(ids.size())/PAGE_SIZE)])
		S.gap(line)
		S.btn(line,"下一页","next",_turn.bind(1),"","tint").disabled=offset+PAGE_SIZE>=ids.size()
	S.note(_result,"概率按每次开启至少获得一次统计，同一物品跨组合并。期望件数包含空掉落。相同种子可复现结果。",S.FAINT,12)

func _turn(n:int):
	_page+=n
	_render()
