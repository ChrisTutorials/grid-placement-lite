## Missing-dependency health for GridPlacementHost.
##
## This collaborator owns the "have we warned about this missing dependency yet"
## state and the pure precondition/kind evaluation that short-circuits host
## dispatch when a session's targeting graph is incomplete. It was pulled out of
## the oversized host coordinator so the
## host file stays below its size threshold without losing the logic.
##
## The collaborator is deliberately decoupled from host private state. The host
## observes its own runtime graph, builds a HostDependencySnapshot, and forwards
## it here; the collaborator interprets dependency health over time (warn once,
## clear the warning when the dependency recovers) and produces missing-dependency
## reports. It never reaches into GridPlacementHost internals.

class_name HostDependencyHealth
extends RefCounted

const ProviderTransformPolicy = preload("res://addons/grid_placement/validation/provider_transform_policy.gd")

const MISSING_DEP_SESSION := &"session"
const MISSING_DEP_TARGETING := &"targeting"
const MISSING_DEP_TARGET_MAP := &"target_map"
const MISSING_DEP_POSITIONER := &"positioner"
const MISSING_DEP_SELECTED_TERRAIN := &"selected_terrain"
const MISSING_DEP_SELECTED_ENTRY := &"selected_entry"
const MISSING_DEP_PLACEMENT_STATE := &"placement_state"
const MISSING_DEP_OWNER := &"owner"
const MISSING_DEP_PLACED_PARENT := &"placed_parent"
const MISSING_DEP_OBJECT_SERVICE := &"object_placement_service"
const MISSING_DEP_MANIPULATION := &"manipulation"
const MISSING_DEP_MANIPULATION_TARGET := &"manipulation_target"
## A piece stands at the aimed target but carries no [Manipulatable], so no
## move/demolish can act on it. Distinct from [constant
## MISSING_DEP_MANIPULATION_TARGET]: there the aim found nothing at all, here
## it found a real object that the scene never made manipulable. Both used to
## report `manipulation_target`, which pointed every reader at aiming when the
## answer was the piece's own scene.
const MISSING_DEP_TARGET_NOT_MANIPULABLE := &"target_not_manipulable"
const MISSING_DEP_MANIPULATION_SERVICE := &"manipulation_service"
const MISSING_DEP_UNSUPPORTED_PROVIDER_TRANSFORM := &"unsupported_provider_transform"

## Snapshot of a session's dependency availability, built by the host from its
## own runtime graph. Using a typed object instead of a positional boolean list
## keeps the heal() contract readable and prevents argument-order mistakes.
## Referenced from the host as [code]HostDependencyHealth.HostDependencySnapshot[/code].
class HostDependencySnapshot extends RefCounted:

	var is_3d: bool = false
	var has_targeting: bool = false
	var has_target_map: bool = false
	var has_positioner: bool = false
	var has_selected_terrain: bool = false
	var has_selected_entry: bool = false
	var has_placement_state: bool = false
	var has_owner: bool = false
	var has_placed_parent: bool = false
	var has_manipulation: bool = false
	var has_manipulation_target: bool = false
	var has_object_service: bool = false
	var has_manipulation_service: bool = false

var _warned_missing_deps: Dictionary[String, bool] = {}


## True when a missing dependency is something the player can act on (nothing
## selected, nothing under the box). Every other kind is wiring or setup: the
## action log stays silent for it and the developer log carries the detail.
static func is_player_visible(p_dep_kind: StringName) -> bool:
	return p_dep_kind in [MISSING_DEP_SELECTED_TERRAIN, MISSING_DEP_SELECTED_ENTRY, MISSING_DEP_MANIPULATION_TARGET, MISSING_DEP_TARGET_NOT_MANIPULABLE]


## The typed missing-placer refusal every object commit lane shares, so a single
## press and a drag release cannot describe the same gap in two different ways.
static func missing_placer_message(p_requirement: StringName) -> String:
	return "No placer assigned and rule '%s' requires one. Assign the positioner's placer_root or call PlacementSession.set_placer_root()." % p_requirement


