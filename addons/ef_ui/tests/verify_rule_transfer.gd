extends SceneTree
## End-to-end trial and clipboard checks against the standalone editor.
const Studio:=preload("../editor/studio.gd")
const G:=Studio.Geometry
const TARGET:="widget_1"
const SOURCE:="widget_2"
var path:="user://ef_rule_transfer_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]
var editor:=Studio.new()
var checks:=0
var failures:=0

func _initialize()->void:run.call_deferred()

func check(ok:bool,label:String)->void:
	checks+=1
	if not ok:
		failures+=1
		push_error("EF_UI RULE TRANSFER "+label)

func frames()->void:
	for i in 3:await process_frame

func create_sample()->void:
	editor._add("button")
	editor._property({"text":"目标","x":-140.,"hotkey":"ui_primary","motion":G.Motion.preset("tap"),
		"effects":{"hit":{"name":"预警","motion":G.Motion.preset("turn")}},
		"events":[{"on":"while","key":"active_test","effect":"visible"},
			{"on":"event","key":"warning","effect":"play","target":"","fx":"hit"},
			{"on":"event","key":"notify","effect":"play"}]})
	editor._add("button")
	editor._property({"text":"控制","x":140.,"hotkey":"ui_secondary","events":[
		{"on":"press","effect":"hide","target":TARGET},
		{"on":"release","effect":"show","target":TARGET},
		{"on":"click","effect":"play","target":TARGET,"fx":"hit"},
		{"on":"start","key":"amount","op":"gt","value":32.,"effect":"hide","target":TARGET},
		{"on":"end","key":"amount","op":"gt","value":32.,"effect":"show","target":TARGET},
		{"on":"event","key":"open","effect":"play","target":TARGET},
		{"on":"while","key":"busy","op":"not","effect":"visible"}]})
	var expected:=editor.doc.data.duplicate(true)
	editor.save()
	editor._reload()
	check(not editor.doc.dirty and editor.doc.data==expected,"save and reopen event targets, defaults, named effects and action IDs")

func trial()->void:
	var doc:=editor.doc
	var original:=doc.data.duplicate(true)
	editor._test_run()
	await frames()
	var tester=editor._tester
	check(tester!=null,"open trial")
	if not tester:return
	var target:Control=tester.preview.widget(TARGET)
	var source:BaseButton=tester.preview.widget(SOURCE)
	check(tester.states.size()==3 and tester.pulses.size()==3,"only referenced states and pulses")
	check(tester.states.busy==editor.schema.STATES.busy and tester.pulses.notify==editor.schema.PULSES.notify,"built-in labels")
	check(not target.visible and source.visible and editor.canvas.preview.widget(TARGET).visible,"trial only gates and initial false values")
	check(not tester.set_state("active_test",1) and not tester.set_state("amount",true) and not tester.pulse("missing"),"reject wrong simulation inputs")
	tester.toggle_btn.pressed.emit()
	check(target.visible,"toggle custom boolean state")
	check(tester.pulse("warning") and target.has_meta(G.Effects.ACTIVE),"custom pulse plays named effect")
	check(tester.pulse("notify") and not target.has_meta(G.Effects.ACTIVE),"default effect replaces named effect")
	source.button_down.emit()
	check(not target.visible,"button down")
	source.button_up.emit()
	check(target.visible,"button up")
	source.pressed.emit()
	check(target.has_meta(G.Effects.ACTIVE),"click reaches another widget")
	tester.state_menu.select(1)
	tester.state_menu.item_selected.emit(1)
	tester.amount.text="invalid"
	tester.update_btn.pressed.emit()
	check(target.visible and tester.values.amount==0.,"invalid input does not trigger an edge")
	tester.amount.text="45"
	tester.update_btn.pressed.emit()
	check(not target.visible and tester.values.amount==45.,"custom numeric condition begins")
	check(tester.set_state("amount",20.) and target.visible,"numeric condition ends")
	check(tester.set_state("busy",true) and not source.visible,"built-in inverted condition")
	tester.restart()
	check(tester.values=={"active_test":false,"amount":0.,"busy":false},"reset clears simulation")
	check(not tester.preview.widget(TARGET).visible and tester.preview.widget(SOURCE).visible,"restart restores visibility")
	editor._exit_test()
	check(doc.data==original and not doc.dirty and doc.history.is_empty(),"simulation never edits the design")

