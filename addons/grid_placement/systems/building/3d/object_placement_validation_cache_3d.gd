## Same-frame cache for CELL validation: one full evaluation per cell, entry,
## yaw, mount revision and process frame, reused by ghost tint, indicators,
## commit transform, report metadata and lifecycle reason.
##
## Extracted from ObjectPlacementService3D (which was over its line ceiling).
## The cache holds no world state of its own: the caller passes the yaw and
## mount revision that key each lookup, so a change to either is a miss. It
## also counts the full validations it stores, plus the uncached public
## queries the service reports through [method record_execution], so tests
## can assert that consumers reuse the evaluation instead of re-running it.
##
## No class_name by convention (same as the other 3D service collaborators):
## the service references it through a preload const.
extends RefCounted


var _cell: Vector3i = GridCellRaycaster3D.MISS
var _entry: ScenePlacementEntry
var _yaw: int = -1
var _frame: int = -1
var _revision: int = -1
var _result: PlacementValidation3D.Result
var _executions: int = 0


## Counts one full validation that ran outside the cache.
func record_execution() -> void:
	_executions += 1


## The cached result when it was stored for exactly this key in this process
## frame, else null.
func lookup(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_yaw: int,
	p_revision: int,
) -> PlacementValidation3D.Result:
	if _result != null \
		and _cell == p_cell \
		and _entry == p_entry \
		and _yaw == p_yaw \
		and _revision == p_revision \
		and _frame == Engine.get_process_frames():
		return _result
	return null


## Stores a full validation that just ran for this key and counts it.
func store(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_yaw: int,
	p_revision: int,
	p_result: PlacementValidation3D.Result,
) -> void:
	_executions += 1
	_cell = p_cell
	_entry = p_entry
	_yaw = p_yaw
	_revision = p_revision
	_frame = Engine.get_process_frames()
	_result = p_result


## Drops the cached evaluation. The next lookup misses.
func invalidate() -> void:
	_cell = GridCellRaycaster3D.MISS
	_entry = null
	_yaw = -1
	_frame = -1
	_result = null


## Full validations counted since the last [method reset_executions].
func executions() -> int:
	return _executions


func reset_executions() -> void:
	_executions = 0
