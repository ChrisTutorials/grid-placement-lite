## Typed value object for how a placed 2D object is mounted.
##
## The 2D sibling of [PlacementMount]. That class carries a 3D column plus an
## EDGE/FACE/CORNER/TOP socket key because in 3D "on top of" is a half-space
## derived from the host's bounding box. In 2D the placement grid is a
## [TileMapLayer] in the X/Y plane and there is no third axis to hang a socket
## off, so this contract uses a [b]second, explicit occupancy axis[/b] instead
## of reusing one:
##
## [codeblock]
## key = (host_cell, host_slot, slot_index)
## [/codeblock]
##
## [b]Why not z_index[/b]: [code]z_index[/code] is a render property in 2D. It
## is already spent on indicator layering ([constant
## IndicatorFactory2D.DEFAULT_Z_INDEX] = 150, preview at 200), so a stacking
## feature built on it would be a drawing trick with no occupancy meaning. The
## slot key below is a real placement fact.
##
## [b]Admitted by [PlacementWorldRegistry][/b]: the shared registry gates every
## record on a mount validator chosen by [member PlacementWorldRecord.dimension].
## [constant PlacementWorldRecord.Dimension.TWO_D] routes to
## [method is_valid_dict] here, and THREE_D keeps the 3D
## [method PlacementMount.is_valid_dict] unchanged — the two contracts are never
## widened into each other, and an unknown dimension keeps the 3D behaviour. A
## mount from [method to_dict] is therefore accepted by
## [method PlacementWorldRegistry.register] and survives the save boundary
## ([method validate_saved_states], [method PlacementWorldRecord.to_save_data])
## like any other mount.
##
## [b]Slot geometry is grid-local[/b]: [member surface_size_cells] is measured
## in CELLS, not pixels, so the same catalog works at any tile size.
## [method seat_offset_pixels] converts with the live tile size at the moment of
## placement.
##
## [b]Deliberately additive[/b]: [enum Type.CELL] is 0 and every existing 2D
## save record still reads as a CELL mount, so a world written by a build
## without this file restores unchanged.

class_name PlacementMount2D
extends RefCounted

## How a 2D object attaches to its world. CELL is the default and the only
## member before surface stacking existed.
enum Type { CELL, SURFACE }

## String keys used by [method to_dict] / [method from_dict]. Centralized so
## the service, persistence layer, and demo never spell them inline.
const KEY_TYPE := "type"
const KEY_HOST_CELL := "host_cell"
const KEY_HOST_SLOT := "host_slot"
const KEY_SLOT_INDEX := "slot_index"

const _TYPE_NAMES := {
	Type.CELL: "cell",
	Type.SURFACE: "surface",
}

## A host declares its top surface in whole cells (or a fraction of one) on
## each axis. The surface is the rectangle [code][0, size)[/code] measured from
## the host's own grid seat, so slot (0,0) always exists for any host of at
## least 1x1.
const MIN_SURFACE_SIZE_CELLS: float = 1.0
## A host may not declare a surface larger than this on either axis. Bounds the
## slot count a single host can create so a typo in a catalog resource cannot
## make the slot space explode.
const MAX_SURFACE_SIZE_CELLS: float = 8.0

## Largest slot_index a surface mount may claim. Bounds hostile save data: a
## record claiming slot 2^30 would otherwise allocate a validation loop that
## long. Real hosts stay far below this.
const MAX_SLOT_INDEX: int = 255

var type: int = Type.CELL
## The grid cell the HOST occupies (its minimum corner for a multi-cell host).
var host_cell: Vector2i = Vector2i.ZERO
## The host's stacked height in cells, counting from its own seat upward.
## 0 = a ground-level object that offers no surface.
var host_slot: int = 0
## Which slot of that height band the stacked object claims.
var slot_index: int = 0
## In-memory only. Not serialized: a [Resource] does not survive a JSON
## round-trip, so the restore side supplies it explicitly.
var entry: ScenePlacementEntry = null


static func for_cell(p_cell: Vector2i, p_entry: ScenePlacementEntry = null) -> PlacementMount2D:
	var m := PlacementMount2D.new()
	m.type = Type.CELL
	m.host_cell = p_cell
	m.entry = p_entry
	return m


