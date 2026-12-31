extends SceneTree
## godot --headless --path . --script res://tests/document_test.gd
## Only the file round-trip case writes anything, in a unique user:// subdirectory.

const Doc = preload("res://addons/ef_ability/editor/document.gd")
const API = preload("res://addons/ef_ability/runtime/ability_api.gd")

var _checks := 0
var _failures := 0

func _initialize() -> void:
	_rows()
	_formula_references()
	_local_references()
	_ability_references()
	_history()
	_files()
	print("Ability document: %d checks, %d failures" % [_checks, _failures])
	quit(1 if _failures else 0)

func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAILED: " + message)

func _fixture() -> Doc:
	var doc := Doc.new()
	doc.create("test.echo", "回响")
	doc.create("test.cast", "施放")
	doc.add("effects")
	doc.change("formula", "hp * 2")
	doc.add("chains", "", "test.echo")
	return doc

func _rows() -> void:
	var doc := Doc.new()
	_check(doc.current == -1 and doc.ability.is_empty() and not doc.dirty, "empty document")
	doc.create("test.cast", "施放")
	_check(doc.current == 0 and doc.section == "base" and doc.item.id == "test.cast" and doc.dirty,
		"create and select")
	doc.pick("phases", 0)
	doc.remove_row()
	_check(doc.ability.phases.is_empty() and doc.section == "base", "remove last empty phase")
	doc.add("effects")
	_check(doc.ability.phases.size() == 1 and doc.ability.attributes.size() == 1
		and doc.item.phase == doc.ability.phases[0].id and doc.item.key == doc.ability.attributes[0].key,
		"new effect supplies missing phase and attribute")
	doc.clone_row()
	_check(doc.index == 1 and doc.item.id == "effect_2" and doc.item.name.ends_with("副本"), "clone effect")
	doc.change("formula", "hp * 2")
	_check(doc.ability.effects[0].formula == "10", "clone edits are isolated")
	doc.move("effects", 1, 0)
	_check(doc.index == 0 and doc.item.id == "effect_2" and doc.ability.effects[1].id == "effect",
		"reorder and retain selection")
	var before := doc.stamp
	doc.move("effects", 0, 0)
	doc.move("effects", -1, 0)
	doc.move("effects", 0, 2)
	doc.select(500)
	_check(doc.stamp == before and doc.current == 0, "ignore invalid or redundant moves")
	doc.remove_row()
	_check(doc.item.id == "effect" and doc.ability.effects.size() == 1, "remove row and select neighbor")
	doc.undo()
	_check(doc.item.id == "effect_2" and doc.index == 0, "undo restores selected row")
	doc.undo()
	_check(doc.item.id == "effect_2" and doc.index == 1, "undo restores original ordering")
	doc.redo()
	_check(doc.item.id == "effect_2" and doc.index == 0, "redo reorder")
	doc.pick("attributes", 0)
	doc.clone_row()
	_check(doc.item.key == "hp_2" and doc.variables().size() == 2, "attribute clone gets unique key")
	doc.pick("attributes", 0)
	doc.clone_row()
	_check(doc.item.key == "hp_3", "unique suffix skips already allocated values")
	doc.add("phases")
	doc.change("name", "释放")
	var phase: String = doc.item.id
	doc.add("effects")
	_check(doc.item.phase == phase and doc.phase_name(phase) == "释放", "effect inherits selected phase")
	doc.add("events")
	doc.change("phase", phase)
	doc.pick("phases", 1)
	doc.remove_row()
	_check(doc.ability.effects.back().phase == "main" and doc.ability.events[0].phase == "",
		"removed phase remaps effects and clears optional event phase")
	_check(not API.has_errors(doc.check()), "edited rows remain valid")
	doc.remove_ability()
	_check(doc.current == -1 and doc.ability.is_empty() and doc.item.is_empty(), "remove last ability")
	doc.undo()
	_check(doc.current == 0 and doc.ability.id == "test.cast", "undo removal of last ability")

