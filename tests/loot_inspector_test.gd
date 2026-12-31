extends SceneTree
## No files or scene state from the host game are changed by this fixture.
const Inspector = preload("res://addons/ef_items/editor/loot/inspector.gd")
const Document = preload("res://addons/ef_items/editor/loot/document.gd")
const Layers = preload("res://addons/ef_items/editor/layers.gd")
const S = Inspector.S
const API = Inspector.Loot
const Items = Inspector.Items

class Host extends Control:
	var doc := Document.new()
	var item_index := {}
	var ui := Layers.new(self)
	var modal := ColorRect.new()
	var shade := ColorRect.new()
	var inspector := Inspector.new()
	var body:VBoxContainer
	var edited := ""
	var notice := ""
	func _ready():
		theme = S.palette()
		for raw in [["a","绯红药剂","consumable"],["b","烬羽长剑","equipment"],["c","灵泉露","consumable"],["d","旧宅钥匙","item"],["e","回声宝箱","interaction"]]:
			item_index[raw[0]] = Items.create(raw[0],raw[1],raw[2])
		var panel := S.panel(self,S.PANE,12,12)
		panel.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
		body = S.col(S.scroll(panel),10)
		S.fill(body)
		for mask in [modal,shade]:
			mask.color = Color(0,0,0,.6)
			add_child(mask)
			mask.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
			mask.hide()
		var p := API.create_pool("supply.basic","野外补给")
		p.description = "供通用物资奖励调用。"
		var g := API.create_group("rare","额外奖励")
		g.chance = 12.5
		g.entries = [API.create_entry("a"),API.create_entry("b")]
		g.entries[0].weight = 3
		g.entries[0].max = 3
		p.groups = [g]
		doc.append_pool(p)
		rebuild()
	func rebuild():
		S.clear(body)
		inspector.build(self,body)
	func edit(key:String,value:Variant,refresh:=false,merge_key:=""):
		doc.edit(key,value,merge_key)
		if refresh:rebuild()
	func open_item(id:String):edited=id
	func notify_user(msg:String,_color:Color):notice=msg
	func move_selected(_n:int):pass
	func duplicate_selected():pass
	func remove_selected():pass
	func add_group():pass
	func add_entries(ids:Array,replace:=false):
		doc.add_entries(ids,replace)
		rebuild()
	func _input(e):
		if modal.visible and e is InputEventKey and e.pressed and ui.handle(e):get_viewport().set_input_as_handled()

var view := SubViewport.new()
var host := Host.new()
var checks := 0
var failures := 0

func _initialize():run.call_deferred()

func check(ok:bool,reason:String):
	checks += 1
	if not ok:
		failures += 1
		push_error("Loot inspector · "+reason)

func frames():
	for n in 5:await process_frame

func field(id:String)->Control:
	return host.find_child(id,true,false)

func enter(id:String,value:String):
	var f:LineEdit = field(id)
	f.grab_focus()
	f.text = value
	f.text_changed.emit(value)
	await frames()

func key(code:Key):
	for pressed in [true,false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.pressed = pressed
		view.push_input(e,true)
	await frames()

func click(point:Vector2):
	for down in [true,false]:
		var e := InputEventMouseButton.new()
		e.position = point
		e.global_position = point
		e.pressed = down
		e.button_index = MOUSE_BUTTON_LEFT
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		view.push_input(e,true)
	await frames()

func run():
	view.size = Vector2i(352,682)
	root.add_child(view)
	view.add_child(host)
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames()
	check(host.body.get_combined_minimum_size().x <= 320,"narrow pool")
	await enter("LootName","测试池")
	await enter("LootId","pool.test")
	check(host.doc.pool().name=="测试池" and host.doc.pool().id=="pool.test","identity fields")
	await enter("Chance","0.0123")
	check(is_equal_approx(host.doc.pool().chance,.0123),"precise chance")
	await key(KEY_ENTER)
	await enter("Chance","1")
	await enter("Chance","10")
	await enter("Chance","101")
	await key(KEY_ENTER)
	check(field("Chance").text=="0.0123" and host.notice!="" and is_equal_approx(host.doc.pool().chance,.0123),"reject bad chance including prefix")
	field("ChanceSlider").value = 50
	check(host.doc.pool().chance==50 and field("Chance").text=="50","slider")
	await enter("Rolls","7")
	check(host.doc.pool().rolls==7,"roll count")
	await click(field("LootMode_weighted").get_global_rect().get_center())
	check(host.doc.pool().mode=="weighted","switch mode")
	host.doc.select(0,0)
	host.rebuild()
	await frames()
	check(host.body.get_combined_minimum_size().x <= 320,"narrow group")
	await click(field("LootEnabled").get_global_rect().get_center())
	check(not host.doc.group().enabled,"disable group")
	await click(field("LootEnabled").get_global_rect().get_center())
	check(host.doc.group().enabled,"restore group")
	host.doc.select(0,0,0)
	host.rebuild()
	await frames()
	check(host.body.get_combined_minimum_size().x <= 320,"narrow entry")
	check(host.inspector._share.text.contains("75%"),"initial share")
	await enter("Weight","1")
	check(host.inspector._share.text.contains("50%"),"live share")
	await enter("Minimum","2")
	await enter("Maximum","4")
	check(host.doc.entry().min==2 and host.doc.entry().max==4,"quantity")
	await click(field("EditItem").get_global_rect().get_center())
	check(host.edited=="a","item jump")
	view.size = Vector2i(870,682)
	await frames()
	host.inspector.pick(host)
	await frames()
	var picker := host.inspector.picker
	check(picker.matches==["c","d"] and host.ui.primary.disabled,"exclude duplicates and interaction items")
	await enter("LootSearch","灵泉露")
	await click(picker.list.global_position+Vector2(59,22))
	check(picker.selected==["c"],"first pick")
	await enter("LootSearch","钥匙")
	await click(picker.list.global_position+Vector2(59,22))
	check(picker.selected==["c","d"],"multi-select across searches")
	await click(host.ui.primary.get_global_rect().get_center())
	check(host.doc.group().entries.size()==4 and host.doc.entry().item_id=="d","apply")
	host.doc.step(false)
	host.rebuild()
	await frames()
	await click(field("ReplaceItem").get_global_rect().get_center())
	await enter("LootSearch","消耗品")
	await key(KEY_ENTER)
	check(not host.modal.visible and host.doc.group().entries.size()==2 and host.doc.entry().item_id=="c","replace using keyboard")
	host.inspector.pick(host)
	await frames()
	await key(KEY_DOWN)
	await key(KEY_ENTER)
	check(not host.modal.visible and host.doc.entry().item_id=="a","keyboard pick")
	view.queue_free()
	await frames()
	print("Loot inspector: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)
