extends SceneTree
## Test shader/overlay switching without modifying any project resource.
const Surface:=preload("../runtime/surface.gd")
const Studio:=preload("../editor/studio.gd")
const SAMPLE:="res://addons/ef_ui/runtime/accent.gdshader"
var path:="user://ef_surface_%s_%s"%[OS.get_process_id(),Time.get_ticks_usec()]
var checks:=0
var errors:=0

func _initialize():run.call_deferred()

func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:
		errors+=1
		push_error("EF_UI SURFACE "+label)

func frames()->void:
	for i in 3:await process_frame

func shot(label:String)->void:
	if DisplayServer.get_name()=="headless":return
	for item in OS.get_cmdline_user_args():
		if item.begins_with("--shots="):
			await frames()
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png(item.trim_prefix("--shots=").path_join("surface_"+label+".png"))

func validation()->void:
	check(Surface.valid({}),"legacy row")
	for bad in [null,[],{"mode":"unknown"},{"mode":"glaze","strength":INF},{"mode":"sweep","speed":0},
		{"mode":"pulse","radius":-1},{"mode":"outline","tint":"bad"},{"mode":"pulse","foo":"bar"},
		{"mode":"shader","path":"user://test.gdshader"},{"mode":"shader","path":"res://x/../"+SAMPLE.trim_prefix("res://")},
		{"mode":"shader","path":"res://addons/ef_ui/runtime/surface.gd"},{"mode":"shader","path":SAMPLE,"source":"raw"},
		{"mode":"shader","path":SAMPLE,"placement":"hidden"},{"mode":"shader","path":SAMPLE,"params":{"bands":2.4}},
		{"mode":"shader","path":SAMPLE,"params":{"accent":"not_a_color"}},{"mode":"shader","path":SAMPLE,"params":{"speed":9.}},
		{"mode":"shader","path":SAMPLE,"params":{"animate":"true"}},{"mode":"shader","path":SAMPLE,"params":{"unknown":4}}]:
		check(not Surface.valid(bad),"reject malformed style")
	var shader:=Surface.project_shader(SAMPLE)
	check(shader!=null and Surface.parameters(shader).size()==5,"project shader uniform metadata")
	check(Surface.dependencies({"mode":"shader","path":SAMPLE})==[shader] and Surface.dependencies({}).is_empty(),"only referenced resources are exported")

func runtime()->void:
	var widget:=Button.new()
	widget.text="Test"
	widget.size=Vector2(128,48)
	widget.focus_mode=Control.FOCUS_NONE
	widget.mouse_filter=Control.MOUSE_FILTER_STOP
	var original:=CanvasItemMaterial.new()
	widget.material=original
	widget.use_parent_material=true
	root.add_child(widget)
	Surface.apply(widget,{})
	check(not widget.has_meta(Surface.META),"inactive widgets carry no style state")
	var regular:=widget.get_child_count()
	var total:=widget.get_child_count(true)
	for mode in Surface.MODES:
		if mode=="":continue
		var data:={"mode":mode}
		if mode=="shader":data.merge({"path":SAMPLE,"params":{"strength":.25,"bands":4.,"animate":false,"accent":"fb231cff"}})
		check(Surface.valid(data),"valid "+mode)
		Surface.apply(widget,data)
		var active:Surface.Applied=widget.get_meta(Surface.META)
		Surface.apply(widget,data.duplicate(true))
		check(active==widget.get_meta(Surface.META) and active.skin.shader!=null,"cached "+mode)
		check(regular==widget.get_child_count() and widget.mouse_filter==Control.MOUSE_FILTER_STOP and widget.focus_mode==Control.FOCUS_NONE,"preserve input and hierarchy "+mode)
		if mode in ["shader","duotone"]:
			check(widget.material==active.skin and not widget.use_parent_material,"local shader "+mode)
		else:
			check(widget.material==original and widget.get_child_count(true)==total+1 and not active.decoration.is_processing(),"decorative layer only "+mode)
			widget.size+=Vector2(1,2)
			check(active.skin.get_shader_parameter("pixels")==widget.size,"resize "+mode)
	var skin:=widget.material as ShaderMaterial
	check(skin.get_shader_parameter("accent")==Color("fb231c") and skin.get_shader_parameter("bands")==4 and skin.get_shader_parameter("animate")==false,"typed custom uniforms")
	Surface.apply(widget,{"mode":"shader","path":SAMPLE,"placement":"back"})
	var current:Surface.Applied=widget.get_meta(Surface.META)
	check(current.decoration.show_behind_parent and widget.material==original and widget.use_parent_material,"restore material before backdrop")
	Surface.apply(widget,{})
	check(not widget.has_meta(Surface.META) and widget.get_child_count(true)==total,"clear overlay")
	Surface.apply(widget,{"mode":"duotone"})
	Surface.apply(widget,{})
	check(widget.material==original and widget.use_parent_material,"restore original shader and inheritance")
	widget.free()

func inspector()->void:
	var editor:=Studio.new()
	editor.start_path=path+".json"
	root.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames()
	editor._add("button")
	editor._property({"text":"确认配置","sx":2.,"sy":1.5})
	var panel=editor.inspector.surface
	var button:Button=editor.canvas.preview.widget("widget_1")
	panel._choose("sweep")
	panel.fields.speed.field.text="0.45"
	panel._number("speed")
	panel._picked(Color("fbd447"),"tint")
	check(is_equal_approx(editor.doc.entry.surface.speed,.45) and editor.doc.entry.surface.tint=="fbd447ff","customize motion")
	await frames()
	editor.inspector.scroll.ensure_control_visible(panel.root)
	await shot("sweep")
	panel.reset.pressed.emit()
	check(not editor.doc.entry.has("surface") and not button.has_meta(Surface.META),"reset in editor")
	editor.step(false)
	check(editor.doc.entry.surface.mode=="sweep" and button.has_meta(Surface.META),"restore via undo")
	panel._choose("shader")
	panel.fields.bands.field.text="8"
	panel._number("bands")
	panel._picked(Color("55ee99"),"accent")
	check(panel.fields.size()==5 and editor.doc.entry.surface.params.bands==8 and button.material.get_shader_parameter("bands")==8,"edit shader parameters")
	await frames()
	editor.inspector.scroll.ensure_control_visible(panel.root)
	await shot("shader")
	panel.fields.bands.reset.pressed.emit()
	check(not editor.doc.entry.surface.params.has("bands"),"reset one parameter")
	editor._copy()
	editor._add("label")
	editor._paste()
	check(editor.doc.entry.surface==editor.doc.data.canvas.widget_1.surface,"copy style")
	editor.save()
	editor._reload()
	check(editor.schema.validate(editor.doc.data)=="" and editor.doc.entry.surface.params.accent=="55ee99ff","save and reopen")
	check(editor.export_scene(path+".tscn")==OK,"pack scene")
	var ui=load(path+".tscn").instantiate()
	root.add_child(ui)
	await frames()
	check(ui.surface_dependencies==[Surface.project_shader(SAMPLE)],"exported resources deduplicated")
	check(ui.widget("widget_1").material.get_shader_parameter("accent")==Color("55ee99") and ui.widget("widget_2").material!=ui.widget("widget_1").material,"scene reload and per-widget parameters")
	ui.queue_free()
	editor.queue_free()
	await process_frame
	for ext in [".json",".tscn"]:DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))

func run()->void:
	validation()
	runtime()
	await inspector()
	print("EF_UI SURFACE checks=",checks," failures=",errors)
	quit(int(errors>0))
