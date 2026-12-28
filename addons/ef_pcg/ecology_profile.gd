@tool
extends RefCounted
## Host conventions for ecology. Keep SEED and START stable after painting.
const SEED := 1
const START := Vector2.ZERO
const DAY := "Daylight"
# Search named shells for floor triangles. Optional obstacle roots map node
# paths to "mesh", "instances", "foundations" or "deck" projection rules.
const SHELLS := []
const OBSTACLES := {}
const CLUSTER_ROOTS := ["Woodland", "MeadowSward"]
# Optional matchers for pre-existing planter mesh subresources or edited nodes.
const PLANTER := ""
const PLANTER_META := &""
const PLANTER_NAME := ""
const BED := "BedFlowers"
# Regular topology maps a scatter tag to its triangle count. Other tags
# use indirect indexing, except fans that share their first vertex.
const REGULAR := {}
const FAN := "leaf_fan"
const FLOWER := "flower"
const PEBBLES := ["pebble"]
# Map absolute include paths to preloaded ShaderInclude resources for
# shaders whose vertex() is declared inside an include.
const SHADER_INCLUDES := {}
