@tool
extends Node3D
## A single level deck replaces the stepped walking plates. The kit keeps its
## parapets, structure and rail colliders. Widths below are measured in world metres.
const Surface = preload("res://addons/ef_pcg/surface.gd")
const DIMS = {
	"NorthStoneBridge": Vector4(9.96,3.53,.4191235,1.80),
	"ThirdTimberBridge": Vector4(9.51,3.54,.09,1.75),
	"MarketStoneBridge": Vector4(9.04,4.34,.40562,1.90)
}
func _ready() -> void:
	var source:=scene_file_path.get_file().get_basename()
	if not DIMS.has(source):source=str(name).rstrip("0123456789")
	if not DIMS.has(source) or has_node("AsphaltDeck"):return
	var spec: Vector4 = DIMS[source]
	# The wearing course is geometry on both the span and its collision box.
	# Recess the overlap by a millimetre to keep the approach from z-fighting.
	spec.z+=(Surface.Course.ROAD_BASE+Surface.Course.TAR-.001)/global_basis.y.length()
	var half_length := spec.x*.5
	var half_width := spec.y*.5
	var depth := .215
	var stretch := basis.z.length()
	for part in find_children("*","CollisionShape3D",true,false):
		if str(part.name) in ["Masonry0","Masonry1","Masonry2","ContinuousDeck"] or "Threshold" in str(part.name):
			part.disabled = true
	var body := StaticBody3D.new()
	body.name = "AsphaltDeck"
	body.set_meta("pcg_deck",true)
	body.collision_mask = 0
	add_child(body,false,Node.INTERNAL_MODE_BACK)
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(spec.x,depth,spec.y/stretch)
	var col := CollisionShape3D.new()
	col.shape = floor_shape
	col.position.y = spec.z-depth*.5
	body.add_child(col)
	var material := ShaderMaterial.new()
	material.shader = Surface.Finish
	var town := get_parent()
	while town and not town.has_node(preload("profile.gd").DAY_NODE):
		town = town.get_parent()
	var day := town.get_node(preload("profile.gd").DAY_NODE) if town else null
	if day and day.has_method("bind_pavement"):
		day.bind_pavement(material)
	material.set_shader_parameter("bridge_deck",true)
	material.set_shader_parameter("detail_map",Surface.Detail)
	material.set_shader_parameter("dirt_map",Surface.Dirt)
	material.set_shader_parameter("dirt_relief",Surface.Relief)
	material.set_shader_parameter("finish",4)
	material.set_shader_parameter("roadway",true)
	material.set_shader_parameter("markings",0 if source=="MarketStoneBridge" else 3)
	material.set_shader_parameter("draw_lift",0.)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_custom_format(2,SurfaceTool.CUSTOM_RGBA_FLOAT)
	for side in [0.,1.,-1.]:
		for index in [0,1,2,2,1,3]:
			var x := half_length if (index & 1) else -half_length
			var z: float = half_width*side if side!=0. else (half_width if index>1 else -half_width)
			var y := spec.z - (depth if side!=0. and index>1 else 0.)
			var v := Vector3(x,y,z/stretch)
			var p := to_global(v)
			st.set_normal(Vector3.UP if side==0. else Vector3.BACK*side)
			st.set_uv(Vector2(p.x,p.z))
			# The fragment shader computes both shoulders from the interpolated
			# lateral coordinate. A four-corner deck has no interior row.
			st.set_uv2(Vector2(.48,0. if side==0. else 1.))
			st.set_custom(2,Color(z,x+half_length,spec.w,1. if side==0. else 0.))
			st.add_vertex(v)
	var top := MeshInstance3D.new()
	top.name = "Asphalt"
	top.mesh = st.commit()
	top.material_override = material
	body.add_child(top)
