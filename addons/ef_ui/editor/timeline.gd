@tool
extends RefCounted
const S:=preload("skin.gd")
const Motion:=preload("../runtime/motion.gd")
const Effects:=preload("../runtime/effects.gd")
var bind_effect:Callable
var effect_id:=""
var picker:Button
var new_fx:Button
var rename_fx:Button
var duplicate_fx:Button
var delete_fx:Button
var library:VBoxContainer
var name_input:LineEdit
var _tracks:={}
var _preset:=""
var host
var body:VBoxContainer
var guide:Label
var presets:=[]
var grid:=GridContainer.new()
var replace_fx:Button
var trigger:Button
var ease:Button
var scrub:=HSlider.new()
var curve:=Control.new()
var timeline:VBoxContainer
var stamp:Label
var fields:={}
var play_btn:Button
var add:Button
var remove:Button
var duration:LineEdit
var running:Tween
var current:Motion
var data:={}
var _id:=""
var _at:=0.
var _active:=false
var _index:=-1
var _paths:={}
var _width:=-1.

func _init(editor,parent:Control):
	host=editor
	library=S.col(parent,5)
	var title:=S.row(library,5)
	S.cut(S.label(title,"组件动效",13,S.INK,true))
	replace_fx=S.btn(title,"换预设","down",_replace_menu,"用预设替换当前动效，可撤销","outline",S.SUB,28)
	new_fx=S.btn(title,"新增","plus",_new_menu,"为此组件创建一段独立动效","tint",S.ACCENT,28)
	var tools:=S.row(library,3)
	picker=S.btn(tools,"默认动效","down",_choose_menu,"选择当前编辑的动效","outline",S.SUB,30)
	S.fill(picker)
	picker.clip_text=true
	picker.alignment=HORIZONTAL_ALIGNMENT_LEFT
	rename_fx=S.btn(tools,"","edit",_name_dialog.bind(true),"重命名，保留事件引用","quiet",S.SUB,26)
	duplicate_fx=S.btn(tools,"","copy",duplicate_effect,"复制当前动效","quiet",S.SUB,26)
	delete_fx=S.btn(tools,"","trash",clear,"删除当前动效，可撤销","quiet",S.RED,26)
	grid.columns=2
	grid.add_theme_constant_override("h_separation",5)
	grid.add_theme_constant_override("v_separation",5)
	parent.add_child(grid)
	for id in Motion.PRESETS:
		var b:=S.btn(grid,Motion.PRESETS[id],"",apply.bind(id),"替换整段动效并预览，可撤销","outline",S.SUB,31)
		presets.append(S.fill(b))
	guide=S.note(parent,"",S.SUB,12)
	body=S.col(parent,7)
	var settings:=S.row(body,5)
	trigger=S.btn(settings,"","event",_trigger,"在什么情况下播放","outline",S.SUB,31)
	ease=S.btn(settings,"","phase",_ease,"相邻关键帧之间的变化方式","outline",S.SUB,31)
	S.fill(trigger)
	S.fill(ease)
	var times:=S.row(body,6)
	S.label(times,"时长",12,S.SUB)
	duration=S.entry(times,"","400",true)
	duration.alignment=HORIZONTAL_ALIGNMENT_RIGHT
	duration.tooltip_text="40 到 10000 毫秒"
	duration.text_submitted.connect(func(_s):duration.release_focus())
	duration.focus_exited.connect(_duration)
	S.label(times,"毫秒",12,S.SUB)
	timeline=S.col(S.panel(body,S.BG,9,7,6,S.EDGE),4)
	var control:=S.row(timeline,3)
	play_btn=S.btn(control,"播放","play",play,"从头预览本段动效","tint",S.ACCENT,28)
	S.btn(control,"","repeat",stop,"还原静止状态","quiet",S.SUB,26)
	S.gap(control)
	stamp=S.label(control,"",12,S.ACCENT,true,true)
	curve.custom_minimum_size.y=52
	curve.focus_mode=Control.FOCUS_ALL
	curve.focus_entered.connect(curve.queue_redraw)
	curve.focus_exited.connect(curve.queue_redraw)
	curve.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	curve.draw.connect(_draw)
	curve.gui_input.connect(_seek_click)
	timeline.add_child(curve)
	scrub.step=1
	scrub.min_value=0
	scrub.max_value=100
	scrub.scrollable=false
	scrub.value_changed.connect(seek)
	timeline.add_child(scrub)
	var marks:=S.row(timeline,3)
	S.btn(marks,"","back",_jump.bind(-1),"上一个关键帧","quiet",S.SUB,27)
	add=S.btn(marks,"加帧","plus",_insert,"在当前位置添加关键帧","outline",S.SUB,29)
	S.fill(add)
	remove=S.btn(marks,"","trash",_remove,"删除中间关键帧","quiet",S.RED,27)
	S.btn(marks,"","next",_jump.bind(1),"下一个关键帧","quiet",S.SUB,27)
	for pair in [[[1,"移 X"],[2,"移 Y"]],[[3,"不透明 %"],[4,"缩放 %"]],[[5,"旋转 °"]]]:
		var row:=S.row(body,5)
		for info in pair:
			var box:=S.panel(row,S.BG,6,2,5,S.EDGE)
			S.fill(box)
			var line:=S.row(box,2)
			S.label(line,info[1],12,S.SUB)
			var input:=S.entry(line,"","",true)
			input.alignment=HORIZONTAL_ALIGNMENT_RIGHT
			input.custom_minimum_size=Vector2(28,27)
			input.add_theme_stylebox_override("normal",S.box(S.CLEAR,2,S.CLEAR,2,0))
			input.text_submitted.connect(func(_s):curve.grab_focus())
			input.focus_exited.connect(_change.bind(info[0]))
			fields[info[0]]=input

