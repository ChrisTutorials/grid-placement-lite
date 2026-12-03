## Host eyedropper dispatch: sample the hovered placed object into the catalog.
##
## Pressing the pipette key selects the [ScenePlacementEntry] of whatever the
## cursor hovers, Sims-style. 2D sessions resolve and select here (the host
## owns 2D previews). 3D sessions no-op: the demo/service layer owns the 3D
## ghost. A carried MOVE blocks sampling — yanking the
## selection mid-carry would strand the ghost.
##
## Owns no state: every read/write goes through the host reference (same
## documented seam as the other host-owned collaborators).
extends RefCounted

## Owning host. Stays untyped to avoid a cyclic class dependency.
var _host


func _init(p_host) -> void:
	_host = p_host


## Samples the 2D hover target into [member session.selected_entry].
## No-op for 3D sessions, empty hover, unknown entries, and mid-carry.
func eyedrop() -> void:
	var session = _host._active_session if _host._active_session else _host.get_session()
	if session == null or session.states == null:
		return
	if _is_carrying(session):
		return
	if _host._is_3d_session(session):
		return
	var entry := _resolve_2d_entry(session)
	if entry == null:
		return
	session.selected_entry = entry


func _is_carrying(p_session: PlacementSession) -> bool:
	var manipulation = p_session.states.manipulation if p_session.states else null
	if manipulation == null or manipulation.data == null:
		return false
	if manipulation.data.action != PlacementEnums.Action.MOVE:
		return false
	return manipulation.data.status != PlacementEnums.Status.FINISHED \
		and manipulation.data.status != PlacementEnums.Status.CANCELED \
		and manipulation.data.status != PlacementEnums.Status.FAILED


func _resolve_2d_entry(p_session: PlacementSession) -> ScenePlacementEntry:
	var targeting = p_session.states.targeting if p_session.states else null
	if targeting == null or targeting.target == null:
		return null
	var target: Node = targeting.target
	var found: Node = target if target is Manipulatable \
		else PlacementSearchUtils.find_first(target, Manipulatable)
	var root: Node = (found as Manipulatable).root if found is Manipulatable else target
	var registry = _host.get_placement_world_registry()
	if registry != null:
		var record = registry.get_record_for_root(root)
		if record != null and record.scene_entry != null:
			return record.scene_entry as ScenePlacementEntry
	return _host._smooth_entry_for_node(target)