## Builds a surface mount, clamping BOTH indices into [code]0 ..
## [constant MAX_SLOT_INDEX][/code]. [param p_host_slot] is clamped because a
## negative band is meaningless, and [param p_slot_index] because an
## unbounded one is hostile input from a caller or a save. The clamp keeps the
## identity honest: two mounts that differ only outside the legal range are the
## same place, so they must share one key rather than two.
static func for_surface(
	p_host_cell: Vector2i,
	p_host_slot: int,
	p_slot_index: int,
	p_entry: ScenePlacementEntry = null,
) -> PlacementMount2D:
	var m := PlacementMount2D.new()
	m.type = Type.SURFACE
	m.host_cell = p_host_cell
	m.host_slot = clampi(p_host_slot, 0, MAX_SLOT_INDEX)
	m.slot_index = clampi(p_slot_index, 0, MAX_SLOT_INDEX)
	m.entry = p_entry
	return m


## True when this mount stacks an object onto another object's surface.
func is_surface() -> bool:
	return type == Type.SURFACE


## The (host_cell, host_slot, slot_index) occupancy key. The single identity
## every lookup, collision, and save round-trip agrees on.
##
## The type is part of the key on purpose. A CELL mount and a SURFACE mount on
## the same cell MUST NOT produce the same string: the host keeps the cell
## while the stacked object lives in the slot table, and a shared key would
## make them evict each other — the exact collision this second axis exists to
## prevent.
##
## The two numeric axes are joined with a separator rather than packed with
## arithmetic. Packing them as [code]host_slot * (MAX_SLOT_INDEX + 1) +
## slot_index[/code] is only injective while BOTH axes stay under
## [constant MAX_SLOT_INDEX] — a band 1 / slot 0 mount and a band 0 / slot 256
## mount both packed to 256 and evicted each other through this very key.
## A separator cannot alias, so the key stays correct for any input the other
## guards let through.
func slot_key() -> String:
	return "%s:%d,%d,%d,%d" % [
		_TYPE_NAMES.get(type, "cell"),
		host_cell.x, host_cell.y,
		host_slot, slot_index,
	]


## The (host_cell, host_slot) band key: the height layer, shared by every slot
## across every host cell, so the FIRST claimed slot in a band can be found in
## O(1) instead of by scanning the surface.
func band_key() -> String:
	return "%s:%d,%d,%d" % [_TYPE_NAMES.get(type, "cell"), host_cell.x, host_cell.y, host_slot]


## Number of slots a surface of [param p_surface_cells] offers per host cell,
## i.e. its area in cells rounded down. Zero means the host offers no surface.
## Fractional sizes floor rather than round so an authored 1.5x2 surface offers
## exactly 3 slots, never a partial one that no pixel can seat.
static func slot_count_for(p_surface_cells: Vector2) -> int:
	if not _is_finite_vector(p_surface_cells):
		return 0
	if p_surface_cells.x < MIN_SURFACE_SIZE_CELLS or p_surface_cells.y < MIN_SURFACE_SIZE_CELLS:
		return 0
	var capped := Vector2(
		clampf(p_surface_cells.x, MIN_SURFACE_SIZE_CELLS, MAX_SURFACE_SIZE_CELLS),
		clampf(p_surface_cells.y, MIN_SURFACE_SIZE_CELLS, MAX_SURFACE_SIZE_CELLS),
	)
	return int(floorf(capped.x)) * int(floorf(capped.y))


## Whole-cell extents of a host surface. Fractional sizes floor to the last
## complete cell so every slot has a full cell of pixels under it.
static func surface_extent_cells(p_surface_cells: Vector2) -> Vector2i:
	if not _is_finite_vector(p_surface_cells):
		return Vector2i.ZERO
	return Vector2i(
		int(floorf(clampf(p_surface_cells.x, MIN_SURFACE_SIZE_CELLS, MAX_SURFACE_SIZE_CELLS))),
		int(floorf(clampf(p_surface_cells.y, MIN_SURFACE_SIZE_CELLS, MAX_SURFACE_SIZE_CELLS))),
	)


## Grid-local cell offset of [param p_slot_index] within a host surface,
## measured from the host's own cell as (0,0). Slots fill row-major from the
## surface's top-left, so slot 0 is that corner.
static func slot_cell_offset(p_surface_cells: Vector2, p_slot_index: int) -> Vector2i:
	var extent := surface_extent_cells(p_surface_cells)
	var count := slot_count_for(p_surface_cells)
	if count <= 0 or extent == Vector2i.ZERO:
		return Vector2i.ZERO
	var wrapped := posmod(p_slot_index, count)
	return Vector2i(wrapped % extent.x, wrapped / extent.x)