func precondition_issue(p_session: PlacementSession, p_is_3d: bool) -> String:
	if p_session == null or p_session.states == null:
		return "No active PlacementSession available for host dispatch."
	var targeting: GridTargetingState = p_session.states.targeting
	if targeting == null:
		return "No GridTargetingState available for host dispatch."
	if p_is_3d:
		if targeting.target_map_3d == null:
			return "No target GridMap available for host dispatch."
		var provider_issue_3d := ProviderTransformPolicy.issue_for_3d(targeting.target_map_3d)
		if not provider_issue_3d.is_empty():
			return provider_issue_3d
		if not is_instance_valid(targeting.positioner_3d):
			return "No 3D targeting positioner available for host dispatch."
		return ""
	if targeting.target_map == null:
		return "No target TileMapLayer available for host dispatch."
	var provider_issue_2d := ProviderTransformPolicy.issue_for_2d(targeting.target_map)
	if not provider_issue_2d.is_empty():
		return provider_issue_2d
	if not is_instance_valid(targeting.positioner):
		return "No targeting positioner available for host dispatch."
	return ""


func missing_dep_kind(p_session: PlacementSession, p_is_3d: bool) -> StringName:
	if p_session == null or p_session.states == null:
		return MISSING_DEP_SESSION
	var targeting: GridTargetingState = p_session.states.targeting
	if targeting == null:
		return MISSING_DEP_TARGETING
	if p_is_3d:
		if targeting.target_map_3d == null:
			return MISSING_DEP_TARGET_MAP
		if not ProviderTransformPolicy.is_supported_3d(targeting.target_map_3d):
			return MISSING_DEP_UNSUPPORTED_PROVIDER_TRANSFORM
		if not is_instance_valid(targeting.positioner_3d):
			return MISSING_DEP_POSITIONER
		return &""
	if targeting.target_map == null:
		return MISSING_DEP_TARGET_MAP
	if not ProviderTransformPolicy.is_supported_2d(targeting.target_map):
		return MISSING_DEP_UNSUPPORTED_PROVIDER_TRANSFORM
	if not is_instance_valid(targeting.positioner):
		return MISSING_DEP_POSITIONER
	return &""


## Heals the per-session "already warned" flags from a typed snapshot.
func heal(p_session: PlacementSession, p_snapshot: HostDependencySnapshot) -> void:
	_maybe_heal(p_session, MISSING_DEP_SESSION, true)
	_maybe_heal(p_session, MISSING_DEP_TARGETING, p_snapshot.has_targeting)
	if p_snapshot.has_targeting:
		_maybe_heal(p_session, MISSING_DEP_TARGET_MAP, p_snapshot.has_target_map)
		_maybe_heal(p_session, MISSING_DEP_POSITIONER, p_snapshot.has_positioner)
	_maybe_heal(p_session, MISSING_DEP_SELECTED_TERRAIN, p_snapshot.has_selected_terrain)
	_maybe_heal(p_session, MISSING_DEP_SELECTED_ENTRY, p_snapshot.has_selected_entry)
	_maybe_heal(p_session, MISSING_DEP_PLACEMENT_STATE, p_snapshot.has_placement_state)
	if p_snapshot.has_placement_state:
		_maybe_heal(p_session, MISSING_DEP_OWNER, p_snapshot.has_owner)
		_maybe_heal(p_session, MISSING_DEP_PLACED_PARENT, p_snapshot.has_placed_parent)
	_maybe_heal(p_session, MISSING_DEP_MANIPULATION, p_snapshot.has_manipulation)
	if p_snapshot.has_manipulation:
		_maybe_heal(p_session, MISSING_DEP_MANIPULATION_TARGET, p_snapshot.has_manipulation_target)
		# Same recovery signal: once a confirm acquires a real manipulable, the
		# next piece found without one is a new fact and must log again.
		_maybe_heal(p_session, MISSING_DEP_TARGET_NOT_MANIPULABLE, p_snapshot.has_manipulation_target)
	_maybe_heal(p_session, MISSING_DEP_OBJECT_SERVICE, p_snapshot.has_object_service)
	_maybe_heal(p_session, MISSING_DEP_MANIPULATION_SERVICE, p_snapshot.has_manipulation_service)
	# Transform support can change at runtime when a provider/ancestor transform
	# is edited. Re-arm warning dedupe after recovery so a later regression is
	# reported once again.
	if p_session != null and p_session.states != null and p_session.states.targeting != null:
		var targeting := p_session.states.targeting
		var transform_ok := ProviderTransformPolicy.is_supported_3d(targeting.target_map_3d) if p_snapshot.is_3d else ProviderTransformPolicy.is_supported_2d(targeting.target_map)
		_maybe_heal(p_session, MISSING_DEP_UNSUPPORTED_PROVIDER_TRANSFORM, transform_ok)


