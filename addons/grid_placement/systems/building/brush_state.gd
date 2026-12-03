## Owns all brush-shape, drag, and pending-shape state for the building system.
##
## Extracted from the building system to reduce the god-class
## footprint. The building system delegates state queries and mutations to this
## class instead of tracking half a dozen raw boolean/Vector2i flags.
##
## Lifecycle invariants:
## Only one of (TERRAIN_DRAG, OBJECT_LINE_DRAG, PENDING_SHAPE,
## DEMOLISH_BOX) can be active at a time. The previous design tracked
## independent booleans which made impossible composite states
## observable. This file now derives all is_*() queries from a single
## [_current_lifecycle] enum.
##
## Lifecycle rules enforced here:
## - Setting a new brush shape cancels all pending/drag state (IDLE).
## - Starting a drag cancels any pending state and enters TERRAIN_DRAG.
## - Starting an object LINE drag cancels any pending state and enters OBJECT_LINE_DRAG.
## - Anchoring a pending shape cancels any drag/state and enters PENDING_SHAPE.
## - Starting an object demolish box cancels any drag/state and enters DEMOLISH_BOX.
## - Committing or canceling clears the relevant state and returns to IDLE.
class_name BrushState
extends RefCounted

## Mutually exclusive lifecycle state for the brush. Stored in
## [_current_lifecycle]; all is_*() getters derive from this single field.
enum Lifecycle { IDLE = 0, TERRAIN_DRAG = 1, OBJECT_LINE_DRAG = 2, PENDING_SHAPE = 3, DEMOLISH_BOX = 4 }

## Pending multi-cell shape (see PendingShapePlacement inner class below).
class PendingShape:
	var active: bool = false
	var shape: int = -1
	var _anchor_cell: Vector2i = Vector2i.ZERO
	var cells: Array[Vector2i] = []

	func is_active() -> bool:
		return active

	func anchor(p_shape: int, p_anchor: Vector2i, p_cells: Array[Vector2i]) -> void:
		active = true
		shape = p_shape
		_anchor_cell = p_anchor
		cells = p_cells

	func clear() -> void:
		active = false
		shape = -1
		_anchor_cell = Vector2i.ZERO
		cells.clear()


## -- Brush shape ------------------------------------------------

var brush_shape: int = PlacementEnums.ObjectTool.SINGLE

func get_brush_shape() -> int:
	return brush_shape

## Sets the brush shape and cancels all active drag / pending state.
## Returns the lifecycle to IDLE.
func set_brush_shape(p_shape: int) -> void:
	if p_shape < PlacementEnums.ObjectTool.SINGLE or p_shape > PlacementEnums.ObjectTool.FLOOD_FILL:
		PlacementLogger.error("BrushState: invalid brush shape %d; keeping %d." % [p_shape, brush_shape])
		return
	cancel_all()
	brush_shape = p_shape


## -- Lifecycle (single source of truth) --------------------------

## Mutually exclusive lifecycle state. All public is_*() queries derive
## from this single field. Setting this field through transitions (not
## directly) is the contract — the caller must go through one of
## start_terrain_drag / start_object_line_drag / anchor_pending / cancel_*.
var _current_lifecycle: Lifecycle = Lifecycle.IDLE


## Returns true while a multi-cell brush drag is in progress.
func is_terrain_dragging() -> bool:
	return _current_lifecycle == Lifecycle.TERRAIN_DRAG

## Returns true while an object LINE drag is in progress.
func is_object_line_dragging() -> bool:
	return _current_lifecycle == Lifecycle.OBJECT_LINE_DRAG

## Returns true when a pending shape is anchored and awaiting commit.
func is_pending() -> bool:
	return _current_lifecycle == Lifecycle.PENDING_SHAPE

## Returns true while an object demolish box is in progress.
func is_demolish_box_active() -> bool:
	return _current_lifecycle == Lifecycle.DEMOLISH_BOX

## Returns true while any press-drag-release gesture is in progress
## (terrain drag, object LINE drag, or demolish box). Pending shapes are
## click-click gestures, not drags, so they are excluded: the cancel
## command aborts drags in place but leaves pending-shape flow (and its
## mode-exit retirement) untouched.
func is_any_drag_active() -> bool:
	return _current_lifecycle == Lifecycle.TERRAIN_DRAG \
		or _current_lifecycle == Lifecycle.OBJECT_LINE_DRAG \
		or _current_lifecycle == Lifecycle.DEMOLISH_BOX

## Returns true when no brush lifecycle is active.
func is_idle() -> bool:
	return _current_lifecycle == Lifecycle.IDLE


## -- Terrain brush drag -----------------------------------------

var _drag_start: Vector2i = Vector2i.ZERO

func start_terrain_drag(p_cell: Vector2i) -> void:
	cancel_all()
	_drag_start = p_cell
	_current_lifecycle = Lifecycle.TERRAIN_DRAG

func complete_terrain_drag() -> void:
	if _current_lifecycle == Lifecycle.TERRAIN_DRAG:
		_current_lifecycle = Lifecycle.IDLE

func get_drag_start() -> Vector2i:
	return _drag_start


## -- Object LINE drag -------------------------------------------

