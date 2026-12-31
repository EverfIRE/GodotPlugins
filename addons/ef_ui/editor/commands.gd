@tool
extends RefCounted
## The key dispatcher, command search, context menus and shortcut sheet use
## one registry. Store short action names rather than callables to our owner.
const S:=preload("skin.gd")
const Layout:=preload("../runtime/geometry.gd")
const C:=KEY_MASK_CTRL
const H:=KEY_MASK_SHIFT
const A:=KEY_MASK_ALT
const GROUPS:=["编辑","选区与图层","排列","画布","创建","文件与工具"]
const MOUSE:=[
	["↑  ↓  /  Enter  /  Esc","图层搜索中浏览、选中、清空"],["空白处拖动","框选图层"],["Ctrl + 拖动","在控件上框选，Shift 追加"],["Shift + 单击","增减选区"],["Shift + 拖动","约束移动方向"],
	["Alt + 拖动","暂停吸附"],["Alt + 悬停","查看间距"],["滚轮","以指针为中心缩放"],
	["空格 + 拖动 / 中键","平移画布"],["右键","上下文菜单"],["方向键 / Shift + 方向键","微移 1 / 10 像素"]]
var host
var items:={}
var keys:={}
var _rows:=[]
var _section:=[]

func _init(editor):
	host=editor

var keymap:=preload("keymap.gd").new()
var recording:=""
var rows_by_id:={}
var query:LineEdit
var status:Label
var restore:Button
var list:ScrollContainer
var empty:Label

func _add(group:int,id:String,label:String,code:int=0,extra:="")->void:
	if code:
		assert(not keys.has(code))
		keys[code]=id
	items[id]={"group":group,"label":label,"code":code,"extra":" / "+extra if extra!="" else "","shortcut":""}

func setup()->void:
	_add(0,"undo","撤销",C|KEY_Z)
	_add(0,"redo","重做",C|H|KEY_Z,"Ctrl+Y")
	keys[C|KEY_Y]="redo"
	_add(0,"cut","剪切组件",C|KEY_X)
	_add(0,"copy","复制组件",C|KEY_C)
	_add(0,"paste","粘贴组件",C|KEY_V)
	_add(0,"inplace","原位粘贴",C|A|KEY_V)
	_add(0,"duplicate","创建副本",C|KEY_D)
	_add(0,"delete","删除选中项（内置图层隐藏）" if host.schema.GROUP!="" else "删除选中组件",KEY_DELETE,"Backspace")
	keys[KEY_BACKSPACE]="delete"
	_add(0,"copy_style","复制样式",C|H|KEY_C)
	_add(0,"paste_style","粘贴样式",C|H|KEY_V)
	_add(0,"reset","恢复选中项的布局",C|KEY_R)
	_add(1,"all","全选可编辑的顶层控件",C|KEY_A)
	_add(1,"clear","取消选择",C|H|KEY_A,"Esc")
	_add(1,"find","查找图层",C|KEY_F)
	_add(1,"first","第一个图层",KEY_HOME)
	_add(1,"last","最后一个图层",KEY_END)
	_add(1,"fold","折叠或展开图层树",C|H|KEY_F)
	_add(1,"context","打开选中项菜单",H|KEY_F10,"Menu")
	keys[KEY_MENU]="context"
	_add(1,"rename","重命名图层",KEY_F2)
	_add(1,"next","下一个图层",KEY_TAB)
	_add(1,"previous","上一个图层",H|KEY_TAB)
	_add(1,"inside","进入组合或编辑文字",KEY_ENTER)
	_add(1,"parent","选择上层",H|KEY_ENTER)
	_add(1,"group","编组",C|KEY_G)
	_add(1,"ungroup","解散组合",C|H|KEY_G)
	_add(1,"lock","锁定或解锁选区",C|KEY_L)
	_add(1,"unlock","解锁本页全部图层",C|H|KEY_L)
	_add(1,"hide","隐藏或显示选区",C|KEY_H)
	_add(1,"show","显示本页未锁定图层",C|H|KEY_H)
	_add(2,"up","向前一层",KEY_BRACKETRIGHT,"PageUp")
	keys[KEY_PAGEUP]="up"
	_add(2,"down","向后一层",KEY_BRACKETLEFT,"PageDown")
	keys[KEY_PAGEDOWN]="down"
	_add(2,"front","置于最前",C|KEY_BRACKETRIGHT)
	_add(2,"back","置于最后",C|KEY_BRACKETLEFT)
	var align:=[KEY_LEFT,KEY_H,KEY_RIGHT,KEY_UP,KEY_V,KEY_DOWN]
	for i in 6:_add(2,"align"+str(i),host.ALIGN[i],A|align[i])
	_add(2,"across","横向等距",A|H|KEY_H)
	_add(2,"vertical","纵向等距",A|H|KEY_V)
	_add(2,"match_width","与最后选中项等宽")
	_add(2,"match_height","与最后选中项等高")
	_add(2,"match_size","与最后选中项同尺寸")
	_add(3,"fit","适应画布",KEY_0,"Shift+1 / Ctrl+0")
	keys[C|KEY_0]="fit"
	keys[H|KEY_1]="fit"
	_add(3,"focus","定位到选区",KEY_F,"Shift+2")
	keys[H|KEY_2]="focus"
	_add(3,"actual","原始大小 100%",H|KEY_0)
	_add(3,"in","放大",KEY_EQUAL)
	_add(3,"out","缩小",KEY_MINUS)
	for code in [KEY_PLUS,H|KEY_EQUAL,KEY_KP_ADD,C|KEY_EQUAL,C|H|KEY_EQUAL,C|KEY_PLUS,C|KEY_KP_ADD]:keys[code]="in"
	for code in [C|KEY_MINUS,KEY_KP_SUBTRACT,C|KEY_KP_SUBTRACT]:keys[code]="out"
	_add(3,"guides","切换辅助线",KEY_G)
	_add(3,"snap","切换吸附",KEY_S)
	_add(3,"full","收起或展开面板",KEY_F6)
	_add(3,"design","设计面板",A|KEY_1)
	_add(3,"event","交互面板",A|KEY_2)
	_add(3,"motion","动效面板",A|KEY_3)
	_add(4,"library","组件库与模板",H|KEY_I)
	_add(4,"add","新增组件",KEY_INSERT)
	var fast:={"label":KEY_T,"panel":KEY_R,"button":KEY_B,"image":KEY_I}
	var kinds:Dictionary=host.schema.kinds(host.doc.screen)
	for id in kinds:_add(4,"add_"+id,"新增"+kinds[id],fast.get(id,0))
	if host.schema.GROUP=="":
		_add(5,"new","新建布局",C|KEY_N)
		_add(5,"open","打开布局",C|KEY_O)
		_add(5,"save_as","另存为",C|H|KEY_S)
		_add(5,"export","导出 Godot 场景",C|KEY_E)
	_add(5,"save","保存布局",C|KEY_S)
	_add(5,"preview","试用界面",C|KEY_ENTER)
	_add(5,"commands","搜索命令",C|KEY_K)
	_add(5,"help","快捷操作",KEY_F1)
	keymap.load_keys(items,keys)
	_tooltips()

