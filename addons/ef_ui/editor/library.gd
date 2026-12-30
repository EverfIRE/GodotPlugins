@tool
extends RefCounted
## Templates use the same schema and validation as manually authored widgets.
const S:=preload("skin.gd")
const Motion:=preload("../runtime/motion.gd")
const ICONS:={"label":"edit","image":"library","panel":"box","button":"bolt","check":"check","slider":"inspect","progress":"phase","input":"menu"}
const TEMPLATES:={"message":["状态通知","图层组合与入场动效","event"],"choice":["确认对话框","点击动作和显隐联动","check"],"volume":["音量设置","滑块与进度条共享数据","phase"]}

static func gallery(host)->void:
	var ui=host.ui
	ui.show("组件库","library",610,540)
	S.label(ui.body,"基础组件",14,S.INK,true)
	var grid:=GridContainer.new()
	grid.columns=4
	grid.add_theme_constant_override("h_separation",7)
	grid.add_theme_constant_override("v_separation",7)
	ui.body.add_child(grid)
	var kinds:Dictionary=host.schema.kinds(host.doc.screen)
	for key in kinds:
		var b:=S.btn(grid,kinds[key],ICONS[key],func():ui.close();host._add(key),"插入到画布中央","outline",S.ACCENT,44)
		S.fill(b)
	S.line(ui.body)
	S.label(ui.body,"组合模板",14,S.INK,true)
	for key in TEMPLATES:
		if key!="message" and host.schema.GROUP!="":continue
		var row:=S.row(S.panel(ui.body,S.CARD,11,6,7,S.EDGE),9)
		var desc:Array=TEMPLATES[key]
		S.icon(row,desc[2],S.ACCENT,18)
		S.label(row,desc[0],13,S.INK,true)
		S.cut(S.label(row,desc[1],12,S.SUB))
		S.btn(row,"插入","plus",func():ui.close();host._insert(preset(key)),"创建可修改的组合，可整体撤销","tint",S.ACCENT,29)
	if host.schema.GROUP=="":
		var tools:=S.row(ui.body,8)
		S.fill(S.btn(tools,"导入布局片段","drop",func():ui.close();host._file("import"),"引用其他布局，重新分配控件 ID","outline"))
		var export_btn:=S.btn(tools,"保存选中组件","save",func():ui.close();host._file("fragment"),"包含组合成员及内部动作引用","outline")
		export_btn.disabled=host.doc.selected==""
		S.fill(export_btn)

static func preset(key:String)->Dictionary:
	var data:={}
	var width:=460.
	var height:float={"message":110.,"choice":214.,"volume":264.}[key]
	var title:String=TEMPLATES[key][0]
	data.widget_1={"x":0.,"y":0.,"scale":1.,"kind":"frame","text":title,"fw":width,"fh":height}
	var add:=func(kind:String,caption:String,x:float,y:float,style:Dictionary):
		var row:={"x":0.,"y":0.,"scale":1.,"frame":"widget_1","home_x":width*.5+x,"home_y":height*.5+y,"text":caption,"kind":kind}
		row.merge(style,true)
		data["widget_%d"%(data.size()+1)]=row
	add.call("panel","底板",0.,0.,{"sx":width/230.,"sy":height/86.,"rounding":7.,"edge":"35535c","line":1.,"shadow":6.,"fill":"182534","order":-1.})
	match key:
		"message":
			data.widget_1.motion=Motion.preset("rise")
			add.call("label","已保存",0.,-16.,{"font_px":22.,"ink":"7ce8d3"})
			add.call("label","所有变更都已保存",0.,17.,{"font_px":15.,"ink":"c1ccdb"})
		"choice":
			add.call("label","确认应用更改？",0.,-56.,{"font_px":23.})
			add.call("label","你可以稍后重新调整",0.,-16.,{"font_px":16.,"ink":"bacadd"})
			add.call("button","取消",-72.,50.,{"action":"cancel","link":{"effect":"hide","target":"widget_1"}})
			add.call("button","确认",72.,50.,{"action":"confirm","fill":"087d69","hover_fill":"129b83","link":{"effect":"hide","target":"widget_1"}})
		"volume":
			var bind:={"key":"volume","prop":"value"}
			add.call("label","环境音量",0.,-81.,{"font_px":23.})
			add.call("slider","音量",0.,-25.,{"sx":1.55,"binding":bind,"value":65.})
			add.call("progress","音量指示",0.,20.,{"sx":1.5,"binding":bind,"value":65.,"bar_fill":"166b72"})
			add.call("button","切换指示",0.,81.,{"action":"toggle","link":{"effect":"toggle","target":"widget_5"},"motion":Motion.preset("tap")})
	return data