func refresh(row:Dictionary,id:String,editable:bool,changed:bool)->void:
	_id=id
	_tracks=row.get("effects",{})
	if changed or (effect_id!="" and not _tracks.has(effect_id)):
		effect_id="" if row.has("motion") or _tracks.is_empty() else _tracks.keys().front()
		_at=0.
	var track:Dictionary=row.get("motion",{}) if effect_id=="" else _tracks[effect_id].motion
	if data!=track:_paths.clear()
	data=track
	_active=editable
	new_fx.disabled=not editable or _tracks.size()>=Effects.LIMIT
	duplicate_fx.disabled=new_fx.disabled or data.is_empty()
	delete_fx.disabled=not editable or data.is_empty()
	rename_fx.disabled=not editable or effect_id==""
	picker.text=("默认动效" if row.has("motion") else "默认动效 · 空") if effect_id=="" else _tracks[effect_id].name
	picker.tooltip_text=picker.text+"    "+effect_id if effect_id!="" else "默认动效可自动触发。新增动效可在交互页独立绑定。"
	picker.disabled=_tracks.is_empty()
	for b in presets:b.disabled=not editable
	body.visible=not data.is_empty()
	grid.visible=not body.visible
	replace_fx.visible=body.visible
	replace_fx.disabled=not editable
	guide.text="选择预设创建默认动效，或点「新增」建立可独立触发的动效。" if editable else "先选择一个可见且未锁定的组件。"
	if not body.visible:return
	sync_shortcuts()
	trigger.text=Motion.TRIGGERS[data.trigger] if effect_id=="" else "绑定事件"
	trigger.tooltip_text="在交互页为此动效指定触发事件" if effect_id!="" else "在什么情况下播放"
	ease.text=Motion.EASING[data.ease]
	if not duration.has_focus():duration.text=str(int(data.ms))
	duration.editable=editable
	for b in [trigger,ease,play_btn]:b.disabled=not editable
	_show(_at)

func sync_shortcuts()->void:
	var keys=host.commands
	if _active and body.visible:
		guide.text="拖动定位，修改数值会自动加帧。"
	remove.tooltip_text="删除中间关键帧  "+keys.shortcut("delete")
	add.tooltip_text="在当前位置添加关键帧  "+keys.shortcut("add")
	curve.tooltip_text="青色为不透明度，蓝色为缩放。点击轨道定位，靠近关键帧自动吸附。\n%s 上一帧，%s 下一帧，%s 复制帧。"%[keys.shortcut("down"),keys.shortcut("up"),keys.shortcut("duplicate")]

