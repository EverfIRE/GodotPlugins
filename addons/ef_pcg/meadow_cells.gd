@tool
extends RefCounted
## Immutable source order within a tile. The last grass tier fades completely
## at 0.80, so those candidates never need a GPU slot. Keep the shader's rank.
const Backend = preload("res://addons/ef_pcg/backend.gd")
const Layer = preload("res://addons/ef_pcg/ecology_layer.gd")
const LIMIT := 768
const MAX_PAGES := 224
# Orbiting the pivot can expose a larger ring than one camera frustum.
# Keep candidate lists on CPU between visits, with at most one mesh per
# tile. Unseen tiles still release their GPU buffers on the first frame.
const EDITOR_PAGES := 768
var meadow: Node3D
var masks
var data: Layer
var cover:=preload("res://addons/ef_pcg/ground_cover.gd").new()
var patterns: Array[PackedFloat32Array] = []
var cache := {}
var removed := {}
var inserted := {}
var conflicts := {}
var built := 0
var compacted := 0
var empty_cells := 0
var page_hits := 0
var control_bits := {}
var touched := {}
var _pattern_boxes:Dictionary={}

func attach(node: Node3D, source: Layer, regions) -> void:
	meadow = node
	data = source
	masks = regions
	cover.refresh(node)
	# Authored instance edits and generated decks may finish after _ready.
	refresh_obstacles.call_deferred()
	data.patched.connect(_on_patched)
	_index()

func _index() -> void:
	removed.clear()
	inserted.clear()
	conflicts.clear()
	var missing := data.unmatched()
	var ids := data.records.keys()
	ids.sort()
	for id in ids:
		var item: Dictionary = data.records[id]
		if item.kind != "grass":
			continue
		if missing.has(id):
			conflicts[id] = "草丛规则或编号已变化，请重新配对"
			continue
		if item.has("source_cell"):
			removed.get_or_add(item.source_cell,{})[item.index] = true
		if not item.get("deleted",false):
			inserted.get_or_add(Layer.cell(Layer.point(item)),[]).append(id)

func _keys(box: Rect2) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var first := Layer.cell(box.position)
	var last := Layer.cell(box.end)
	for y in range(first.y,last.y+1):
		for x in range(first.x,last.x+1):
			result.append(Vector2i(x,y))
	return result

func _on_patched(delta: Dictionary, old: Dictionary) -> void:
	touched.clear()
	for changes: Dictionary in [old,delta]:
		for item in changes.values():
			if item == null:
				continue
			if item.kind == "grass":
				if item.has("source_cell"):
					touched[item.source_cell] = true
				touched[Layer.cell(Layer.point(item))] = true
			elif item.kind == "patch":
				for key in _keys(Layer.bounds(item).grow(.3)):
					touched[key] = true
	if touched.is_empty():
		return
	_index()
	for key in touched:
		cache.erase(key)
	meadow._last_camera = null

func changed_regions(regions: Dictionary, metres: float) -> void:
	for region in regions:
		control_bits.erase(region)
	if cache.is_empty():
		return
	for id: Vector2i in regions:
		var corner: Vector3 = meadow.to_local(Vector3(id.x*metres,0,id.y*metres))
		for key in _keys(Rect2(Vector2(corner.x,corner.z),Vector2.ONE*metres).grow(.5)):
			cache.erase(key)
	meadow._last_camera = null

func variant(key: Vector2i) -> int:
	return posmod(key.x*19+key.y*73+key.x*key.y*7, patterns.size())

func candidate_pose(key: Vector2i, slot: int) -> Transform3D:
	var buf := patterns[variant(key)]
	var n := slot*16
	var start := Layer.origin(key)
	return Transform3D(Basis(Vector3(buf[n],buf[n+4],buf[n+8]),Vector3(buf[n+1],buf[n+5],buf[n+9]),
		Vector3(buf[n+2],buf[n+6],buf[n+10])), Vector3(start.x+buf[n+3],0,start.y+buf[n+11]))

