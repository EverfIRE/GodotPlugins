@tool
extends RefCounted
const S=preload("skin.gd")
var host
var panel:PanelContainer
var body:VBoxContainer
var footer:HBoxContainer
var error:Label
var primary:Button
var on_enter:Callable
var previous:Control
var menu_anchor:Vector2
var menu_size:Vector2
var menu:PanelContainer
var submit_menu:Callable
var results:VBoxContainer
var search:LineEdit
var filtered:=[]
var active_result:=0
var key_target:Callable
var menu_scroll:ScrollContainer
var desired_size:Vector2

func _init(owner):
	host=owner

func hide_menu():
	host.shade.visible=false
	S.clear(host.shade)
	submit_menu=Callable()
	key_target=Callable()
	menu=null
	results=null
	search=null

func close():
	hide_menu()
	on_enter=Callable()
	host.modal.visible=false
	S.clear(host.modal)
	primary=null
	if is_instance_valid(previous) and previous.is_visible_in_tree():previous.grab_focus()
	previous=null

func resize_modal():
	if host.modal.visible and is_instance_valid(panel):
		panel.custom_minimum_size=desired_size.min((host.size-Vector2(28,24)).max(Vector2(1,1)))

func show(title:String,glyph:String,w:int,h:int,accept:="",callback:Callable=Callable(),warn:=false):
	if host.modal.visible:close()
	else:hide_menu()
	previous=host.get_viewport().gui_get_focus_owner()
	if previous:previous.release_focus()
	host.modal.visible=true
	var center:=CenterContainer.new()
	host.modal.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter=Control.MOUSE_FILTER_STOP
	panel=S.panel(center,S.PANE,0,0,14,S.LINE)
	var rect:=panel.get_theme_stylebox("panel") as StyleBoxFlat
	rect.shadow_size=20
	rect.shadow_color=Color(0,0,0,.3)
	desired_size=Vector2(w,h)
	resize_modal()
	var v:=S.col(panel,0)
	var title_line:=S.row(S.panel(v,S.PANE,18,11,12),10)
	S.icon(title_line,glyph,S.RED if warn else S.ACCENT,21)
	S.cut(S.label(title_line,title,17,S.INK,true))
	S.btn(title_line,"","cross",close,"关闭   Esc")
	S.line(v)
	var sc:=S.scroll(v)
	var pad:=S.panel(sc,S.PANE,20,16)
	S.fill(pad)
	pad.size_flags_vertical=Control.SIZE_EXPAND_FILL
	body=S.col(pad,12)
	var bottom:=S.panel(v,S.PANE,18,12,12)
	var inner:=S.col(bottom,6)
	error=S.note(inner,"",S.RED)
	error.hide()
	footer=S.row(inner,9)
	S.gap(footer)
	S.btn(footer,"取消" if accept!="" else "关闭","",close,"Esc","outline",S.SUB,35)
	if accept!="":
		primary=S.btn(footer,accept,"",callback,"确认","primary",S.RED if warn else S.ACCENT,35)
		primary.name="Confirm"
	on_enter=callback

func fail(message:String):
	error.text=message
	error.show()

func hint(parent:Control,title:String,value:String,placeholder:String,mono:=false)->LineEdit:
	var field:=S.col(parent,6)
	S.fill(field)
	S.label(field,title,13,S.SUB)
	return S.entry(field,value,placeholder,mono)

func focus(field:Control):
	_focus_visible.call_deferred(field)

func _focus_visible(field):
	if not is_instance_valid(field) or not field.is_inside_tree() or not field.is_visible_in_tree():return
	if host.modal.visible and not host.modal.is_ancestor_of(field) and not host.shade.is_ancestor_of(field):return
	field.grab_focus()
	if field is LineEdit:field.select_all()

func confirm(title:String,detail:String,accept:String,action:Callable,danger:=false):
	show(title,"warn" if danger else "help",438,232,accept,func():close();action.call(),danger)
	S.note(body,detail,S.SUB,14)
	focus(primary)

func position_menu():
	if not is_instance_valid(menu):return
	var dims:=Vector2(minf(menu_size.x,host.size.x-12),minf(menu_size.y,host.size.y-12))
	var pos:=menu_anchor
	if pos.y+dims.y>host.size.y-6:pos.y=maxf(6,pos.y-dims.y-36)
	menu.position=Vector2(clampf(pos.x,6,host.size.x-dims.x-6),minf(pos.y,host.size.y-dims.y-6))
	menu.size=dims

func _begin_menu(anchor,dim:Vector2):
	hide_menu()
	host.shade.visible=true
	menu_anchor=anchor if anchor is Vector2 else host.get_local_mouse_position()
	if anchor is Control:
		menu_anchor=host.get_global_transform().affine_inverse()*anchor.get_global_rect().position+Vector2(0,anchor.size.y+4)
	menu=S.panel(host.shade,S.CARD,6,6,9,S.LINE)
	menu.mouse_filter=Control.MOUSE_FILTER_STOP
	var bg:=menu.get_theme_stylebox("panel") as StyleBoxFlat
	bg.shadow_color=Color(0,0,0,.4)
	bg.shadow_size=10
	menu_size=dim
	position_menu()

