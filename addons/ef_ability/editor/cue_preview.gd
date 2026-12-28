@tool
extends Control
## Generic time preview. Only timeline packets are read. No game assets or scene scripts run.
const S = preload("skin.gd")
const Rules = preload("res://addons/ef_ability/runtime/ability_rules.gd")
const TINT := {"vfx":S.ORANGE,"animation":S.ACCENT,"audio":S.SKY,"camera":S.GOLD,"ui":S.LILAC,"custom":S.SUB}
var items: Array = []
var length := 0.0
var elapsed := 0.0
var playing := false
var _drag := false

func _init():
	name = "CuePreview"
	custom_minimum_size.y = 126
	clip_contents = true
	mouse_default_cursor_shape = CURSOR_POINTING_HAND
	tooltip_text = "左下角播放或暂停，拖动时间条预览表现的开始和结束。图形代表通道、目标和强度。"
	set_process(false)

func configure(rows: Array, duration: float):
	items.clear()
	var active := {}
	length = duration
	for row in rows:
		if not row.has("packet"): continue
		var p: Dictionary = row.packet
		match p.event:
			"OnActive","Executed":
				var entry := {"packet":p,"start":row.time,"end":row.time + (p.duration if p.duration>0 else 0.42)}
				if p.event=="OnActive": active[p.handle] = entry
				items.append(entry)
			"Removed":
				if active.has(p.handle):
					active[p.handle].end = row.time
					active.erase(p.handle)
	for entry in items: length = maxf(length,entry.end)
	_drag = false
	elapsed = 0
	visible = not items.is_empty()
	_play(visible and length > 0)

func _play(enabled: bool):
	playing = enabled
	set_process(enabled)
	queue_redraw()

func _process(delta: float):
	if not is_visible_in_tree(): return
	elapsed = minf(length,elapsed + delta)
	if elapsed>=length: _play(false)
	queue_redraw()

func _gui_input(event: InputEvent):
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		_drag = false
		if not event.pressed or event.position.y < 90: return
		accept_event()
		if event.position.x < 39:
			if elapsed>=length: elapsed = 0
			_play(not playing)
			return
		_drag = true
		_play(false)
	if _drag and (event is InputEventMouseButton or event is InputEventMouseMotion):
		elapsed = length * clampf((event.position.x-45)/maxf(1,size.x-157),0,1)
		queue_redraw()

func _draw():
	var w := size.x
	draw_style_box(S.box(S.BG,9,S.EDGE),Rect2(Vector2.ZERO,size))
	var src := Vector2(w*0.23,57)
	var dst := Vector2(w*0.77,57)
	draw_dashed_line(src,dst,S.LINE,1,5)
	for pt in [src,dst]:
		draw_circle(pt,16,S.CARD)
		draw_arc(pt,16,0,TAU,32,S.LINE,1.2,true)
		draw_string(S.font(),pt+Vector2(-15,4),"自身" if pt==src else "目标",HORIZONTAL_ALIGNMENT_CENTER,30,11,S.SUB)
	var title := "表现时序"
	var color := S.SUB
	var track := maxf(1,w-157)
	draw_line(Vector2(45,106),Vector2(45+track,106),S.LINE,3)
	for entry in items:
		var p: Dictionary = entry.packet
		var tint: Color = TINT[p.channel]
		var x: float = 45+track*entry.start/maxf(0.001,length)
		draw_line(Vector2(x,99),Vector2(x,103),tint,2)
		if elapsed<entry.start or elapsed>=entry.end: continue
		var pt := src if p.target=="self" else dst
		var t: float = (elapsed-entry.start)/maxf(0.001,entry.end-entry.start)
		var radius := 23.0+clampf(absf(p.magnitude),0,7)*1.2+(5 if p.target=="area" else 0)
		var pulse := sin(PI*t)
		draw_circle(pt,radius,Color(tint,0.12*pulse),true,-1,true)
		draw_arc(pt,radius*(0.8+pulse*0.2),t*TAU,t*TAU+PI*1.68,44,Color(tint,0.9),1.8,true)
		for i in 8:
			var offset := Vector2.from_angle(TAU*i/8+t*1.4)*(radius+5*pulse)
			draw_circle(pt+offset,1.8,Color(tint,pulse),true,-1,true)
		title = Rules.CHANNELS[p.channel] + "   ·   " + p.binding
		color = tint
	draw_string(S.font(true),Vector2(9,18),title,HORIZONTAL_ALIGNMENT_CENTER,w-18,12,color)
	draw_texture(S.ic("pause" if playing else "play",S.ACCENT,18),Vector2(13,97))
	var pos := Vector2(45+track*elapsed/maxf(0.001,length),106)
	draw_line(Vector2(45,106),pos,S.ACCENT,3)
	draw_circle(pos,4,S.ACCENT,true,-1,true)
	draw_string(S.font(false,true),Vector2(w-110,111),"%.2f / %.2fs" % [elapsed,length],HORIZONTAL_ALIGNMENT_RIGHT,98,11,S.SUB)