func refresh_obstacles() -> void:
	if is_instance_valid(meadow) and meadow.is_inside_tree() and cover.refresh(meadow):
		cache.clear()
		meadow._last_camera=null

func _growth(p: Vector2) -> float:
	return cover.growth(p) if cover.mask else 1.


func on_paving(p: Vector2, conservative := true) -> bool:
	if masks == null or masks._step <= 0.0:
		return false
	var w := meadow.to_global(Vector3(p.x,0,p.y))
	var texel: Vector2 = Vector2(w.x,w.z)/masks._step
	if conservative:
		texel -= Vector2(.5,.5)
	var grid := Vector2i(texel.floor())
	var block := Vector2i((Vector2(grid)/float(masks._size)).floor())
	var tile = masks.tiles.get(block)
	if tile == null or tile.coverage == null:
		return false
	var at: Vector2i = grid-block*masks._size
	var img: Image = tile.coverage
	if not conservative:
		return img.get_pixelv(at).r >= .4
	if at.x+1 >= masks._size or at.y+1 >= masks._size:
		return false
	# The coverage sampler is bilinear at cell centres. A generous margin
	# above .4 protects filtered edges from CPU/GPU rounding differences.
	var f := texel-Vector2(grid)
	var a := lerpf(img.get_pixelv(at).r,img.get_pixel(at.x+1,at.y).r,f.x)
	var b := lerpf(img.get_pixel(at.x,at.y+1).r,img.get_pixel(at.x+1,at.y+1).r,f.x)
	return lerpf(a,b,f.y) > .44


# Mirror the nearest texel lookup in sculpt_regions. A mutable sculpt
# operation drops the affected tile's bits and any compact pages that used it.
func restricted(p: Vector2) -> bool:
	if masks == null or masks._step <= 0.:
		return false
	var pos := meadow.to_global(Vector3(p.x,0,p.y))
	var world: Vector2 = Vector2(pos.x,pos.z)/masks._step
	var nearest := Vector2i(world.round())
	# Leave the ambiguous texel boundary to the GPU.
	if maxf(absf(world.x-nearest.x),absf(world.y-nearest.y))>.486:
		return false
	var block := Vector2i((Vector2(nearest)/float(masks._size)).floor())
	if not control_bits.has(block):
		var tile = masks.tiles.get(block)
		if tile == null or not tile.control:
			return false
		control_bits[block] = tile.control.get_data().to_int32_array()
	var offset: Vector2i = nearest - block*masks._size
	var bits: int = control_bits[block][offset.y*masks._size+offset.x]
	return _blocked(bits)

static func _blocked(bits:int) -> bool:
	var weight := (bits>>14)&255
	var base := (bits>>27)&31
	var top := (bits>>22)&31
	return (bits & 4)!=0 or ((base>=2 or weight==255) and (top>=2 or weight==0))

# Require the full bilinear footprint, including a spare texel on every
# side. Do not use the transient burn texture, wind, player distance or LOD.
func _fully_blocked(key: Vector2i) -> bool:
	if not masks or masks._step <= .0:
		return false
	var origin := Layer.origin(key)
	var pos := meadow.to_global(Vector3(origin.x,0,origin.y))
	var start := Vector2i((Vector2(pos.x,pos.z)/masks._step).floor())
	var block := Vector2i((Vector2(start)/float(masks._size)).floor())
	var tile = masks.tiles.get(block)
	if tile == null or tile.coverage == null:
		return false
	var rect := Rect2i(start-block*masks._size,Vector2i.ONE*ceili(Layer.CELL/masks._step)).grow(2)
	var coverage: Image = tile.coverage
	if not Rect2i(Vector2i.ZERO,coverage.get_size()).encloses(rect):
		return false
	return coverage.get_pixelv(rect.position).r==1. and coverage.get_region(rect).get_data().count(255) == rect.get_area()