func handle_action(id:String,focus:Control)->bool:
	if not focus or id not in ["delete","add","up","down","duplicate","cut"]:return false
	if library.is_visible_in_tree() and library.is_ancestor_of(focus):
		if not _active:return true
		if picker.disabled:new_fx.grab_focus()
		else:picker.grab_focus()
		match id:
			"delete":clear()
			"add":_new_menu()
			"duplicate":duplicate_effect()
			"up","down":
				var ids:=[""]+_tracks.keys()
				select_effect(ids[posmod(ids.find(effect_id)+(1 if id=="up" else -1),ids.size())])
			"cut":host._notify("请先在画布中选择要剪切的组件",S.GOLD)
		return true
	if not timeline.is_visible_in_tree() or not timeline.is_ancestor_of(focus):return false
	if not _active or data.is_empty() or host.doc.selected!=_id:return true
	# A tool button can become disabled immediately after changing a key.
	# Keep the keyboard in the track for the next operation.
	if focus is Button:curve.grab_focus()
	match id:
		"delete":
			if _index<0:host._notify("请先选中要删除的关键帧",S.GOLD)
			elif remove.disabled:host._notify("起点和终点必须保留",S.GOLD)
			else:_remove()
		"add":
			if _index<0:_insert()
			else:host._notify("当前位置已有关键帧",S.GOLD)
		"up","down":_jump(1 if id=="up" else -1)
		"duplicate":
			if _index<0:host._notify("请先选中要复制的关键帧",S.GOLD)
			elif _index+1>=data["keys"].size() or data["keys"][_index+1][0]-_at<=1.:
				host._notify("此帧后没有可用位置",S.GOLD)
			else:
				var next:=data.duplicate(true)
				var frame:Array=next["keys"][_index].duplicate()
				_at+=1.
				frame[0]=_at
				next["keys"].insert(_index+1,frame)
				_write(next)
		"cut":host._notify("要剪切组件，请先在画布或图层中选择它",S.GOLD)
	return true

func _choose_menu()->void:
	var choices:={"":"默认动效" if host.doc.entry.has("motion") else "默认动效 · 空"}
	for id in _tracks:
		choices[id]="%s   ·   %d ms"%[_tracks[id].name,_tracks[id].motion.ms]
	host.ui.choices(picker,choices,select_effect,effect_id)

func select_effect(id:String)->void:
	if id!="" and not _tracks.has(id):return
	stop()
	effect_id=id
	_at=0.
	refresh(host.doc.entry,_id,_active,false)

func _replace_menu()->void:
	host.ui.choices(replace_fx,Motion.PRESETS,apply)

func _new_menu()->void:
	if new_fx.disabled:return
	host.ui.choices(new_fx,Motion.PRESETS,func(id):
		_preset=id
		_name_dialog(false))

func _name_dialog(rename:bool)->void:
	if not _active or (rename and not _tracks.has(effect_id)):return
	stop()
	var initial:String=_tracks[effect_id].name if rename else Effects.unique_name(_tracks,Motion.PRESETS[_preset])
	host.ui.show("重命名动效" if rename else "新增动效","effect",400,275,"确认" if rename else "创建",_accept_name.bind(rename))
	name_input=host.ui.hint(host.ui.body,"动效名称",initial,"例如  受到攻击")
	name_input.max_length=Effects.NAME_MAX
	S.note(host.ui.body,"只改显示名，已有事件仍指向 "+effect_id if rename else "以「%s」为起点。创建后可编辑关键帧，再绑定触发事件。"%Motion.PRESETS[_preset],S.SUB,13)
	host.ui.focus(name_input)

func _accept_name(rename:bool)->void:
	var title:=name_input.text.strip_edges()
	if title.is_empty():host.ui.fail("请填写动效名称");return
	for key in _tracks:
		if (not rename or key!=effect_id) and _tracks[key].name==title:
			host.ui.fail("此组件已有同名动效，请换个名称")
			return
	host.ui.close()
	if rename:
		var next:=_tracks.duplicate()
		next[effect_id]={"name":title,"motion":data}
		host._property({"effects":next})
	else:_create(title,Motion.preset(_preset))

