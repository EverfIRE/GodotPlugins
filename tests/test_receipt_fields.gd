extends SceneTree
## Edit an isolated legacy library with a real standalone workshop. No player
## profile, project catalog, or workshop draft is reused by this test.
const Studio=preload("res://addons/ef_world/editor/story/studio.gd")
const Lib=Studio.Lib
const Doc=Studio.Doc
var view:=SubViewport.new()
var ui:Studio
var path:="user://quest_panel_%d_%d.json"%[OS.get_process_id(),Time.get_ticks_usec()]
var checks:=0
var failures:=0

func _initialize():run.call_deferred()

func check(ok:bool,label:String):
	checks+=1
	if not ok:
		failures+=1
		push_error(label)

func wait_ui():
	for i in 5:await process_frame

func click(control:Control):
	for down in [true,false]:
		var event:=InputEventMouseButton.new()
		event.button_index=MOUSE_BUTTON_LEFT
		event.pressed=down
		event.position=control.get_global_rect().get_center()
		event.global_position=event.position
		view.push_input(event,true)
	await wait_ui()

func capture(label:String):
	if not "--capture" in OS.get_cmdline_user_args():return
	await wait_ui()
	await RenderingServer.frame_post_draw
	var file:=OS.get_environment("TEMP").path_join("quest_panel_"+label+".png")
	check(view.get_texture().get_image().save_png(file)==OK,"capture")

func fixture()->Dictionary:
	var data:=Lib.BASE.duplicate(true)
	data.objects=[
		{"id":"show","kind":"演出","name":"发出信号","text":"打开备用信号灯","cue":"fx.beacon","external":true},
		{"id":"talk","kind":"对话","name":"无线电","text":"收到，请回答。","external":true},
		{"id":"used","kind":"对话","name":"值班室","handler_id":"radio.desk","external":true},
		{"id":"ok","kind":"结局","name":"信号确认"},
		{"id":"problem","kind":"结局","name":"联系中断"}]
	for id in ["show","talk","used"]:
		data.links.append({"id":id+"_ok","from":id,"port":"next","to":"ok"})
		if id!="show":data.links.append({"id":id+"_failed","from":id,"port":"failed","to":"problem"})
	data.boards[0].entry="show"
	data.boards[0].pos={"show":[0,120],"ok":[300,0],"problem":[300,200],"talk":[0,360],"used":[0,555]}
	return data

func field(id:String):
	return ui.controls.find_child(id,true,false)

func press(id:String):
	var button=field(id)
	if not button or button.disabled:
		check(false,"missing or disabled button "+id)
		return
	button.pressed.emit()

func type_in(id:String,value:String):
	var edit=field(id)
	edit.text=value
	edit.focus_exited.emit()

func shown(text:String)->bool:
	for label in ui.controls.find_children("*","Label",true,false):
		if label.is_visible_in_tree() and label.text.contains(text):return true
	return false

func run():
	path="user://receipt_fields_%d_%d.json"%[OS.get_process_id(),Time.get_ticks_usec()]
	check(Doc.Store.write(fixture(),path)==OK,"write fixture")
	view.size=Vector2i(1480,950)
	view.render_target_update_mode=SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	ui=Studio.new()
	ui.start_path=path
	view.add_child(ui)
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await wait_ui()
	ui.select("show")
	check(field("ReceiptID")!=null,"receipt configuration in inspector")
	if field("ReceiptID"):await exercise()
	ui.doc.discard(ui.doc.draft)
	view.queue_free()
	await wait_ui()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("RECEIPT_FIELDS checks=",checks," failures=",failures)
	quit(int(failures>0))

func check_invalid():
	for reason in ["missing","duplicate","unexpected","condition","id","seconds"]:
		var probe:=Doc.new()
		probe.data=fixture()
		if reason!="missing":
			probe.data.links.append({"id":"failed","from":"show","to":"problem","port":"failed"})
		match reason:
			"duplicate":probe.data.links.append({"id":"extra","from":"show","to":"ok","port":"next"})
			"unexpected":probe.data.links.back().port="missed"
			"condition":probe.data.links.back().condition={"op":"all","children":[]}
			"id":probe.data.objects.front().handler_id="not valid"
			"seconds":probe.data.objects.front().timeout_seconds=-1.0
		probe.reindex()
		var errors:=probe.issues(ui.catalogs).filter(func(issue):return issue.blocking)
		check(errors.size()==1 and errors.front().id=="show","one actionable diagnostic for "+reason)

