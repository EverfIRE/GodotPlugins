@tool
extends Node3D
## Editor-only transform for one surveyed object. Its pose is saved on Woodland.
signal moved(pose: Transform3D)


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED and is_inside_tree():
		moved.emit(transform)