func refresh()->void:
	items.clear()
	keys.clear()
	setup()

func field_shortcut(e:InputEventKey)->bool:
	if not e.is_command_or_control_pressed():return false
	if e.keycode in [KEY_A,KEY_C,KEY_X,KEY_V,KEY_Z,KEY_Y,KEY_LEFT,KEY_RIGHT,KEY_UP,KEY_DOWN,KEY_DELETE,KEY_BACKSPACE]:return false
	return keys.get(keymap.encode(e),"") in ["save","save_as","commands","preview"]

func is_preview(e:InputEventKey)->bool:
	if keys.get(keymap.encode(e),"")!="preview":return false
	var focus:Control=host.get_viewport().gui_get_focus_owner()
	return field_shortcut(e) if focus is LineEdit or focus is TextEdit else true

func shortcut(id:String)->String:
	return items[id].shortcut if items.has(id) else ""

func _tooltips()->void:
	for pair in [[host.undo,"undo"],[host.redo,"redo"],[host.play_btn,"preview"],[host.expand,"full"],[host.command_btn,"commands"],[host.save_btn,"save"]]:
		if is_instance_valid(pair[0]) and (pair[1]!="save" or host.doc.read_error==""):pair[0].tooltip_text=title(pair[1])
	if host.inspector.track_ui:host.inspector.track_ui.sync_shortcuts()
	if host.inspector.reactions:host.inspector.reactions.sync_shortcuts()
	host._layout()

func capture(e:InputEventKey)->bool:
	if recording=="" or not is_instance_valid(query) or not query.is_visible_in_tree():return false
	if e.echo:return true
	var code:=keymap.encode(e)
	if code&KEY_CODE_MASK in keymap.MODIFIERS:return true
	if code&KEY_CODE_MASK==KEY_ESCAPE:
		_stop()
		return true
	if e.meta_pressed and OS.get_name()!="macOS":
		_message("系统保留按键，请换一组按键",S.GOLD)
		return true
	_update(recording,code)
	return true