## Cells of clear space one stacked band leaves above the surface it stacks on,
## on top of the surface's own depth. Exposed as a constant because it is the
## one number that makes the two occupancy axes resolve in the same unit:
## [param p_slot_index] walks the surface in cells, and the band must do the
## same or the identity has no position at all.
const BAND_CLEARANCE_CELLS: float = 1.0


## How many cells one stacked band lifts the surface, for a host surface of
## [param p_surface_cells].
##
## The lift is the surface's OWN depth plus [constant BAND_CLEARANCE_CELLS], so
## each band is a shelf one clear cell above the band below it. A lift of one
## flat cell is NOT enough and looks right until the host is deeper than one
## cell: on a 2x3 table band 1's rows then land on band 0's rows
## (-32, 0, 32 vs -64, -32, 0 — three shared pixels out of eighteen), which is
## the same aliasing this function exists to prevent, one layer of arithmetic
## down. Scaling the lift to the surface makes injectivity hold for every
## surface size [method surface_extent_cells] can return.
static func band_lift_cells(p_surface_cells: Vector2) -> float:
	return float(surface_extent_cells(p_surface_cells).y) + BAND_CLEARANCE_CELLS


## World-pixel offset of [param p_slot_index] in height band [param p_band]
## from the host's own position, given the live [param p_tile_size].
##
## The surface is CENTERED on the host, so a 1x1 surface puts its only slot
## exactly on the host (offset zero) and a 2x3 surface spreads symmetrically.
## Grid-local by construction: the result scales with the tile size instead of
## assuming a 32px grid, which is what makes one catalog work at any zoom.
##
## [b]The band is half the mount identity, so it must have a position too[/b].
## [method slot_key] joins (host_cell, host_slot, slot_index), and
## [method ObjectSurfaceValidation2D.first_free_mount] walks the bands, but a
## band-blind offset would map every band of one slot onto the same pixel: 18
## legal mount identities collapsing onto 6 world positions, so the preview
## names a spot an object already occupies. Each band lifts the surface by
## [method band_lift_cells] cells — one shelf above the one below — which makes
## the map from mount identity to world position injective for every mount the
## guards admit.
##
## [param p_band] defaults to 0 — the host's own top surface — which is what
## every existing 2D catalog declares, so flat hosts keep their exact pixels.
static func seat_offset_pixels(
	p_surface_cells: Vector2,
	p_slot_index: int,
	p_tile_size: Vector2i,
	p_band: int = 0,
) -> Vector2:
	var extent := surface_extent_cells(p_surface_cells)
	if extent == Vector2i.ZERO:
		return Vector2.ZERO
	var col_row := slot_cell_offset(p_surface_cells, p_slot_index)
	# Slot centers sit at +0.5 cells from the surface's minimum corner; the
	# surface's minimum corner is half its extent back from the host center.
	var from_min_corner := Vector2(col_row) + Vector2(0.5, 0.5)
	var from_center := from_min_corner - Vector2(extent) * 0.5
	# Grid Y grows downward, so the shelf above is a negative step.
	from_center.y -= band_lift_cells(p_surface_cells) * float(p_band)
	return from_center * Vector2(p_tile_size)


## Serializes to the string-keyed dict [PlacementWorldRecord.to_save_data]
## embeds under "mount".
func to_dict() -> Dictionary:
	var d := {KEY_TYPE: _TYPE_NAMES[type], KEY_HOST_CELL: _as_vec2i_str(host_cell)}
	if type == Type.SURFACE:
		d[KEY_HOST_SLOT] = host_slot
		d[KEY_SLOT_INDEX] = slot_index
	return d


## Reconstructs a mount from a saved dict. Returns [code]null[/code] for a
## empty/missing record, or for one whose SHAPE cannot be trusted at all
## (not a dict, no readable host cell, a negative band). [member entry] stays
## null.
##
## [b]Out-of-range indices are repaired, not rejected[/b]: a record claiming an
## absurd slot is clamped into range instead of discarding the whole mount,
## because failing closed to [code]null[/code] here would make the restore
## coordinator treat an ordinary-looking save as an empty world and silently
## drop the object. A clamp keeps the placement; only a corrupt shape is fatal.
static func from_dict(p_dict: Variant) -> PlacementMount2D:
	if not p_dict is Dictionary:
		return null
	var p_map := p_dict as Dictionary
	if p_map.is_empty():
		return null
	if str(p_map.get(KEY_TYPE, "cell")) != "surface":
		if str(p_map.get(KEY_TYPE, "cell")) != "cell":
			return null
		var cell_mount := PlacementMount2D.new()
		cell_mount.type = Type.CELL
		cell_mount.host_cell = _read_vec2i(p_map.get(KEY_HOST_CELL))
		return cell_mount
	var mount := PlacementMount2D.new()
	mount.type = Type.SURFACE
	if not _is_vec2i_value(p_map.get(KEY_HOST_CELL)):
		return null
	mount.host_cell = _read_vec2i(p_map.get(KEY_HOST_CELL))
	mount.host_slot = clampi(int(p_map.get(KEY_HOST_SLOT, 0)), 0, MAX_SLOT_INDEX)
	mount.slot_index = clampi(int(p_map.get(KEY_SLOT_INDEX, 0)), 0, MAX_SLOT_INDEX)
	return mount