func report_missing_dep(
	p_session: PlacementSession,
	p_dep_kind: StringName,
	p_message: String,
	p_action: PlacementEnums.Action
) -> PlacementReport:
	var report: PlacementReport = PlacementReport.new(null, null, null, p_action)
	report.add_issue(p_message)
	var lifecycle := PlacementLifecycleResult.new(_operation_for_action(p_action))
	lifecycle.add_diagnostic(&"missing_dependency_kind", p_dep_kind)
	lifecycle.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY)
	report.set_lifecycle_result(lifecycle)
	# The activity log stays silent for wiring gaps. The console carries the
	# rejection state (reason, kind, operation) so a click that places nothing
	# is still traceable. One line per gap; heal() arms the next one.
	_log_rejection_once(p_session, p_dep_kind, lifecycle, p_message)
	# Mark the result as "this one already logged itself". The host's
	# structured event stands down for a result that carries this marker, so
	# the same failure is not logged twice — and a failure that was NOT
	# logged here still gets its event.
	lifecycle.add_diagnostic(&"logged_by_dependency_health", true)
	return report


func _operation_for_action(p_action: PlacementEnums.Action) -> StringName:
	match p_action:
		PlacementEnums.Action.PLACE:
			return PlacementLifecycleResult.OP_COMMIT
		PlacementEnums.Action.MOVE:
			return PlacementLifecycleResult.OP_MOVE
		PlacementEnums.Action.ROTATE:
			return PlacementLifecycleResult.OP_ROTATE
		PlacementEnums.Action.FLIP_H, PlacementEnums.Action.FLIP_V:
			return PlacementLifecycleResult.OP_FLIP
		PlacementEnums.Action.DEMOLISH:
			return PlacementLifecycleResult.OP_REMOVE
		_:
			return PlacementLifecycleResult.OP_VALIDATE


func _missing_dep_key(p_session: PlacementSession, p_dep_kind: StringName) -> String:
	var session_key: String = str(p_session.get_instance_id()) if p_session != null else "null_session"
	return "%s:%s" % [session_key, p_dep_kind]


func _maybe_heal(p_session: PlacementSession, p_dep_kind: StringName, p_is_present: bool) -> void:
	if not p_is_present:
		return
	_warned_missing_deps.erase(_missing_dep_key(p_session, p_dep_kind))


## One console line per (session, dependency) gap. Player-visible gaps stay
## warnings because the activity log already explains them. Wiring gaps are
## errors: the activity log hides them, and a warning is easy to miss.
func _log_rejection_once(
	p_session: PlacementSession,
	p_dep_kind: StringName,
	p_lifecycle: PlacementLifecycleResult,
	p_message: String,
) -> void:
	var key := _missing_dep_key(p_session, p_dep_kind)
	if _warned_missing_deps.has(key):
		return
	_warned_missing_deps[key] = true
	var line := "[GridPlacementHost] placement rejected reason=%s kind=%s op=%s: %s" % [
		str(p_lifecycle.reason), str(p_dep_kind), str(p_lifecycle.operation), p_message]
	if is_player_visible(p_dep_kind):
		PlacementLogger.warn(line)
	else:
		PlacementLogger.error(line)