func actions(entries:Array,anchor=null):
	_begin_menu(anchor,Vector2(320,14+entries.size()*36))
	var area:=S.scroll(menu)
	area.follow_focus=true
	var line:=S.col(area,2)
	S.fill(line)
	for option in entries:
		var callback:Callable=option[2]
		var b:=S.btn(line,option[0],option[1],func():hide_menu();callback.call(),"","ink",S.SUB if option.size()<4 else option[3],34)
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text=true
		b.tooltip_text=option[0]
	if anchor is Vector2 and line.get_child_count()>0:focus(line.get_child(0))

func choices(anchor,options:Dictionary,callback:Callable,selected:String="",filterable:=false):
	var many:=filterable or options.size()>9
	var width:=maxf(180,anchor.size.x if anchor is Control else 180)
	for title in options.values():width=maxf(width,minf(410,S.font().get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,13).x+60))
	if many:width=maxf(width,290)
	_begin_menu(anchor,Vector2(width,16+mini(8,maxi(1,options.size()))*35+(41 if many else 0)))
	key_target=callback
	var v:=S.col(menu,6)
	if many:
		search=S.entry(v,"","搜索名称或标识…")
		search.clear_button_enabled=true
		search.text_changed.connect(func(txt):_filter(options,txt,selected))
		focus(search)
	menu_scroll=S.scroll(v)
	results=S.col(menu_scroll,1)
	S.fill(results)
	_filter(options,"",selected)

func _filter(options:Dictionary,txt:String,selected:String):
	S.clear(results)
	filtered.clear()
	active_result=0
	var needle:=txt.strip_edges().to_lower()
	for id in options:
		if needle!="" and not (options[id]+" "+id).to_lower().contains(needle):continue
		if filtered.size()>=80:break
		filtered.append(id)
		if id==selected:active_result=filtered.size()-1
		var b:=S.btn(results,options[id],"check" if id==selected else "",_choose.bind(id),str(id),"ink",S.ACCENT if id==selected else S.INK,34)
		b.alignment=HORIZONTAL_ALIGNMENT_LEFT
		b.clip_text=true
		b.focus_mode=Control.FOCUS_CLICK
		b.name="option_"+str(filtered.size()-1)
		b.mouse_entered.connect(_highlight.bind(filtered.size()-1,false))
	if filtered.is_empty():S.note(results,"没有匹配结果",S.FAINT)
	else:_highlight(active_result,true)
	if filtered.size()==80:S.note(results,"先显示 80 项，输入关键词缩小范围。",S.FAINT,12)

func _highlight(n:int,scroll_to:bool):
	if not is_instance_valid(results) or n>=filtered.size():return
	for i in filtered.size():
		var b:Button=results.get_child(i)
		b.add_theme_stylebox_override("normal",S.box(S.LINE if n==i else S.CLEAR,6,S.CLEAR,8,2))
	active_result=n
	if scroll_to:menu_scroll.set_deferred("scroll_vertical",maxi(0,n-5)*35)

func _choose(key:String):
	var cb:=key_target
	hide_menu()
	cb.call(key)

func _cycle_focus(scope:Control,backwards:bool):
	var fields:=[]
	for item in scope.find_children("*","Control",true,false):
		if item.is_visible_in_tree() and item.focus_mode==Control.FOCUS_ALL and not (item is BaseButton and item.disabled):
			fields.append(item)
	if fields.is_empty():return
	var i:int=fields.find(host.get_viewport().gui_get_focus_owner())
	if i<0 and backwards:i=0
	fields[posmod(i+(-1 if backwards else 1),fields.size())].grab_focus()

func handle(event:InputEventKey)->bool:
	if event.keycode==KEY_TAB:
		_cycle_focus(host.shade if host.shade.visible else host.modal,event.shift_pressed)
		return true
	if host.shade.visible:
		if event.keycode==KEY_ESCAPE:hide_menu();return true
		if key_target.is_valid():
			if not filtered.is_empty():
				if event.keycode==KEY_DOWN or event.keycode==KEY_UP:
					_highlight(posmod(active_result+(1 if event.keycode==KEY_DOWN else -1),filtered.size()),true)
					return true
				if event.keycode in [KEY_ENTER,KEY_KP_ENTER]:
					_choose(filtered[active_result]);return true
		elif event.keycode in [KEY_DOWN,KEY_UP]:
			_cycle_focus(host.shade,event.keycode==KEY_UP)
			return true
		var owner:Control=host.get_viewport().gui_get_focus_owner()
		if not owner or not host.shade.is_ancestor_of(owner):return true
		return false
	if host.modal.visible:
		if event.keycode==KEY_ESCAPE:close();return true
		if event.keycode in [KEY_ENTER,KEY_KP_ENTER] and on_enter.is_valid():
			var focus:Control=host.get_viewport().gui_get_focus_owner()
			if event.is_command_or_control_pressed() or focus is LineEdit or focus==primary:
				on_enter.call()
				return true
	return false
