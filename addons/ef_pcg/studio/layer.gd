@tool
extends "../road_network.gd"
## The demo's editable root also resolves road intersections after curve edits.
var _queued := false

func _ready():
	child_entered_tree.connect(_watch)
	child_exiting_tree.connect(_forget)
	for node in get_children(): _watch(node)
	_request()

func _watch(node:Node):
	if node is Surface and not node.surface_changed.is_connected(_request):
		node.surface_changed.connect(_request)
		_request()

func _forget(node:Node):
	if node is Surface and node.surface_changed.is_connected(_request):
		node.surface_changed.disconnect(_request)
		_request()

func _request():
	if is_inside_tree() and not _queued:
		_queued = true
		_refresh.call_deferred()

func _refresh():
	_queued = false
	if is_inside_tree(): resolve()