func _create(title:String,track:Dictionary)->void:
	if not _active or _tracks.size()>=Effects.LIMIT:return
	stop()
	var next:=_tracks.duplicate()
	var id:=Effects.create(next,title,track)
	if id=="":return
	effect_id=id
	_at=0.
	host._property({"effects":next})
	if curve.is_visible_in_tree():curve.grab_focus()
	play()

func duplicate_effect()->void:
	if duplicate_fx.disabled:return
	_create(picker.text+" 副本",data)

func _target()->Control:
	var preview=host.canvas.preview
	var active=preview.active_visuals() if preview.has_method("active_visuals") else preview.visuals
	return active.controls.get(_id)

func _track()->Motion:
	var node:=_target()
	if not is_instance_valid(node):return null
	if effect_id!="":return Effects.preview(node,effect_id,data)
	return node.get_meta(Motion.OWNER) if node.has_meta(Motion.OWNER) else null

func _write(track:Dictionary)->void:
	if not _active:return
	stop()
	if effect_id=="":
		host._property({"motion":track})
	else:
		track.trigger="manual"
		var next:=_tracks.duplicate()
		next[effect_id]={"name":_tracks[effect_id].name,"motion":track}
		host._property({"effects":next})
	seek(_at)

func apply(id:String)->void:
	if not _active:return
	var preset:=Motion.preset(id)
	if id=="tap" and not host.schema.can_press(host.doc.screen,_id,host.doc.entry):preset.trigger="enter"
	_at=0.
	_write(preset)
	if curve.is_visible_in_tree():curve.grab_focus()
	play()

func clear()->void:
	if not _active or data.is_empty():return
	var page:Dictionary=host.doc.data[host.doc.screen]
	for source in page:
		var row:Dictionary=page[source]
		var rules:Array=row.get("events",[])
		if effect_id=="":
			rules=rules+row.get("reactions",[])
			if row.has("link"):rules.append(row.link)
		for rule in rules:
			var target:String=rule.get("target","")
			if target=="":target=source
			if target==_id and rule.get("effect")=="play" and rule.get("fx","")==effect_id:
				host._notify("「%s」的事件正在使用此动效，请先修改交互绑定"%host.canvas.labels.get(source,source),S.GOLD)
				return
	stop()
	if effect_id=="":
		host._property({"motion":{}})
	else:
		var next:=_tracks.duplicate()
		next.erase(effect_id)
		effect_id=""
		_at=0.
		host._property({"effects":next})
	if new_fx.is_visible_in_tree():new_fx.grab_focus()

func _trigger()->void:
	if effect_id!="":
		host.inspector.select_tab(1)
		if bind_effect.is_valid():bind_effect.call(effect_id)
		return
	var options:=Motion.TRIGGERS.duplicate()
	if not host.schema.can_press(host.doc.screen,_id,host.doc.entry):options.erase("press")
	if host.doc.entry.get("kind") in ["label","image","frame","panel","progress"]:options.erase("hover")
	host.ui.choices(trigger,options,_field.bind("trigger"),data.trigger)

func _ease()->void:
	host.ui.choices(ease,Motion.EASING,_field.bind("ease"),data.ease)

func _field(value:Variant,key:String)->void:
	var next:=data.duplicate(true)
	next[key]=value
	_write(next)

func _duration()->void:
	if host._restoring or data.is_empty() or not _active:return
	if duration.text.is_valid_int():_field(clampf(duration.text.to_float(),40.,10000.),"ms")
	duration.text=str(int(data.ms))