func _pattern_rect(key: Vector2i, pattern: PackedFloat32Array, offset: Vector2) -> Rect2:
	var id:=variant(key)
	if not _pattern_boxes.has(id):
		var box:=Rect2(Vector2(pattern[3],pattern[11]),Vector2.ZERO)
		for j in LIMIT:box=box.expand(Vector2(pattern[j*16+3],pattern[j*16+11]))
		_pattern_boxes[id]=box.grow(.001)
	var local:Rect2=_pattern_boxes[id]
	local.position+=offset
	return local

## Prove a layer irrelevant for the whole pattern before testing 768 points.
## Include jitter outside the tile and the bilinear filter's neighbour taps.
## A region boundary always falls back to exact per-candidate sampling.
func _checks(key:Vector2i,pattern:PackedFloat32Array,offset:Vector2) -> int:
	var local := _pattern_rect(key, pattern, offset)
	var flags:=0
	if cover.mask:
		var a:=Vector2i(((local.position-cover.ORIGIN)/cover.STEP).floor())
		var b:=Vector2i(((local.end-cover.ORIGIN)/cover.STEP).ceil())
		var crop:=Rect2i(a,b-a).grow(2).intersection(Rect2i(Vector2i.ZERO,cover.SIZE))
		if crop.has_area() and cover.mask.get_region(crop).get_data().count(0)!=crop.get_area():flags|=1
	if not masks or masks._step<=0.:return flags
	var frame:=meadow.global_transform
	var world_box:=frame*AABB(Vector3(local.position.x,0.,local.position.y),Vector3(local.size.x,0.,local.size.y))
	var first:=Vector2i((Vector2(world_box.position.x,world_box.position.z)/masks._step).floor())
	var last:=Vector2i((Vector2(world_box.end.x,world_box.end.z)/masks._step).ceil())
	var block:=Vector2i((Vector2(first)/float(masks._size)).floor())
	var rect:=Rect2i(first-block*masks._size,last-first).grow(2)
	if not Rect2i(Vector2i.ZERO,Vector2i.ONE*masks._size).encloses(rect):return flags|6
	var tile:Dictionary=masks.tiles.get(block,{})
	if tile.is_empty():return flags
	if tile.coverage and tile.coverage.get_region(rect).get_data().count(0)!=rect.get_area():flags|=2
	if tile.control:
		var bits:PackedInt32Array=tile.control.get_region(rect).get_data().to_int32_array()
		if bits.is_empty() or bits.count(bits[0])!=rect.get_area() or _blocked(bits[0]):flags|=4
	return flags

# Snapshot only intersecting pages. Image.get_data() shares the image bytes
# until modified. Keeping them local also avoids stale reads after an edit.
func _compact(worker: RefCounted, key: Vector2i, pattern: PackedFloat32Array, offset: Vector2,
		omit: Dictionary, checks: int) -> Dictionary:
	var layers := {}
	if checks & 1 and cover.mask:
		if cover.mask.get_format() != Image.FORMAT_R8 or cover.mask.get_size() != cover.SIZE:
			return {}
		layers.cover = cover.mask.get_data()
		layers.cover_origin = cover.ORIGIN
		layers.cover_size = cover.SIZE
		layers.cover_step = cover.STEP
	if checks & 6 and masks and masks._step > 0.0:
		var side: int = masks._size
		if side <= 0: return {}
		var rect := _pattern_rect(key, pattern, offset)
		var frame := meadow.global_transform
		var bounds := frame * AABB(Vector3(rect.position.x, 0, rect.position.y), Vector3(rect.size.x, 0, rect.size.y))
		var first := Vector2(bounds.position.x, bounds.position.z) / float(masks._step)
		var last := Vector2(bounds.end.x, bounds.end.z) / float(masks._step)
		if not first.is_finite() or not last.is_finite(): return {}
		var lo := Vector2i(((first - Vector2.ONE) / side).floor())
		var hi := Vector2i(((last + Vector2.ONE) / side).floor())
		if hi.x - lo.x > 8 or hi.y - lo.y > 8: return {}
		var tiles := []
		for y in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				var id := Vector2i(x, y)
				var page = masks.tiles.get(id)
				if not page: continue
				var coverage := PackedByteArray()
				var control := PackedByteArray()
				if checks & 2 and page.coverage:
					if page.coverage.get_format() != Image.FORMAT_R8 or page.coverage.get_size() != Vector2i.ONE * side:
						return {}
					coverage = page.coverage.get_data()
				if checks & 4 and page.control:
					if page.control.get_format() != Image.FORMAT_RF or page.control.get_size() != Vector2i.ONE * side:
						return {}
					control = page.control.get_data()
				tiles.append([id * side, coverage, control])
		layers.frame = frame
		layers.step = masks._step
		layers.side = side
		layers.tiles = tiles
	return worker.compact(pattern, LIMIT, offset, omit, layers)

