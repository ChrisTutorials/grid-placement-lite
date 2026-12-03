## Owns physics-safe deferred placement intents without owning dispatch policy.
class_name PlacementIntentScheduler
extends RefCounted

## Input-time snapshot passed intact from capture to dispatch. An uncaptured
## destination leaves the live positioner untouched.
class DeferredIntent extends RefCounted:
	var intent: int
	var session: PlacementSession
	var has_cell: bool = false
	var dimensions: Dimensions.Mode = Dimensions.DIMENSIONS_2D
	var cell_2d: Vector2i
	var cell_3d: Vector3i

	func _init(p_intent: int, p_session: PlacementSession) -> void:
		intent = p_intent
		session = p_session


var _pending: Array[DeferredIntent] = []


func enqueue(p_deferred: DeferredIntent) -> void:
	assert(p_deferred != null, "PlacementIntentScheduler requires a DeferredIntent")
	_pending.append(p_deferred)


func pending_count() -> int:
	return _pending.size()


func clear() -> void:
	_pending.clear()


## Drops intents captured for a session that is no longer live.
func discard_session(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	_pending = _pending.filter(func(pending: DeferredIntent) -> bool:
		return pending.session != p_session
	)


## Drains the current batch in FIFO order. The callback receives the captured
## record and owns session validation, activation, and dispatch.
func flush(p_dispatch_intent: Callable) -> void:
	assert(p_dispatch_intent.is_valid(), "PlacementIntentScheduler requires a dispatch callback")
	var queued_intents: Array[DeferredIntent] = _pending.duplicate()
	_pending.clear()
	for queued: DeferredIntent in queued_intents:
		p_dispatch_intent.call(queued)
