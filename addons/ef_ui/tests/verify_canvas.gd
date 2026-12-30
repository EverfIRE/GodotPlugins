extends SceneTree
## Drive the real canvas through a viewport, independent of editor hotkeys.
const Canvas:=preload("../editor/canvas.gd")
var view:=SubViewport.new()
var board:=Canvas.new()
var checks:=0
var errors:=0
var moved:=Vector2.INF
var toggled:=""
var boxed:=PackedStringArray()
var append:=false
var cleared:=0
var gestures:=0
var picks:=0
var cancels:=0
var ratio:=0.
var stretch:=Vector2.ZERO

func _initialize():run.call_deferred()

func check(ok:bool,name:String)->void:
	checks+=1
	if not ok:
		errors+=1
		push_error("CANVAS "+name)

func button(point:Vector2,down:bool,which:=MOUSE_BUTTON_LEFT,shift:=false,ctrl:=false)->void:
	var event:=InputEventMouseButton.new()
	event.button_index=which
	event.pressed=down
	event.shift_pressed=shift
	event.ctrl_pressed=ctrl
	event.position=point
	event.global_position=point
	event.factor=1.
	if down and which==MOUSE_BUTTON_LEFT:event.button_mask=MOUSE_BUTTON_MASK_LEFT
	if down and which==MOUSE_BUTTON_MIDDLE:event.button_mask=MOUSE_BUTTON_MASK_MIDDLE
	view.push_input(event,true)

func motion(point:Vector2,shift:=false,alt:=false,buttons:=MOUSE_BUTTON_MASK_LEFT)->void:
	var event:=InputEventMouseMotion.new()
	event.button_mask=buttons
	event.position=point
	event.global_position=point
	event.shift_pressed=shift
	event.alt_pressed=alt
	view.push_input(event,true)

func key(code:Key,down:bool)->void:
	var event:=InputEventKey.new()
	event.keycode=code
	event.pressed=down
	view.push_input(event,true)

