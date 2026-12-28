@tool
extends RefCounted
## A stamp samples the unmodified 3D surface. Preview modifies only heights;
## collision, grading, region notifications and undo run once on release.
const Backend = preload("res://addons/ef_pcg/backend.gd")
const Profile = preload("res://addons/ef_pcg/profile.gd")
const RAISE:=0
const LOWER:=1
const PICK_LEVEL:=2
const FIXED_LEVEL:=3
const SMOOTH:=4
const SPHERE:=0
const DRAG_BOX:=1
const BOX:=2

var grade
var mode:int
var shape:int
var radius:float
var power:float
var feather:float
var target:float
var half_height:float
var aspect:float
var profile:int
var first:Vector3
var last:Vector3
var live:=false
var step:float
var samples:={}
var count:=0
var preview_uploads:=0
var bounds:=Rect2i()

static func _weight(d:float,softness:float,curve:=0) -> float:
	if d>1.:return 0.
	if softness<=0. or d<=1.-softness:return 1.
	var t:=clampf((1.-d)/softness,0.,1.)
	match curve:
		1:return t
		2:return sqrt(t*(2.-t))
		3:return t*t
	return t*t*(3.-2.*t)

func begin(town:Node3D,at:Vector3,settings:Dictionary) -> bool:
	if live:cancel()
	if not at.is_finite():return false
	town._enable_grade()
	town.flush_preview()
	grade=town.grading
	step=grade._step
	bounds=Rect2i()
	for loc in grade._layout:
		var area:Rect2i=grade._bounds(loc)
		bounds=area if bounds.size==Vector2i.ZERO else bounds.merge(area)
	first=at
	last=at
	mode=settings.mode
	shape=settings.shape
	radius=maxf(settings.radius,.01)
	power=settings.power
	feather=settings.feather
	half_height=maxf(.01,settings.get("depth",radius))
	aspect=settings.get("aspect",1.)
	profile=settings.get("profile",0)
	target=first.y if mode==PICK_LEVEL else settings.target
	preview_uploads=0
	live=true
	return true

# The sample arrays are immutable for the lifetime of a stroke. Avoid per-pixel
# region lookups and image calls, especially in the smoothing kernel.
class Tile:
	var region:Object
	var height:Image
	var raw:PackedFloat32Array
	var correction:PackedFloat32Array
	var weights:PackedFloat32Array
	var filtered:PackedFloat32Array
	var row_count:PackedByteArray
	var row_sum:PackedFloat64Array
	var used:=PackedInt32Array()
	var origin:Vector2i
	var size:int
	var pending:=false

func _maps(loc:Vector2i) -> Tile:
	if samples.has(loc):return samples[loc]
	if not grade._layout.has(loc):return null
	var block:Object=grade.terrain.data.get_region(loc)
	if not block or block.deleted:return null
	var tile:=Tile.new()
	tile.region=block
	tile.height=block.height_map
	tile.size=tile.height.get_width()
	tile.origin=grade._bounds(loc).position
	tile.raw=tile.height.get_data().to_float32_array()
	tile.correction=grade._read_delta(block).get_data().to_float32_array()
	tile.weights.resize(tile.raw.size())
	if mode==SMOOTH:
		tile.filtered.resize(tile.raw.size())
		tile.filtered.fill(NAN)
		tile.row_count.resize(tile.raw.size())
		tile.row_sum.resize(tile.raw.size())
	samples[loc]=tile
	return tile

# Factor the 5 x 5 tent filter into two 5-tap passes. Cache horizontal rows
# only on the locked reference plane. Border taps still read the adjacent tile.
func _smooth(tile:Tile,id:int,x:int,z:int,at:float,limit:float) -> float:
	var lock:=at==first.y
	if lock and is_finite(tile.filtered[id]):return tile.filtered[id]
	var total:=0.
	var weight:=0.
	var n:=tile.size
	for dy in range(-2,3):
		var block:=tile
		var row:=id+dy*n
		if z+dy<0 or z+dy>=n:
			var d:=Vector2i(0,-1 if dy<0 else 1)
			block=_maps(grade._region_at(tile.origin)+d)
			if not block:continue
			row-=d.y*n*n
		var sum:=0.
		var count_row:=0
		if lock:count_row=block.row_count[row]
		if count_row>0:
			sum=block.row_sum[row]
		else:
			var heights:=block.raw
			var offsets:=block.correction
			for dx in range(-2,3):
				var k:=row+dx
				var h:float
				var base:float
				if x+dx<0 or x+dx>=n:
					var d:=Vector2i(-1 if dx<0 else 1,0)
					var neighbour:=_maps(grade._region_at(block.origin)+d)
					if not neighbour:continue
					k-=d.x*n
					h=neighbour.raw[k]
					base=h-neighbour.correction[k]
				else:
					h=heights[k]
					base=h-offsets[k]
				if not is_finite(h) or absf(h-at)>limit:continue
				var wx:=3-absi(dx)
				sum+=base*wx
				count_row+=wx
			if lock:
				block.row_count[row]=count_row
				block.row_sum[row]=sum
		var wy:=3-absi(dy)
		total+=sum*wy
		weight+=count_row*wy
	var result:=total/weight if weight>0. else tile.raw[id]-tile.correction[id]
	if lock:tile.filtered[id]=result
	return result