func _formula_references() -> void:
	var doc := _fixture()
	for key in ["max", "hp_bonus", "hp2", "xhp", "HP"]:
		doc.add("attributes")
		doc.change("key", key)
	doc.pick("effects", 0)
	var original := "hp + max (hp, hp_bonus) + max + hp2 + xhp + HP + hp"
	doc.change("formula", original)
	doc.change("condition", "hp > 0 and max > 0")
	doc.pick("phases", 0)
	doc.change("condition", "hp")
	doc.pick("chains", 0)
	doc.change("condition", "hp >= hp_bonus")
	doc.pick("events", 0)
	doc.change("condition", "max(hp, 1) > max")
	doc.add("effects")
	doc.change("type", "tag")
	doc.change("key", "hp")
	doc.pick("attributes", 0)
	var snapshot := doc.snapshot()
	doc.change("key", "energy")
	var effect: Dictionary = doc.ability.effects[0]
	_check(effect.formula == "energy + max (energy, hp_bonus) + max + hp2 + xhp + HP + energy",
		"replace standalone variable tokens at all positions, preserving longer and differently cased names")
	_check(effect.key == "energy" and doc.ability.effects[1].key == "hp", "numeric effect only")
	_check(effect.condition == "energy > 0 and max > 0" and doc.ability.phases[0].condition == "energy"
		and doc.ability.events[0].condition == "max(energy, 1) > max"
		and doc.ability.chains[0].condition == "energy >= hp_bonus", "all expression-bearing sections")
	_check(snapshot.catalog.abilities[1].effects[0].formula == original, "saved snapshot isolated from renames")
	doc.pick("attributes", 1)
	doc.change("key", "limit")
	_check(doc.ability.effects[0].formula == "energy + max (energy, hp_bonus) + limit + hp2 + xhp + HP + energy"
		and doc.ability.events[0].condition == "max(energy, 1) > limit",
		"function with or without spaces stays intact when variable of the same name changes")
	_check(not API.has_errors(doc.check()), "renamed formulas validate")
	doc.undo()
	doc.undo()
	_check(doc.catalog == snapshot.catalog and doc.item.key == "hp", "undo restores every reference")
	doc.redo()
	doc.redo()
	_check(doc.item.key == "limit" and doc.ability.phases[0].condition == "energy", "redo both renames")

func _local_references() -> void:
	var doc := _fixture()
	_check(doc.emitted() == ["Event.Ability.Complete"] and doc.item.event == "Event.Ability.Complete",
		"chain creates source event if needed")
	doc.pick("events", 0)
	doc.change("phase", "main")
	doc.change("key", "Hit.Fire")
	_check(doc.ability.chains[0].event == "Hit.Fire", "emitted event rename updates chain")
	doc.add("events", "", "", "listen")
	doc.change("key", "Hit.Water")
	_check(doc.emitted() == ["Hit.Fire"], "listeners are excluded from chain sources")
	doc.add("effects")
	doc.change("type", "event")
	doc.change("key", "Hit.Fire")
	_check(doc.emitted() == ["Hit.Fire"], "deduplicated event and event-effect names")
	doc.pick("events", 0)
	doc.change("key", "Hit.Ice")
	_check(doc.ability.chains[0].event == "Hit.Fire", "keep reference when another publisher remains")
	doc.pick("effects", 1)
	doc.change("key", "Hit.Spark")
	_check(doc.ability.chains[0].event == "Hit.Spark", "last event-effect publisher moves reference")
	doc.add("tags", "", "", "grant")
	doc.add("effects")
	doc.change("type", "tag")
	doc.pick("tags", 0)
	doc.change("key", "State.Warm")
	_check(doc.ability.effects[2].key == "State.Warm", "tag references follow rename")
	doc.pick("phases", 0)
	doc.change("id", "cast")
	_check(doc.ability.effects.all(func(row): return row.phase == "cast")
		and doc.ability.events[0].phase == "cast" and doc.ability.events[1].phase == "",
		"phase references move, unbound event stays unbound")
	doc.pick("effects", 2)
	doc.change("formula", "")
	doc.change("type", "heal")
	_check(doc.item.key == "hp" and doc.item.formula == "1", "numeric effect restores required fields")
	_check(not API.has_errors(doc.check()), "all local references validate")

func _ability_references() -> void:
	var doc := _fixture()
	doc.add("chains", "", "test.cast")
	doc.create("test.copy", "施放副本", doc.ability)
	_check(doc.ability.chains[0].to == "test.echo" and doc.ability.chains[1].to == "test.copy"
		and doc.find_ability("test.cast").chains[1].to == "test.cast", "clone retains external and rebinds self links")
	doc.pick("effects", 0)
	doc.change("formula", "hp * 4")
	_check(doc.find_ability("test.cast").effects[0].formula == "hp * 2", "cloned ability has independent rows")
	doc.select(0)
	doc.add("chains", "", "test.echo")
	_check(doc.refs_to("test.echo") == 2, "inbound references exclude self links")
	doc.pick("base", -1)
	var original := doc.catalog.duplicate(true)
	doc.change("id", "test.renamed")
	_check(doc.find_id("test.echo") == -1 and doc.find_id("test.renamed") == 0
		and doc.catalog.abilities.all(func(a): return a.chains[0].to == "test.renamed"),
		"ability rename synchronizes all owners including itself")
	doc.undo()
	_check(doc.catalog == original and doc.refs_to("test.echo") == 2, "undo all inbound references together")
	doc.redo()
	doc.remove_ability()
	_check(doc.catalog.abilities.size() == 2 and doc.refs_to("test.renamed") == 0
		and doc.catalog.abilities.all(func(a): return a.chains.size() == 1 and a.chains[0].to == a.id),
		"delete cleans inbound links and retains unrelated chains")
	doc.undo()
	_check(doc.current == 0 and doc.refs_to("test.renamed") == 2, "undo restores deleted ability and references")
	_check(not API.has_errors(doc.check()), "only cycle warnings remain")

