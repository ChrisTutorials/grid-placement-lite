## One commit attempt of a placement service: the report it fills, the
## reserved attempt id, and the world and session identity stamped on its
## [PlacementLifecycleResult]. Grid and smooth services share it so every
## commit path rejects, commits, and names its definition the same way.
class_name PlacementCommitAttempt
extends RefCounted

## Player-facing rejection messages shared by the placement services.
const MSG_BLOCKED: String = "That spot is blocked."
const MSG_OCCUPIED: String = "That spot is occupied."
const MSG_TAKEN: String = "That spot is already taken."
const MSG_MOUNT_TAKEN: String = "That mount is already taken."
const MSG_EDGE_TAKEN: String = "That edge is already taken."
const MSG_FLOATING: String = "That spot is floating. Place it on the ground or on top of another object."
const MSG_NO_GROUND: String = "No ground under this spot."
const MSG_NEEDS_WALL: String = "Needs a nearby wall for support."
const MSG_TRY_AGAIN: String = "Can't place there right now."
const MSG_INSTANTIATION_FAILED: String = "Couldn't place that item."

var report: PlacementReport
## Empty when the service has no allocator.
var attempt_id: StringName = &""
var world_id: StringName = &""
var session_id: StringName = &""
var _correlation: Dictionary = {}


func _init(
	p_report: PlacementReport,
	p_allocator: PlacementLifecycleAllocator,
	p_world_id: StringName,
	p_session_id: StringName,
	p_correlation: Dictionary,
	p_attempt_id: StringName = &"",
) -> void:
	report = p_report
	# One id per placement. When the host already minted the attempt id, that
	# id is used, so the id on the report, on the bus emission and in the
	# console are the same value. Otherwise the service mints its own.
	attempt_id = p_attempt_id if p_attempt_id != &"" else (
		p_allocator.reserve_attempt_id() if p_allocator != null else &"")
	world_id = p_world_id
	session_id = p_session_id
	_correlation = p_correlation


## Rejects the attempt with [param p_reason]. [param p_message] becomes an
## issue on [member report], tagged with [param p_service] when one is given
## (player-facing) and untagged otherwise (internal configuration errors).
## Returns [member report].
func reject(p_reason: StringName, p_message: String, p_service: StringName = &"") -> PlacementReport:
	if p_service == &"":
		report.add_issue(p_message)
	else:
		report.add_issue_tagged(p_service, p_message)
	var lifecycle := _lifecycle()
	lifecycle.reject(p_reason)
	report.set_lifecycle_result(lifecycle)
	return report


## Starts the committed lifecycle result for [param p_instance_id]. Set its
## geometry and transitions, then pass it to [method commit].
func begin_commit(p_instance_id: StringName) -> PlacementLifecycleResult:
	var lifecycle := _lifecycle()
	lifecycle.set_identity(&"", p_instance_id, world_id, session_id)
	return lifecycle


## Terminalizes [param p_lifecycle] as committed onto [member report] and
## returns the report.
func commit(p_lifecycle: PlacementLifecycleResult) -> PlacementReport:
	p_lifecycle.terminalize(PlacementLifecycleResult.OUTCOME_COMMITTED)
	report.set_lifecycle_result(p_lifecycle)
	return report


## Stable definition key for lifecycle geometry: the entry's resource path,
## or its class for an unsaved entry.
static func definition_key(p_entry: ScenePlacementEntry) -> StringName:
	if p_entry == null:
		return &""
	return StringName(p_entry.resource_path if not p_entry.resource_path.is_empty() else p_entry.get_class())


func _lifecycle() -> PlacementLifecycleResult:
	var lifecycle := PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_COMMIT, attempt_id, _correlation.duplicate(true))
	lifecycle.world_id = world_id
	lifecycle.session_id = session_id
	return lifecycle