func handle(e:InputEventKey,focus:Control)->bool:
	var code:=keymap.encode(e)
	if code==KEY_ESCAPE:
		if host.canvas.cancel_gesture():return true
		if host._full:host._toggle_full()
		elif host.canvas.chosen.is_empty():return false
		else:host._clear_selection()
		return true
	if not keys.has(code):return false
	var id:String=keys[code]
	if id in ["next","previous","inside","parent","first","last"] and focus!=null and focus!=host.canvas:return false
	if e.echo and id not in ["next","previous","in","out"]:return true
	if host.inspector.track_ui.handle_action(id,focus) or host.inspector.rules.handle_action(id,focus) or host.inspector.reactions.handle_action(id,focus):return true
	call_action(id)
	return true

func call_action(id:String)->void:
	if id.begins_with("add_"):
		var kind:=id.trim_prefix("add_")
		if host.schema.kinds(host.doc.screen).has(kind):host._add(kind)
		return
	if id.begins_with("align"):
		if host.doc.selected!="":host.align_part(id.right(1).to_int())
		return
	match id:
		"undo","redo":host.step(id=="redo")
		"cut","copy":host.transfer.capture(id=="cut")
		"paste","inplace":host.transfer.paste(id=="inplace")
		"duplicate":host._duplicate()
		"delete":host._remove()
		"copy_style":host._copy()
		"paste_style":host._paste()
		"reset":
			if not host.reset_btn.disabled:host._reset()
		"all":host._select_all()
		"clear":host._clear_selection()
		"find":host._find_layers()
		"rename":host._rename()
		"next","previous","inside","parent","first","last":host._navigate(id)
		"fold":host._fold_all()
		"context":host._keyboard_context()
		"group":host._group()
		"ungroup":host._unwrap()
		"lock","unlock","hide","show":host._batch_flag(id)
		"front","back","up","down":host._stack_selection(id)
		"match_width","match_height","match_size":host._match_size(["match_width","match_height","match_size"].find(id))
		"across","vertical":host._group_align(0 if id=="across" else 1,3)
		"fit":host.canvas.reset_zoom()
		"actual":host.canvas.actual_size()
		"focus":
			if not host.canvas.focus_selection():host._notify("先选择画布上可见的组件",S.GOLD)
		"in","out":host._zoom(1. if id=="in" else -1.)
		"guides":host._toggle_guides()
		"snap":host._toggle_snap()
		"full":host._toggle_full()
		"design","event","motion":host.inspector.select_tab(["design","event","motion"].find(id))
		"library":host._library()
		"add":host._add_menu()
		"new","open":host._file(id)
		"save_as":host._file("save")
		"export":host._file("scene")
		"save":host.save()
		"preview":host._test_run()
		"commands":host._commands()
		"help":host._shortcuts()

func title(id:String)->String:
	var row:Dictionary=items[id]
	return row.label+("     "+row.shortcut if row.shortcut!="" else "")

func menu(ids:Array,anchor=null)->void:
	var entries:=[]
	var icons:={"delete":"trash","add":"plus","copy":"copy","paste":"drop","duplicate":"copy","preview":"play","group":"grid","rename":"edit","hide":"minus","lock":"shield","commands":"search","cut":"cross","copy_style":"box","paste_style":"drop","focus":"target","ungroup":"grid"}
	for id in ids:
		if not items.has(id):continue
		var caption:=title(id)
		if id=="delete":
			var label:="删除选中项" if Layout.is_custom(host.doc.selected) else "从界面移除"
			caption=label+"    "+shortcut(id)
		entries.append([caption,icons.get(id,"right"),call_action.bind(id),S.RED if id=="delete" else S.SUB])
	host.ui.actions(entries,anchor)

func palette()->void:
	host.finish_edit()
	var options:={}
	for id in items:
		if id!="commands":options[id]=GROUPS[items[id].group]+"    "+title(id)
	host.ui.choices(host.play_btn,options,call_action,"",true)

const HINT:="点选操作后按下新快捷键，Esc 取消。改动仅保存在本机。"

