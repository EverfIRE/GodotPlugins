extends SceneTree
## Checks visual state across style changes, undo, JSON and packed scenes.
const Studio:=preload("../editor/studio.gd")
const K:=preload("../runtime/widgets.gd")
var checks:=0
var errors:=0
var path:="user://ef_appearance_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]

func _initialize():run.call_deferred()

func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:
		errors+=1
		push_error("EF_UI APPEARANCE "+label)

func run()->void:
	for invalid in [null,[],{"blend":"noise"},{"angle":INF},{"corners":[0,1,2]},{"edges":[3,-1,0,1]},
		{"text_shade":"123g42"},{"wrap":1},{"leading":2.9},{"tracking":-5},{"surface_alpha":101},{"file":""}]:
		check(not K.valid_paint(invalid),"invalid style")
	check(K.valid_paint({}),"legacy layout")
	var editor:=Studio.new()
	editor.start_path=path+".json"
	root.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await process_frame
	await process_frame
	editor._add("button")
	editor._property({"text":"提交","shadow":8,"x":-155.,"sx":1.5,"sy":1.5})
	var inspector=editor.inspector.appearance
	var button:Button=editor.canvas.preview.widget("widget_1")
	var original:Color=button.get_theme_stylebox("normal").bg_color
	check(not button.has_node("EFGradientFill"),"no material on solid fill")
	inspector.open.pressed.emit()
	inspector.pills[0].pressed.emit()
	check(editor.doc.entry.paint.blend=="linear","linear preset")
	var gradient:=button.get_node("EFGradientFill") as K.Ramp
	check(gradient.show_behind_parent and gradient.mouse_filter==Control.MOUSE_FILTER_IGNORE,"background has no input")
	editor.step(false)
	check(not button.has_node("EFGradientFill") and button.get_theme_stylebox("normal").draw_center,"undo restores native fill")
	editor.step(true)
	inspector._choose_mode("radial")
	inspector._toggle_quad("edges")
	inspector.fields.edges3[0].text="4"
	inspector._commit("edges3")
	inspector.fields.corners2[0].text="0"
	inspector._commit("corners2")
	inspector.fields.shade_x[0].text="-3"
	inspector._commit("shade_x")
	inspector._picked(Color("231e5766"),"shade")
	var ramp:=button.get_node("EFGradientFill") as K.Ramp
	check(ramp.surface.get_shader_parameter("radial"),"radial shader")
	var backdrop:=ramp.shadow.get_theme_stylebox("panel") as StyleBoxFlat
	check(backdrop.shadow_size==8 and backdrop.shadow_offset.x==-3 and backdrop.shadow_color==Color("231e5766"),"offset shadow is below gradient")
	for state in K.STATES:
		var skin:=button.get_theme_stylebox(state) as StyleBoxFlat
		check(skin.corner_radius_top_left==10 and skin.corner_radius_bottom_right==0,"independent corners")
		check(skin.border_width_bottom==4 and skin.border_width_top==1,"independent borders")
		check(skin.shadow_offset.x==-3 and skin.shadow_color==Color("231e5766"),"shadow color and displacement")
	# On a short button a single radius can be larger than half its height.
	ramp.offset_bottom=12.-button.size.y
	var radii:Vector4=ramp.surface.get_shader_parameter("radii")
	check(is_equal_approx(radii.x,6.) and radii.y==10. and radii.z==0. and radii.w==6.,"asymmetric radii scale only for overlapping pairs")
	ramp.offset_bottom=0.
	inspector.reset.pressed.emit()
	check(not button.has_node("EFGradientFill") and button.get_theme_stylebox("normal").bg_color==original,"reset keeps base colors")
	editor.step(false)
	editor._add("panel")
	editor._property({"paint":{"blend":"linear","angle":90.,"end_color":"376b7aff","surface_alpha":60.}})
	var panel:Panel=editor.canvas.preview.widget("widget_2")
	check(panel.has_node("EFGradientFill") and panel.get_theme_stylebox("panel").bg_color.a<.6,"translucent surface")
	check(panel.get_node("EFGradientFill").shadow==null,"gradient without shadow needs no backdrop")
	editor._add("label")
	var label:Label=editor.canvas.preview.widget("widget_3")
	inspector.pills[0].pressed.emit()
	inspector._toggle_shadow()
	inspector._toggle_wrap()
	inspector.fields.leading[0].text="8"
	inspector._commit("leading")
	var font:=label.get_theme_font("font") as FontVariation
	check(font!=null and font.spacing_glyph==2 and is_equal_approx(font.variation_embolden,.10),"typography")
	check(label.has_theme_color_override("font_shadow_color") and label.get_theme_constant("line_spacing")==8 and label.autowrap_mode==TextServer.AUTOWRAP_WORD_SMART,"wrapped text and shadow")
	inspector.reset.pressed.emit()
	check(not label.has_theme_font_override("font") and not label.has_theme_color_override("font_shadow_color") and label.autowrap_mode==TextServer.AUTOWRAP_OFF,"reset label")
	editor.step(false)
	editor.save()
	var model:Dictionary=editor.schema.read(editor.start_path)
	check(model.error=="" and model.data==editor.doc.data,"JSON paint roundtrip")
	check(editor.export_scene(path+".tscn")==OK,"scene export")
	var ui=load(path+".tscn").instantiate()
	root.add_child(ui)
	await process_frame
	check(ui.widget("widget_1").has_node("EFGradientFill") and ui.widget("widget_2").has_node("EFGradientFill"),"packed scene gradients")
	check(ui.widget("widget_3").get_theme_font("font").spacing_glyph==2,"packed scene font")
	ui.queue_free()
	editor.queue_free()
	await process_frame
	for ext in [".json",".tscn"]:DirAccess.remove_absolute(ProjectSettings.globalize_path(path+ext))
	print("EF_UI APPEARANCE checks=",checks," failures=",errors)
	quit(int(errors>0))