func _restore() -> void:
	for tile:Tile in samples.values():
		if tile.used.is_empty():continue
		for id in tile.used:
			@warning_ignore("integer_division")
			tile.height.set_pixel(id%tile.size,id/tile.size,Color(tile.raw[id],0.,0.))
			tile.weights[id]=0.
		tile.used.clear()
		tile.pending=true
	count=0

func _paint_region(tile:Tile,area:Rect2i,a:Vector3,b:Vector3,half:Vector3) -> void:
	# A stroke reads its original height plane. Terrain ownership, undo and
	# cross-tile smoothing stay with the host, including during hot reload.
	if mode!=SMOOTH and Backend.raster and tile.height.get_format()==Image.FORMAT_RF and not tile.height.has_mipmaps():
		var options:={"mode":mode,"sphere":shape==SPHERE,"power":power,"target":target,"feather":feather,"profile":profile}
		var bounds_px:=Rect2i(tile.origin,Vector2i.ONE*tile.size)
		if area.get_area()*16>=bounds_px.get_area():
			options["pixels"]=tile.height.get_data()
		var stamp:Dictionary = Backend.raster.paint_region(tile.raw,tile.correction,tile.weights,bounds_px,area,a,b,half,step,options)
		if not stamp.is_empty():
			if stamp.count==0:return
			tile.used.append_array(stamp.added)
			count+=stamp.added.size()
			if stamp.has("pixels"):
				tile.weights=stamp.weights
				tile.height.set_data(tile.size,tile.size,false,Image.FORMAT_RF,stamp.pixels)
			else:
				var ids:PackedInt32Array=stamp.indices
				var values:PackedFloat32Array=stamp.levels
				var amounts:PackedFloat32Array=stamp.strengths
				for j in ids.size():
					var index:=ids[j]
					tile.weights[index]=amounts[j]
					@warning_ignore("integer_division")
					tile.height.set_pixel(index%tile.size,index/tile.size,Color(values[j],0.,0.))
			tile.pending=true
			return
	var along:=b-a
	var len2:=along.length_squared()
	var inv:=Vector3.ONE/half
	var raw:=tile.raw
	var weights:=tile.weights
	var offsets:=tile.correction
	var x0:=area.position.x-tile.origin.x
	var x1:=x0+area.size.x
	var z0:=area.position.y-tile.origin.y
	var z1:=z0+area.size.y
	var sphere:=shape==SPHERE
	for z in range(z0,z1):
		var wz:=(tile.origin.y+z)*step
		var row:=z*tile.size
		for x in range(x0,x1):
			var id:=row+x
			if weights[id]>=1.:continue
			var h:=raw[id]
			if not is_finite(h):continue
			var point:=Vector3((tile.origin.x+x)*step,h,wz)
			var at:=a
			if len2>.0000001:at+=along*clampf((point-a).dot(along)/len2,0.,1.)
			var gap:=((point-at)*inv).abs()
			var d:=gap.length() if sphere else maxf(gap.x,maxf(gap.y,gap.z))
			if d>1.:continue
			var strength:=_weight(d,feather,profile)
			if strength<=weights[id]:continue
			var base:=h-offsets[id]
			var factor:=strength*power
			var final:=base
			match mode:
				RAISE:final+=factor
				LOWER:final-=factor
				PICK_LEVEL,FIXED_LEVEL:final=lerpf(base,target,minf(1.,factor))
				SMOOTH:final=lerpf(base,_smooth(tile,id,x,z,at.y,half.y),minf(1.,factor))
			if absf(final-base)<.000001:continue
			if weights[id]<=0.:
				tile.used.append(id)
				count+=1
			weights[id]=strength
			tile.height.set_pixel(x,z,Color(final+offsets[id],0.,0.))
			tile.pending=true

# Closest point on a 3D stroke gives continuous sphere coverage, even on fast
# mouse movements. Each region is visited only over the affected rectangle.
func _segment(a:Vector3,b:Vector3,half:Vector3) -> void:
	var lo:Vector3=((a.min(b)-half)/step).ceil()
	var hi:Vector3=((a.max(b)+half)/step).floor()
	var start:=Vector2i(int(lo.x),int(lo.z))
	var end:=Vector2i(int(hi.x),int(hi.z))
	var rect:=bounds.intersection(Rect2i(start,end-start+Vector2i.ONE))
	if not rect.has_area():return
	var low:Vector2i=grade._region_at(rect.position)
	var high:Vector2i=grade._region_at(rect.end-Vector2i.ONE)
	for z in range(low.y,high.y+1):
		for x in range(low.x,high.x+1):
			var loc:=Vector2i(x,z)
			var tile:=_maps(loc)
			if tile:_paint_region(tile,rect.intersection(grade._bounds(loc)),a,b,half)