func help()->void:
	host.finish_edit()
	host.ui.show("快捷操作","help",670,630)
	var ui=host.ui
	recording=""
	_rows.clear()
	_section.clear()
	rows_by_id.clear()
	var top:=S.row(ui.body,8)
	query=S.entry(top,"","按操作或按键搜索，例如  组合 / Ctrl / Shift")
	query.clear_button_enabled=true
	restore=S.btn(top,"全部恢复","repeat",_restore_all,"恢复本机全部默认快捷键","outline",S.SUB,35)
	status=S.note(ui.body,HINT,S.SUB,13)
	# Only the results scroll. Keep the search bar and conflict message visible.
	var outer:=ui.body.get_parent().get_parent() as ScrollContainer
	if outer:outer.follow_focus=false
	list=S.scroll(ui.body)
	var content:=S.col(list,10)
	S.fill(content)
	for i in 7:
		var group:=S.col(content,3)
		_section.append(group)
		S.label(group,"输入与画布手势" if i==6 else GROUPS[i],14,S.ACCENT,true)
		if i==6:
			for pair in MOUSE:
				var line:=S.row(group,6)
				S.cut(S.label(line,pair[1],13))
				S.chip(line,pair[0],S.SUB)
				_rows.append([line,(pair[1]+pair[0]).replace(" ","").to_lower()])
		else:
			for id in items:
				if items[id].group==i:_hint(group,id)
	empty=S.note(content,"没有匹配的操作，换个名称或按键试试。",S.SUB)
	query.focus_entered.connect(_stop)
	query.text_changed.connect(_filter)
	query.text_submitted.connect(_first)
	_stop()
	ui.focus(query)

func _hint(group:Control,id:String)->void:
	var line:=S.row(group,5)
	var fixed:=id in keymap.FIXED
	var tip:="保留按键" if fixed else "点击录制新快捷键"
	var name:=S.btn(line,items[id].label,"",_listen.bind(id),tip,"ink",S.INK,31)
	name.alignment=HORIZONTAL_ALIGNMENT_LEFT
	name.clip_text=true
	S.fill(name)
	var binding:=S.btn(line,"按键","",_listen.bind(id),tip,"tint",S.SKY,30)
	binding.custom_minimum_size.x=174
	binding.clip_text=true
	binding.focus_mode=Control.FOCUS_CLICK
	if fixed:
		for btn in [name,binding]:
			btn.disabled=true
			btn.add_theme_color_override("font_disabled_color",S.SUB)
	var reset:=S.btn(line,"","repeat",_update.bind(id,0),"恢复默认按键","ink",S.SUB,30)
	var row:=[line,"",binding,reset,name]
	rows_by_id[id]=row
	_rows.append(row)

func _filter(text:String)->void:
	var needle:=text.to_lower().replace(" ","")
	var hits:=0
	for g in _section:g.hide()
	for row in _rows:
		row[0].visible=needle.is_empty() or row[1].contains(needle)
		if row[0].visible:
			row[0].get_parent().show()
			hits+=1
	empty.visible=hits==0
	if query.has_focus():list.scroll_vertical=0

func _first(_text:String)->void:
	for id in rows_by_id:
		if rows_by_id[id][0].visible and not id in keymap.FIXED:
			_listen(id)
			return

func _listen(id:String)->void:
	if recording==id:
		_stop()
		return
	_stop()
	recording=id
	var row:Array=rows_by_id[id]
	row[4].grab_focus()
	row[2].text="按下快捷键…"
	row[2].add_theme_color_override("font_color",S.GOLD)
	_message("正在设置「"+items[id].label+"」   按下新键保存，Esc 取消",S.ACCENT)

func _message(text:String,color:Color)->void:
	status.text=text
	status.add_theme_color_override("font_color",color)

func _stop()->void:
	recording=""
	restore.text="全部恢复"
	restore.disabled=keymap.custom.is_empty()
	for id in rows_by_id:
		var row:Array=rows_by_id[id]
		var label:=shortcut(id)
		row[1]=(items[id].label+label).replace(" ","").to_lower()
		row[2].text=label if label!="" else "设置按键"
		row[2].tooltip_text=label if label!="" else "尚未分配按键"
		var changed:=keymap.custom.has(id)
		row[2].add_theme_color_override("font_color",S.ACCENT if changed else S.SKY)
		row[3].disabled=not changed
		row[3].modulate.a=1. if changed else 0.
		row[3].mouse_filter=Control.MOUSE_FILTER_STOP if changed else Control.MOUSE_FILTER_IGNORE
	_filter(query.text)
	_message(HINT,S.SUB)

func _restore_all()->void:
	if restore.text=="确认恢复":
		_update("",0)
		return
	_stop()
	restore.text="确认恢复"
	_message("再次点击确认，清除本机所有自定义快捷键。",S.GOLD)

func _update(id:String,code:int)->void:
	var error:=keymap.change(id,code,items,keys)
	if error!="":
		_message(error+"   ·   Esc 取消",S.GOLD)
		return
	_tooltips()
	_stop()
	_message("已恢复默认快捷键" if id=="" else "已保存   "+title(id),S.ACCENT)