## Validates the serialized shape before a restore stages a node. An EMPTY
## dictionary remains the legacy "derive CELL from transform" marker and is
## accepted; anything else must name a real type and carry a real host cell.
##
## [b]Both occupancy axes are bounded above and below[/b]. Bounding one axis of
## a pair is worse than bounding neither: a dict this validator accepts is a
## promise the caller makes to [method
## ObjectSurfaceMountRegistry2D.register_surface_node], which refuses any mount
## outside [constant MAX_SLOT_INDEX] on either axis. A band-only-below check let
## host_slot=999999 pass here and get refused there, so a validate-then-register
## caller saw a silent drop with no error at either end.
static func is_valid_dict(p_value: Variant) -> bool:
	if not p_value is Dictionary:
		return false
	var p_map := p_value as Dictionary
	if p_map.is_empty():
		return true
	var type_name := str(p_map.get(KEY_TYPE, "cell"))
	if type_name != "cell" and type_name != "surface":
		return false
	if not p_map.has(KEY_HOST_CELL) or not _is_vec2i_value(p_map[KEY_HOST_CELL]):
		return false
	if type_name == "cell":
		return true
	return _is_int_value(p_map.get(KEY_HOST_SLOT, 0)) \
		and _is_int_value(p_map.get(KEY_SLOT_INDEX, 0)) \
		and int(p_map.get(KEY_HOST_SLOT, 0)) >= 0 \
		and int(p_map.get(KEY_HOST_SLOT, 0)) <= MAX_SLOT_INDEX \
		and int(p_map.get(KEY_SLOT_INDEX, 0)) >= 0 \
		and int(p_map.get(KEY_SLOT_INDEX, 0)) <= MAX_SLOT_INDEX


## Re-registers this mount on [param p_registry] for [param p_node], so the
## surface registry keeps a per-socket index of the world authority. Mirrors
## the 3D dispatch in [method PlacementMount.apply_to] but resolves against
## the 2D registry, and deliberately has no CELL branch: a CELL mount holds no
## slot, so there is nothing to record.
func apply_to(p_registry: ObjectSurfaceMountRegistry2D, p_node: Node2D, p_entry: ScenePlacementEntry) -> bool:
	if p_registry == null or p_node == null or p_entry == null:
		return false
	if type != Type.SURFACE:
		return true
	return p_registry.register_surface_node(p_node, p_entry, self)


static func _as_vec2i_str(p_value: Variant) -> String:
	if p_value is String:
		return p_value as String
	return var_to_str(p_value)


## Reads a Vector2i that may arrive either as a real [Vector2i] (in-memory save
## dict) or a [method var_to_str] string (JSON round-trip), so the mount
## reconstructs identically through both persistence paths.
static func _read_vec2i(p_value: Variant) -> Vector2i:
	if p_value is Vector2i:
		return p_value as Vector2i
	if p_value is String and not (p_value as String).is_empty():
		var parsed: Variant = str_to_var(p_value as String)
		if parsed is Vector2i:
			return parsed as Vector2i
	return Vector2i.ZERO


static func _is_vec2i_value(p_value: Variant) -> bool:
	if p_value is Vector2i:
		return true
	if p_value is String and not (p_value as String).is_empty():
		return str_to_var(p_value as String) is Vector2i
	return false


static func _is_int_value(p_value: Variant) -> bool:
	if p_value is int:
		return true
	if p_value is float:
		return is_finite(p_value) and is_equal_approx(p_value, roundf(p_value))
	return false


static func _is_finite_vector(p_value: Vector2) -> bool:
	return is_finite(p_value.x) and is_finite(p_value.y)
