@tool
extends RefCounted
## Override project-specific resources here without changing saved curves or bake IDs.
const Detail = preload("materials/detail.tres")
const Dirt = preload("materials/earth.tres")
const Relief = preload("materials/relief.tres")
const SafetyKit = preload("safety_kit.gd")
const EDITOR_LABEL = "PCG"
const SURVEY = null
# Optional integration with a project's Terrain3D map and authored assets.
const EDITOR_TOWN = "地图"
const RAIL_LABEL = "PCG"
const DAY_NODE = "Day"
const MAP = "res://pcg_map.tscn"
const PREVIEW = MAP
const REGIONS = "res://pcg_data/regions/"
const LOCAL = "res://.godot/ef_pcg/regions/"
const PACKED = "res://pcg_data/cache/"
const STORE = "res://pcg_data/object_edits.tres"
const PARTS = "res://pcg_data/parts/"
const LEGACY = null
const ROOM_KIT = null
const ROOM_SHADER = null
const GATES = []
const SITES = ""
const PIPELINE_INPUTS = []

static func routes() -> Array:
	var survey: Resource = SURVEY
	return survey.data.get("routes", []) if survey else []