func _build(key: Vector2i) -> Dictionary:
	built += 1
	var pattern := patterns[variant(key)]
	var offset := Layer.origin(key)
	var omit: Dictionary = removed.get(key,{})
	var indices := PackedInt32Array()
	var buf := PackedFloat32Array()
	var extra: Array = []
	for id in inserted.get(key,[]):
		var record: Dictionary = data.records[id]
		if on_paving(Layer.point(record),false) or restricted(Layer.point(record)) or _growth(Layer.point(record))<.18 or Layer.reserved(Layer.point(record),false):
			conflicts[id] = "硬铺冲突"
			continue
		conflicts.erase(id)
		var pose: Transform3D = record.pose
		var b := pose.basis
		buf.append_array(PackedFloat32Array([b.x.x,b.y.x,b.z.x,pose.origin.x-offset.x,
			b.x.y,b.y.y,b.z.y,record.get("height_bias",0.),b.x.z,b.y.z,b.z.z,pose.origin.z-offset.y,0,.5,1,0]))
		extra.append(id)
	if _fully_blocked(key):
		empty_cells += 1
		return {"slots":indices,"extra":extra,"values":buf,"tiers":{}}
	var checks:=_checks(key,pattern,offset) if Engine.is_editor_hint() else 7
	var worker := Backend.meadow
	if worker:
		var compact := _compact(worker, key, pattern, offset, omit, checks)
		if not compact.is_empty():
			compacted += 1
			buf.append_array(compact.values)
			return {"slots":compact.slots,"extra":extra,"values":buf,"tiers":{}}
	var start:=0
	for i in LIMIT:
		var n := i*16
		var p := offset+Vector2(pattern[n+3],pattern[n+11])
		if omit.has(i) or (checks&1 and _growth(p)<.18) or (checks&2 and on_paving(p)) or (checks&4 and restricted(p)):
			if i>start:buf.append_array(pattern.slice(start*16,n))
			start=i+1
		else:
			indices.append(i)
	if start<LIMIT:buf.append_array(pattern.slice(start*16,LIMIT*16))
	return {"slots":indices,"extra":extra,"values":buf,"tiers":{}}

func page(key: Vector2i) -> Dictionary:
	if cache.has(key):
		page_hits += 1
		return cache[key]
	if cache.size() >= (EDITOR_PAGES if Engine.is_editor_hint() else MAX_PAGES):
		for old in cache:
			if not meadow._active.has(old):
				cache.erase(old)
				break
	cache[key] = _build(key)
	return cache[key]

func release_mesh(key: Vector2i) -> void:
	if cache.has(key):
		cache[key].tiers.clear()

func mesh_for(key: Vector2i, tier: int) -> MultiMesh:
	var cell := page(key)
	if cell.tiers.has(tier):
		return cell.tiers[tier]
	var cap := ceili(meadow.FRACTIONS[tier]*960.)
	var rank: PackedInt32Array = cell.slots
	var count: int = rank.bsearch(cap) + cell.extra.size()
	var result: MultiMesh
	if count:
		var source: MultiMesh = meadow._leaves[tier]
		result = meadow._multi(source.mesh,count,cell.values.slice(0,count*16))
	cell.tiers.clear()
	cell.tiers[tier] = result
	return result