func editing()->void:
	var doc:=editor.doc
	var pair:={TARGET:true,SOURCE:true}
	check(doc.fragment({TARGET:true}).size()==1 and doc.fragment({SOURCE:true}).is_empty(),"blank targets are local and foreign targets are required")
	var fragment:=doc.fragment(pair)
	check(fragment.size()==2,"export connected fragment")
	var mapping:=doc.duplicate_set(pair)
	var target:Dictionary=doc.data.canvas[mapping[TARGET]]
	var source:Dictionary=doc.data.canvas[mapping[SOURCE]]
	check(source.events[2].target==mapping[TARGET] and source.events[2].fx=="hit","duplicate remaps target and preserves track ID")
	check(not source.has("hotkey") and not target.has("hotkey") and target.events[1].target=="","no duplicate hotkeys or accidental self retarget")
	doc.select("canvas",mapping[TARGET])
	doc.reset(false)
	check(doc.entry.has_all(["effects","motion","events"]) and editor.schema.validate(doc.data)=="","reset preserves referenced motion and effects")
	check(doc.remove() and source.events.size()==1 and source.events.front().key=="busy","delete prunes only incoming rules")
	doc.step(false)
	check(doc.data.canvas[mapping[SOURCE]].events.size()==7,"undo restores incoming rules")
	editor._reload()
	var original:=doc.data.duplicate(true)
	fragment[SOURCE].events[2].fx="missing"
	check(doc.insert(fragment)!="" and doc.data==original and doc.history.is_empty(),"invalid effect reference rejects the whole insert")
	fragment[SOURCE].events=false
	check(doc.insert(fragment)!="" and doc.data==original,"malformed clipboard cannot mutate the document")

func transfer()->void:
	var doc:=editor.doc
	var clipboard:=editor.transfer
	editor._box_select(PackedStringArray([TARGET,SOURCE]),false)
	clipboard.capture(false)
	clipboard.paste(false)
	var mapping:=doc.inserted.duplicate()
	check(mapping.size()==2 and doc.data.canvas[mapping[SOURCE]].events[0].target==mapping[TARGET],"paste remaps event destinations")
	check(not doc.data.canvas[mapping[TARGET]].has("hotkey") and doc.data.canvas[TARGET].hotkey=="ui_primary","paste preserves the original action owner")
	editor.step(false)
	editor._pick(TARGET,true)
	clipboard.capture(true)
	check(doc.data.canvas[SOURCE].events.size()==1,"cut prunes incoming links")
	clipboard.paste(false)
	check(doc.entry.hotkey=="ui_primary" and doc.data.canvas[SOURCE].events.size()==7,"move restores available hotkey and incoming links")
	editor.step(false)
	check(not doc.data.canvas.has(TARGET) and doc.data.canvas[SOURCE].events.size()==1,"one undo restores the cut state")
	editor.step(true)
	check(doc.data.canvas[SOURCE].events[0].target==TARGET,"redo reconnects references")
	clipboard.capture(true)
	editor._add("button")
	editor._property({"hotkey":"ui_primary"})
	clipboard.paste(false)
	check(doc.selected!=TARGET and not doc.entry.has("hotkey"),"move respects newly occupied ID and binding")
	check(doc.data.canvas[SOURCE].events[2].target==doc.selected and editor.schema.validate(doc.data)=="","move reconnects the replacement ID")
	editor._reload()
	editor._pick(TARGET,true)
	clipboard.capture(true)
	editor._pick(SOURCE,true)
	editor._property({"events":[]})
	clipboard.paste(false)
	check(not doc.data.canvas[SOURCE].has("events"),"never overwrite edits made between cut and paste")
	editor._reload()
	editor._pick(SOURCE,true)
	clipboard.capture(false)
	editor._file_chosen(path+"_other.json","new")
	editor._add("button")
	var original:=doc.data.duplicate(true)
	var history:=doc.history.size()
	clipboard.paste(false)
	check(doc.data==original and doc.history.size()==history,"external links cannot attach to coincidental IDs in another document")
	editor._file_chosen(path+".json","open")
	editor._pick(TARGET,true)
	editor._remove()
	original=doc.data.duplicate(true)
	clipboard.paste(false)
	check(doc.data==original,"reused destination ID cannot mask a deleted target")

func run()->void:
	editor.commands.keymap.path=path+"_keys.json"
	editor.start_path=path+".json"
	root.add_child(editor)
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames()
	create_sample()
	await trial()
	editing()
	transfer()
	editor._reload()
	editor.queue_free()
	await frames()
	for suffix in [".json","_other.json","_keys.json"]:
		if FileAccess.file_exists(path+suffix):DirAccess.remove_absolute(ProjectSettings.globalize_path(path+suffix))
	print("EF_UI RULE TRANSFER checks=",checks," failures=",failures)
	quit(int(failures>0))