func exercise():
	check_invalid()
	ui.handler_ids=PackedStringArray(["project.signal","project.signal","bad id"])
	ui.panel()
	check(shown("fx.beacon") and not ui.doc.dirty,"existing cue fallback, no automatic edit")
	check(not ui.validate() and ui.errors.has("show") and field("ReceiptConnectFailed")!=null,"missing failure branch is blocking")
	await capture("receipt_missing")
	press("ReceiptConnectFailed")
	check("problem" in ui.ui.filtered,"connect missing exit from inspector")
	ui.ui._choose("problem")
	ui.select("show")
	check(ui.validate() and not field("ReceiptConnectFailed"),"both exits connected")
	ui.edit("断开继续",func():ui.doc.data.links.erase(ui.doc.edges.show[0]))
	check(not ui.validate() and field("ReceiptConnectNext")!=null,"next branch is also required")
	ui.step(false)
	field("ExternalReceipt").button_pressed=false
	check(not field("ReceiptID") and not ui.validate(),"internal dialogue hides receipt settings, stale failure link remains visible")
	ui.step(false)
	press("ReceiptChoices")
	check("project.signal" in ui.ui.filtered and "radio.desk" in ui.ui.filtered and "bad id" not in ui.ui.filtered,"project and existing IDs")
	ui.ui._choose("project.signal")
	check(ui.doc.objects.show.handler_id=="project.signal","picked project handler")
	press("ReceiptChoices")
	check("radio.desk" in ui.ui.filtered,"existing handler still selectable")
	ui.ui.hide_menu()
	type_in("ReceiptID","bad id")
	check(ui.doc.objects.show.handler_id=="project.signal","invalid ID not applied")
	await wait_ui()
	type_in("ReceiptID","town:信号/夜间-1")
	check(ui.doc.objects.show.handler_id=="town:信号/夜间-1" and shown("工程清单"),"custom IDs accepted with a registration hint")
	for value in ["-1","86401","invalid"]:
		type_in("ReceiptTimeoutSeconds",value)
		await wait_ui()
		check(not ui.doc.objects.show.has("timeout_seconds"),"invalid timeout rejected "+value)
	type_in("ReceiptTimeoutSeconds","86400")
	check(ui.doc.objects.show.timeout_seconds==86400,"maximum timeout")
	type_in("ReceiptTimeoutSeconds","1.25")
	ui.step(false)
	check(ui.doc.objects.show.timeout_seconds==86400,"undo timeout")
	ui.step(true)
	check(ui.doc.objects.show.timeout_seconds==1.25,"redo timeout")
	await capture("receipt_config")
	ui.select("talk")
	check(shown("talk") and field("ReceiptID").text.is_empty(),"legacy dialogue uses node ID")
	type_in("ReceiptID","radio.help")
	type_in("ReceiptTimeoutSeconds","0")
	check(ui.validate() and ui.doc.save()=="","save valid library")
	var reopened:=Doc.new()
	reopened.open(path)
	check(reopened.objects.show.handler_id=="town:信号/夜间-1" and reopened.objects.show.timeout_seconds==1.25 and reopened.objects.talk.handler_id=="radio.help","fields survive reopen")
	var stamp:int=ui.doc.stamp
	for result in ["Success","Failure","Cancel","Timeout"]:
		ui.play("show")
		await wait_ui()
		check(ui.sim.status=="external" and shown("town:信号/夜间-1"),"isolated receipt rehearsal "+result)
		if result=="Success":await capture("receipt_rehearsal")
		press("Receipt"+result)
		check(ui.sim.current==("ok" if result=="Success" else "problem"),"receipt route "+result)
		ui.rehearsal.undo()
		check(ui.sim.current=="show" and ui.sim.status=="external","rewind receipt "+result)
	ui.play("talk")
	await wait_ui()
	check(field("ReceiptTimeout").disabled,"zero means no automatic timeout")
	ui.rehearsal.respond(ui.sim.pending.request_id-1,true,"成功")
	check(ui.sim.status=="external" and ui.rehearsal.stack.is_empty(),"stale request ignored without undo entry")
	press("ReceiptSuccess")
	check(ui.sim.current=="ok" and ui.doc.stamp==stamp and not ui.doc.dirty,"dialogue receipt does not change authoring data")