func run():
	if "--portable" in OS.get_cmdline_user_args():board.engine=Canvas.Layout.backend(false)
	view.size=Vector2i(900,600)
	view.handle_input_locally=true
	root.add_child(view)
	board.size=view.size
	view.add_child(board)
	board.picked.connect(func(_id):picks+=1)
	board.scaled.connect(func(amount):ratio=amount)
	board.stretched.connect(func(axis,amount):stretch=Vector2(axis,amount))
	board.extended.connect(func(id):toggled=id)
	board.moved.connect(func(delta):moved=delta)
	board.gesture_finished.connect(func():gestures+=1)
	board.clear_requested.connect(func():cleared+=1)
	board.boxed.connect(func(ids,keep):
		boxed=ids
		append=keep)
	board.chosen={"widget_1":true,"widget_2":true}
	board.present("canvas",{"canvas":{
		"widget_1":{"kind":"button","text":"Left","x":-300.,"y":0.,"scale":1.},
		"widget_2":{"kind":"button","text":"Mid","x":-100.,"y":0.,"scale":1.},
		"widget_3":{"kind":"button","text":"Right","x":160.,"y":0.,"scale":1.},
		"widget_4":{"kind":"button","text":"Lock","x":360.,"y":0.,"scale":1.,"locked":true}
	}},"widget_1")
	await process_frame
	view.notify_mouse_entered()
	board.grab_focus()
	var point:=Vector2(301.,215.)
	var anchored:=(point-board._frame.position)/board.factor
	button(point,true,MOUSE_BUTTON_WHEEL_DOWN)
	button(point,false,MOUSE_BUTTON_WHEEL_DOWN)
	check(board.zoom<1. and board.can_zoom_in() and board.can_zoom_out(),"wheel zoom below fit")
	check(anchored.is_equal_approx((point-board._frame.position)/board.factor),"cursor anchor")
	for step in 12:
		board.zoom_at(1.,point)
		board.zoom_at(-1.,point)
	check(anchored.distance_to((point-board._frame.position)/board.factor)<.01,"no wheel round trip drift")
	board.zoom_at(-99)
	check(not board.can_zoom_out(),"minimum zoom")
	board.zoom_at(99)
	check(not board.can_zoom_in(),"maximum zoom")
	check(board.focus_selection() and board._project(board.selection_bounds()).get_center().is_equal_approx(board.size*.5),"frame selection")
	board.actual_size()
	check(is_equal_approx(board.factor,1.),"actual pixel size")
	board.reset_zoom()
	var origin:=board._frame.position
	var start:=board._project(board.regions.widget_1).get_center()
	var right:=board._project(board.regions.widget_3).get_center()
	var offset:=Vector2(52.,16.)
	key(KEY_SPACE,true)
	button(start,true)
	motion(start+offset)
	button(start+offset,false)
	key(KEY_SPACE,false)
	check(board._frame.position.is_equal_approx(origin+offset) and gestures==0 and not board._space,"space pan")
	button(start,true,MOUSE_BUTTON_MIDDLE)
	motion(start-offset,false,false,MOUSE_BUTTON_MASK_MIDDLE)
	button(start-offset,false,MOUSE_BUTTON_MIDDLE)
	check(board._frame.position.is_equal_approx(origin),"middle pan")
	button(start,true,MOUSE_BUTTON_LEFT,true)
	button(start,false,MOUSE_BUTTON_LEFT,true)
	check(toggled=="widget_1" and gestures==0,"shift click")
	button(right,true,MOUSE_BUTTON_LEFT,false,true)
	button(right,false,MOUSE_BUTTON_LEFT,false,true)
	check(toggled=="widget_3","control click")
	button(start,true,MOUSE_BUTTON_LEFT,true)
	motion(start+offset,true,true)
	button(start+offset,false,MOUSE_BUTTON_LEFT,true)
	check(moved.is_equal_approx(Vector2(offset.x/board.factor,0)) and toggled=="widget_3" and gestures==1,"shift drag")
	button(start,true)
	motion(start+offset,true,true)
	motion(start+Vector2(20,90),true,true)
	check(moved.is_equal_approx(Vector2(20./board.factor,0.)),"held axis does not flip")
	motion(start+offset,false,true)
	check(moved.is_equal_approx(offset/board.factor),"release shift restores free drag")
	button(start+offset,false)
	var gap:float=board.regions.widget_3.position.x-board.regions.widget_2.end.x
	var snap:=start+Vector2(gap+2.,0)*board.factor
	button(start,true)
	motion(snap)
	check(is_equal_approx(moved.x,gap) and is_equal_approx(board._guides.x,board.regions.widget_3.position.x),"snap selection edge")
	motion(snap,false,true)
	check(is_equal_approx(moved.x,gap+2.) and board._guides==Vector2.INF,"bypass snap")
	button(snap,false)
	motion(right,false,true,0)
	await process_frame
	check(board._measure and board.hover=="widget_3","peer measurement")
	motion(right,false,false,0)
	check(not board._measure,"end measurement")
	var box:=board._project(board.selection_bounds()).grow(14.)
	button(box.end,true,MOUSE_BUTTON_LEFT,true)
	motion(box.position,true)
	button(box.position,false,MOUSE_BUTTON_LEFT,true)
	check(append and boxed.size()==2 and boxed.has("widget_1") and boxed.has("widget_2"),"reverse additive marquee")
	button(Vector2(2,2),true)
	motion(board.size-Vector2.ONE)
	button(board.size-Vector2.ONE,false)
	check(not append and boxed.size()==3 and not boxed.has("widget_4"),"locked layer excluded")
	button(point,true)
	button(point,false)
	check(cleared==1,"blank click deselect")
	key(KEY_SPACE,true)
	button(start,true)
	board.notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	button(start,false)
	check(board._mode=="" and not board._space,"focus loss ends pan")
	var field:=LineEdit.new()
	view.add_child(field)
	field.grab_focus()
	key(KEY_SPACE,true)
	check(not board._space,"do not intercept a text space")
	key(KEY_SPACE,false)
	field.queue_free()
	cancel()
	nested()
	view.queue_free()
	await process_frame
	print("EF_UI CANVAS checks=",checks," failures=",errors)
	quit(int(errors>0))