func _history() -> void:
	var doc := _fixture()
	doc.pick("base", -1)
	var count := doc.history.size()
	doc.change("name", "甲", true)
	doc.change("name", "甲乙", true)
	doc.change("name", "甲乙丙", true)
	_check(doc.history.size() == count + 1, "group a burst of typing into one action")
	doc.change("category", "测试", true)
	doc.undo()
	_check(doc.ability.name == "甲乙丙" and doc.ability.category == "通用", "different fields undo independently")
	doc.undo()
	_check(doc.ability.name == "施放", "undo full typing burst")
	doc.redo()
	doc.change("description", "另一条编辑路径", true)
	doc.redo()
	_check(doc.future.is_empty() and doc.ability.category == "通用", "new edit invalidates redo")
	var external := {"version": 1, "abilities": [API.empty_ability("new.id", "替换")]}
	doc.replace(external)
	external.abilities[0].name = "外部更改"
	_check(doc.ability.name == "替换", "import is isolated from caller")
	doc.undo()
	_check(doc.ability.description == "另一条编辑路径" and doc.current == 1, "undo import restores former selection")
	doc.redo()
	_check(doc.current == 0 and doc.ability.name == "替换", "redo import")
	doc.pick("base", -1)
	for i in 105: doc.change("description", str(i))
	_check(doc.history.size() == 100, "bounded history")

func _files() -> void:
	var folder := "user://ability_document_test_%s_%s" % [OS.get_process_id(), Time.get_ticks_usec()]
	var path := folder + "/catalog.json"
	if not API.save_catalog(_fixture().catalog, path).ok:
		_check(false, "create isolated test file")
		return
	var doc := Doc.new()
	_check(doc.open_catalog(path) and not doc.dirty and doc.history.is_empty(), "load into clean document")
	doc.select(1)
	doc.pick("base", -1)
	doc.change("description", "仅测试目录中的中文和换行\n第二行", true)
	_check(doc.dirty and doc.save() == "" and not doc.dirty, "save marks exact revision clean")
	var other := Doc.new()
	_check(other.open_catalog(path) and other.disk_hash == doc.disk_hash, "fresh load matches content hash")
	_check(other.catalog.version == doc.catalog.version and other.catalog.abilities == doc.catalog.abilities,
		"fresh load round-trips all data")
	doc.undo()
	_check(doc.dirty and doc.ability.description == "", "undo past save is dirty")
	doc.redo()
	_check(not doc.dirty, "redo to saved revision is clean")
	other.pick("base", -1)
	other.change("name", "另一位编辑者")
	_check(other.save() == "", "concurrent writer updates disk")
	doc.change("description", "本地草稿", true)
	_check(doc.save() == "conflict" and doc.dirty and doc.ability.description == "本地草稿"
		and API.load_catalog(path).data.abilities[0].name == "另一位编辑者",
		"reject stale write and preserve local draft and newer external data")
	_check(doc.save(true) == "" and not doc.dirty and API.load_catalog(path).data.abilities[1].description == "本地草稿",
		"explicitly resolve conflict")
	var hash_on_disk := FileAccess.get_sha256(path)
	doc.change("name", "")
	_check(doc.save(true) != "" and doc.dirty and API.has_errors(doc.issues)
		and FileAccess.get_sha256(path) == hash_on_disk, "force cannot publish invalid data")
	doc.undo()
	_check(doc.open_catalog(path) and doc.history.is_empty() and doc.future.is_empty() and not doc.dirty,
		"reopen discards history and redo")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("{broken")
	file.close()
	var previous := doc.catalog.duplicate(true)
	_check(not doc.open_catalog(path) and not doc.read_error.is_empty() and doc.catalog == previous,
		"malformed external file cannot replace current data")
	_check(doc.save() == "conflict" and FileAccess.get_file_as_string(path) == "{broken",
		"read failure blocks unconfirmed write")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(folder)