var _object_line_start: Vector2i = Vector2i.ZERO

func start_object_line_drag(p_cell: Vector2i) -> void:
	cancel_all()
	_object_line_start = p_cell
	_current_lifecycle = Lifecycle.OBJECT_LINE_DRAG

func complete_object_line_drag() -> void:
	if _current_lifecycle == Lifecycle.OBJECT_LINE_DRAG:
		_current_lifecycle = Lifecycle.IDLE

func get_object_line_drag_start() -> Vector2i:
	return _object_line_start


## 3D counterpart for GridMap spans. The lifecycle is shared with 2D, so
## is_object_line_dragging() and complete_object_line_drag() cover both.
var _object_line_start_3d: Vector3i = Vector3i.ZERO

func start_object_line_drag_3d(p_cell: Vector3i) -> void:
	cancel_all()
	_object_line_start_3d = p_cell
	_current_lifecycle = Lifecycle.OBJECT_LINE_DRAG

func get_object_line_drag_start_3d() -> Vector3i:
	return _object_line_start_3d


## -- Object demolish box (screen-space marquee) ------------------

## Marquee corners in viewport pixels. Screen space (not grid cells)
## because the box selects placed objects by their projected position,
## which is dimension-agnostic: 3D roots unproject, 2D roots use the
## canvas transform. Only meaningful while DEMOLISH_BOX is active.
var _demolish_box_anchor: Vector2 = Vector2.ZERO
var _demolish_box_current: Vector2 = Vector2.ZERO

func start_demolish_box(p_anchor: Vector2) -> void:
	cancel_all()
	_demolish_box_anchor = p_anchor
	_demolish_box_current = p_anchor
	_current_lifecycle = Lifecycle.DEMOLISH_BOX

func update_demolish_box(p_current: Vector2) -> void:
	if _current_lifecycle == Lifecycle.DEMOLISH_BOX:
		_demolish_box_current = p_current

func complete_demolish_box() -> void:
	if _current_lifecycle == Lifecycle.DEMOLISH_BOX:
		_current_lifecycle = Lifecycle.IDLE

## Normalized (positive-size) marquee rect, or an empty rect at the
## anchor when no box is active.
func get_demolish_rect() -> Rect2:
	if _current_lifecycle != Lifecycle.DEMOLISH_BOX:
		return Rect2(_demolish_box_anchor, Vector2.ZERO)
	return Rect2(_demolish_box_anchor, Vector2.ZERO).expand(_demolish_box_current)


## -- Pending shape (FLOOD_FILL anchor/commit) -------------------

var _pending := PendingShape.new()

func anchor_pending(p_shape: int, p_anchor: Vector2i, p_cells: Array[Vector2i]) -> void:
	cancel_all()
	_pending.anchor(p_shape, p_anchor, p_cells)
	_current_lifecycle = Lifecycle.PENDING_SHAPE

func get_pending_cells() -> Array[Vector2i]:
	return _pending.cells

func commit_pending() -> void:
	if _current_lifecycle == Lifecycle.PENDING_SHAPE:
		_pending.clear()
		_current_lifecycle = Lifecycle.IDLE

func cancel_pending() -> void:
	if _current_lifecycle == Lifecycle.PENDING_SHAPE:
		_pending.clear()
		_current_lifecycle = Lifecycle.IDLE


## -- Post-commit ghost scrub -------------------------------------

## Cells + terrain of the last successful paint. The terrain ghost hides
## exactly this set (same terrain, nothing changed since) so a commit
## scrubs its own residue instead of re-tinting it — while pre-commit
## aiming still shows the full region, including same-terrain cells.
## Owned by the brush lifecycle: cleared by [method cancel_all]
## (shape/drag/anchor changes) and by the host's explicit post-commit
## resets. Presentation reads the stamp but never mutates it.
var _commit_stamp_cells: Dictionary[Vector2i, bool] = {}
var _commit_stamp_terrain: StringName = &""


func stamp_commit(p_cells: Array[Vector2i], p_terrain: StringName) -> void:
	_commit_stamp_cells.clear()
	for cell in p_cells:
		_commit_stamp_cells[cell] = true
	_commit_stamp_terrain = p_terrain


func clear_commit_stamp() -> void:
	_commit_stamp_cells.clear()
	_commit_stamp_terrain = &""


func has_commit_stamp() -> bool:
	return not _commit_stamp_cells.is_empty()


func get_commit_stamp_cells() -> Dictionary[Vector2i, bool]:
	return _commit_stamp_cells


func get_commit_stamp_terrain() -> StringName:
	return _commit_stamp_terrain


## -- Bulk cancel ------------------------------------------------

## Cancels everything and returns the lifecycle to IDLE. Called by
## set_brush_shape and the various start_* methods to enforce the mutual
## exclusion invariant. Tests that share a BrushState across session
## borders rely on this round-tripping to a clean baseline.
func cancel_all() -> void:
	_pending.clear()
	_drag_start = Vector2i.ZERO
	_object_line_start = Vector2i.ZERO
	_demolish_box_anchor = Vector2.ZERO
	_demolish_box_current = Vector2.ZERO
	_current_lifecycle = Lifecycle.IDLE
	clear_commit_stamp()