func add(at:Vector3) -> void:
	if not live or not at.is_finite():return
	if shape==DRAG_BOX:
		_restore()
		var center:=(first+at)*.5
		center.y=first.y
		var half:=((at-first)*.5).abs().max(Vector3.ONE*step*.51)
		half.y=half_height
		_segment(center,center,half)
	else:
		var half:=Vector3.ONE*radius if shape==SPHERE else Vector3(radius,half_height,radius*aspect)
		var spacing:=maxf(step,minf(half.x,half.z)*(.28 if shape==BOX else 1.5))
		var n:=maxi(1,ceili(Vector2(at.x-last.x,at.z-last.z).length()/spacing))
		for i in n:
			var end:=last.lerp(at,(i+1.)/n)
			var start:=end if shape==BOX else last.lerp(at,float(i)/n)
			_segment(start,end,half)
	last=at

func upload() -> void:
	if not is_instance_valid(grade.terrain):return
	var restore:Array[Object]=[]
	var dirty:=false
	for tile:Tile in samples.values():
		if not tile.pending:continue
		dirty=true
		tile.pending=false
		var region:=tile.region
		if not region.edited:
			restore.append(region)
			region.edited=true
	if not dirty:return
	grade.terrain.data.update_maps(ClassDB.class_get_integer_constant(&"Terrain3DRegion", &"TYPE_HEIGHT"),false,false)
	for region in restore:region.edited=false
	preview_uploads+=1

func cancel() -> void:
	if not live:return
	_restore()
	upload()
	samples.clear()
	live=false
	grade=null

func finish() -> Dictionary:
	var result:={}
	if not live:return result
	for loc in samples:
		var tile:Tile=samples[loc]
		if tile.used.is_empty():continue
		var coords:=PackedVector2Array()
		var values:=PackedVector2Array()
		var area:=Rect2i()
		for id in tile.used:
			@warning_ignore("integer_division")
			var uv:=Vector2i(id%tile.size,id/tile.size)
			var v:=tile.origin+uv
			var cell:=Rect2i(v,Vector2i.ONE)
			area=cell if coords.is_empty() else area.merge(cell)
			coords.append(Vector2(v))
			var delta:=tile.correction[id]
			values.append(Vector2(tile.raw[id]-delta,tile.height.get_pixelv(uv).r-delta))
		result[loc]={"area":area,"pixels":coords,"values":values}
	# Commit from a clean base to prevent a second application of the preview.
	cancel()
	return result

# Scripted stamps share the viewport's height-aware implementation.
func stroke(town:Node3D,points:PackedVector2Array,operation:int,box:bool,size:float,amount:float,fade:float,level:float) -> Dictionary:
	if points.is_empty():return {}
	var data:Object=town.get_node("EditableGround").data
	var path:=PackedVector3Array()
	for pt in points:
		var pos:=town.to_global(Vector3(pt.x,0.,pt.y))
		pos.y=data.get_surface_height(pos)
		if pos.is_finite():path.append(pos)
	if path.is_empty():return {}
	var settings:={"mode":operation,"shape":DRAG_BOX if box else SPHERE,"radius":size,"power":amount,"feather":fade,"target":level}
	if not begin(town,path[0],settings):return {}
	if box:add(path[-1])
	else:
		for pt in path:add(pt)
	return finish()

func apply(town:Node3D,changes:Dictionary,index:int) -> void:
	if not is_instance_valid(town) or not town.is_inside_tree():return
	town.flush_preview()
	var grade=town.grading
	var staged:={}
	for loc in changes:
		if not grade._layout.has(loc):continue
		var item:Dictionary=changes[loc]
		var area:Rect2i=item.area
		var region:Object=grade.terrain.data.get_region(loc)
		var rect:=Rect2i(area.position-Vector2i(grade._bounds(loc).position),area.size)
		var height:Image=region.height_map.get_region(rect)
		var correction:Image=grade._read_delta(region).get_region(rect)
		for i in item.pixels.size():
			var p:=Vector2i(item.pixels[i])-area.position
			height.set_pixelv(p,Color(item.values[i][index]+correction.get_pixelv(p).r,0.,0.))
		staged[loc]={"area":area,"height":height,"correction":correction}
	if not staged.is_empty():
		grade.changed_regions.clear()
		grade._commit(staged)

func commit(plugin:EditorPlugin,town:Node3D,changes:Dictionary) -> int:
	var count:=0
	for item in changes.values():count+=item.pixels.size()
	if count:
		var undo:=plugin.get_undo_redo()
		undo.create_action(Profile.EDITOR_LABEL + " · 局部地形",UndoRedo.MERGE_DISABLE,town)
		undo.add_do_method(self,"apply",town,changes,1)
		undo.add_undo_method(self,"apply",town,changes,0)
		undo.commit_action()
	return count
