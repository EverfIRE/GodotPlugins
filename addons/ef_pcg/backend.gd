@tool
extends RefCounted
## Stateless workers. Disable only for parity tests or unsupported targets.
static var enabled := true
static var _core: RefCounted
static var _raster: RefCounted
static var core: RefCounted:
	get:
		if not enabled:
			return null
		if _core == null and ClassDB.class_exists(&"EFPCGCore"):
			_core = ClassDB.instantiate(&"EFPCGCore")
		return _core
static var raster: RefCounted:
	get:
		if not enabled:
			return null
		if _raster == null and ClassDB.class_exists(&"EFPCGRaster"):
			_raster = ClassDB.instantiate(&"EFPCGRaster")
		return _raster

static var _meadow: RefCounted
static var meadow: RefCounted:
	get:
		if not enabled:
			return null
		if _meadow == null and ClassDB.class_exists(&"EFPCGMeadow"):
			_meadow = ClassDB.instantiate(&"EFPCGMeadow")
		return _meadow