func _draw()->void:
	if data.is_empty():return
	var w:=curve.size.x-10.
	for h in [8.,26.,44.]:curve.draw_line(Vector2(5,h),Vector2(w+5,h),S.EDGE)
	if _width!=w:_paths.clear();_width=w
	for item in [[3,S.ACCENT,100.],[4,S.SKY,160.]]:
		if not _paths.has(item[0]):
			var points:=PackedVector2Array()
			for i in 51:
				var pose:=Motion.sample(data,i*2.)
				points.append(Vector2(5.+w*i*.02,44.-36.*clampf(pose[item[0]]/item[2],0.,1.)))
			_paths[item[0]]=points
		curve.draw_polyline(_paths[item[0]],item[1],1.5,true)
	for point in data["keys"]:
		var x:float=5.+point[0]*w*.01
		curve.draw_line(Vector2(x,4),Vector2(x,48),Color(S.INK,.25))
		curve.draw_circle(Vector2(x,26),4.,S.GOLD if point[0]==_at else S.SUB)
	var t:=5.+_at*w*.01
	curve.draw_line(Vector2(t,1),Vector2(t,51),S.GOLD,1.5)
	if curve.has_focus():curve.draw_rect(Rect2(Vector2.ZERO,curve.size),S.ACCENT,false,1.)

func _seek_click(e:InputEvent)->void:
	if e is InputEventMouseButton and e.pressed and e.button_index==MOUSE_BUTTON_LEFT:curve.grab_focus()
	elif not (e is InputEventMouseMotion and e.button_mask&MOUSE_BUTTON_MASK_LEFT):return
	var t:=clampf(roundf((e.position.x-5.)/maxf(1.,curve.size.x-10.)*100.),0.,100.)
	for frame in data["keys"]:
		if absf(frame[0]-t)<=2.:t=frame[0];break
	seek(t)

func _show(t:float)->void:
	_at=roundf(t)
	scrub.set_value_no_signal(_at)
	stamp.text="%d ms  ·  %d%%"%[roundi(_at*data.ms*.01),_at]
	_index=-1
	for i in data["keys"].size():
		if data["keys"][i][0]==_at:_index=i;break
	add.text="帧 %d / %d"%[_index+1,data["keys"].size()] if _index>=0 else "加帧"
	add.disabled=_index>=0 or not _active
	remove.disabled=_index<=0 or _index==data["keys"].size()-1 or not _active
	var pose:=Motion.sample(data,_at)
	for i in fields:
		fields[i].editable=_active
		if not fields[i].has_focus():fields[i].text=S.dec(pose[i],1)
	curve.queue_redraw()

func seek(t:float)->void:
	if data.is_empty() or not _active:return
	stop()
	current=_track()
	if current:current.seek(t)
	_show(t)

func play()->void:
	if data.is_empty():return
	stop()
	current=_track()
	if not current:return
	running=host.create_tween()
	running.tween_method(_step,0.,100.,data.ms*.001)
	if effect_id!="":running.finished.connect(stop,CONNECT_ONE_SHOT)

func _step(t:float)->void:
	if not current or not is_instance_valid(current.node) or current.effect_id!=effect_id or not current.node.is_visible_in_tree():stop();return
	current.seek(t)
	_show(t)

func stop()->void:
	if running:running.kill();running=null
	if current:current.stop();current=null

func _jump(by:int)->void:
	var keys:Array=data["keys"].duplicate()
	if by<0:keys.reverse()
	for point in keys:
		if (point[0]-_at)*by>0:seek(point[0]);return

func _change(index:int)->void:
	if host._restoring or not _active or data.is_empty():return
	var raw:String=fields[index].text
	if not S.valid_number(raw):_show(_at);return
	var value:=clampf(raw.to_float(),Motion.LIMITS[index][0],Motion.LIMITS[index][1])
	if S.dec(Motion.sample(data,_at)[index],1)==raw:return
	_insert(index,value)

func _insert(index:=-1,value:=0.)->void:
	if add.has_focus():curve.grab_focus()
	var next:=data.duplicate(true)
	var point:=Motion.sample(data,_at)
	if index>0:point[index]=value
	if _index>=0:next["keys"][_index]=point
	else:
		var i:=1
		while next["keys"][i][0]<_at:i+=1
		next["keys"].insert(i,point)
	_write(next)

func _remove()->void:
	if _index<=0 or _index>=data["keys"].size()-1:return
	if remove.has_focus():curve.grab_focus()
	var next:=data.duplicate(true)
	next["keys"].remove_at(_index)
	_write(next)