func cancel()->void:
	var count:=picks
	var rect:=board._project(board.regions.widget_1)
	var point:=rect.get_center()
	var offset:=Vector2(32.,24.)
	var origin:=board._frame.position
	button(point,true,MOUSE_BUTTON_MIDDLE)
	motion(point+offset,false,false,MOUSE_BUTTON_MASK_MIDDLE)
	check(board.cancel_gesture() and board._frame.position.is_equal_approx(origin),"cancel pan")
	button(point+offset,false,MOUSE_BUTTON_MIDDLE)
	button(point,true)
	motion(point+offset)
	check(board.cancel_gesture() and moved==Vector2.ZERO and not board.cancel_gesture(),"cancel move once")
	button(point+offset,false)
	button(rect.end,true)
	motion(rect.end+offset)
	check(ratio>1. and board.cancel_gesture() and ratio==1.,"cancel uniform resize")
	button(rect.end+offset,false)
	var side:=Vector2(rect.end.x,point.y)
	button(side,true)
	motion(side+offset)
	check(stretch.y>1. and board.cancel_gesture() and stretch==Vector2(0,1),"cancel axis resize")
	button(side+offset,false)
	button(Vector2(2,2),true)
	motion(point)
	board.cancel_gesture()
	button(point,false)
	button(point,true,MOUSE_BUTTON_LEFT,true)
	board.cancel_gesture()
	button(point,false,MOUSE_BUTTON_LEFT,true)
	check(picks==count+3 and toggled=="widget_3" and cleared==1,"cancel without new selection")
	board.gesture_canceled.connect(func():cancels+=1)
	button(point,true)
	motion(point+offset,false,true)
	board.cancel_gesture()
	button(point+offset,false)
	check(cancels==1 and moved!=Vector2.ZERO and picks==count+4,"one document rollback without synthetic move")

func nested()->void:
	var data:={"canvas":{
		"widget_5":{"kind":"frame","text":"Outer","x":-160.,"y":-40.,"scale":1.,"fw":360.,"fh":200.},
		"widget_6":{"kind":"frame","text":"Inner","x":0.,"y":0.,"scale":1.,"fw":240.,"fh":120.,"frame":"widget_5","home_x":180.,"home_y":100.},
		"widget_7":{"kind":"button","text":"Child","x":0.,"y":0.,"scale":1.,"frame":"widget_6","home_x":120.,"home_y":60.}
	}}
	board.chosen={"widget_7":true}
	board.present("canvas",data,"widget_7")
	var child:=board._project(board.regions.widget_7).get_center()
	var offset:=Vector2(2.,2.)
	check(board._hit(child)=="widget_7","deepest child hit")
	button(child,true)
	motion(child+offset)
	check(moved.is_equal_approx(offset/board.factor),"exclude both ancestors from snap")
	button(child+offset,false)
	board.chosen={"widget_5":true}
	board.present("canvas",data,"widget_5")
	var outer:=board._project(board.regions.widget_5).position+Vector2(15,15)
	button(outer,true)
	motion(outer+offset)
	check(board._hit(outer)=="widget_5" and moved.is_equal_approx(offset/board.factor),"exclude descendants from snap")
	button(outer+offset,false)
	var box:=board._project(board.regions.widget_7).grow(8.)
	button(box.position,true,MOUSE_BUTTON_LEFT,false,true)
	motion(box.end)
	button(box.end,false,MOUSE_BUTTON_LEFT,false,true)
	check(not append and boxed==PackedStringArray(["widget_7"]),"ctrl marquee over a frame")
	button(box.end,true,MOUSE_BUTTON_LEFT,true,true)
	motion(box.position,true)
	button(box.position,false,MOUSE_BUTTON_LEFT,true,true)
	check(append and boxed==PackedStringArray(["widget_7"]),"ctrl shift additive marquee")
	data.canvas.widget_5.locked=true
	board.chosen.clear()
	board.present("canvas",data,"")
	check(board._hit(child)=="" and not board.focus_selection(),"inherited lock, no selection")
