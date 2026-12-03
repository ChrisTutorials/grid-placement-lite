## Versioned, dimension-neutral placement-domain lifecycle result.
##
## This is the plugin contract value, not a second simulation or placement
## authority. Services produce the result; reports, host dispatch wrappers, and
## signals expose this same object. Caller correlation is deliberately opaque.
class_name PlacementLifecycleResult
extends RefCounted

const SCHEMA_VERSION: int = 1

const OP_VALIDATE: StringName = &"validate"
const OP_COMMIT: StringName = &"commit"
const OP_MOVE: StringName = &"move"
const OP_ROTATE: StringName = &"rotate"
const OP_FLIP: StringName = &"flip"
const OP_REMOVE: StringName = &"remove"
const OP_CANCEL: StringName = &"cancel"

const OUTCOME_STARTED: StringName = &"started"
const OUTCOME_VALIDATED: StringName = &"validated"
const OUTCOME_COMMITTED: StringName = &"committed"
const OUTCOME_MOVED: StringName = &"moved"
const OUTCOME_ROTATED: StringName = &"rotated"
const OUTCOME_FLIPPED: StringName = &"flipped"
const OUTCOME_REMOVED: StringName = &"removed"
const OUTCOME_RESTORED: StringName = &"restored"
const OUTCOME_REJECTED: StringName = &"rejected"
const OUTCOME_CANCELLED: StringName = &"cancelled"
const OUTCOME_FAILED: StringName = &"failed"

const REASON_NONE: StringName = &"none"
const REASON_INVALID_DEFINITION: StringName = &"invalid_definition"
const REASON_MISSING_DEPENDENCY: StringName = &"missing_dependency"
const REASON_RULE_VALIDATION: StringName = &"rule_validation"
const REASON_INTERNAL_FAILURE: StringName = &"internal_failure"
const REASON_BOUNDS: StringName = &"bounds"
const REASON_OCCUPANCY_CONFLICT: StringName = &"occupancy_conflict"
const REASON_CROSS_MODE_CONFLICT: StringName = &"cross_mode_conflict"
const REASON_SURFACE: StringName = &"surface"
const REASON_GROUND: StringName = &"ground"
const REASON_SLOPE: StringName = &"slope"
const REASON_ELEVATION: StringName = &"elevation"
const REASON_TERMINAL_ATTEMPT: StringName = &"terminal_attempt"
const REASON_UNSUPPORTED_OPERATION: StringName = &"unsupported_operation"
const REASON_MISSING_INSTANCE: StringName = &"missing_placed_instance"
const REASON_CALLER_CANCELLED: StringName = &"caller_cancelled"
const REASON_ROLLBACK_FAILURE: StringName = &"rollback_failure"
const REASON_CONSUMER_REJECTION: StringName = &"consumer_defined_rejection"

var schema_version: int = SCHEMA_VERSION
var operation: StringName = OP_VALIDATE
var attempt_id: StringName = &""
var reservation_id: StringName = &""
var placed_instance_id: StringName = &""
var world_id: StringName = &""
var session_id: StringName = &""
var definition_key: StringName = &""
var dimension: StringName = &""
var coordinate_mode: StringName = &""
var mount_mode: StringName = &""
var coordinates: Variant = null
var footprint: Variant = null
var orientation: Variant = null
var yaw: float = 0.0
var outcome: StringName = OUTCOME_STARTED
var reason: StringName = REASON_NONE
var transition_evidence: Dictionary = {}
var correlation_context: Dictionary = {}
var diagnostics: Dictionary = {}
var terminalization_count: int = 0
var terminalization_violation: bool = false


func _init(
	p_operation: StringName = OP_VALIDATE,
	p_attempt_id: StringName = &"",
	p_correlation_context: Dictionary = {},
) -> void:
	operation = p_operation
	attempt_id = p_attempt_id
	correlation_context = p_correlation_context.duplicate(true)


## True once the result has an outcome (committed, rejected, cancelled, failed,
## and so on). A result is terminalized exactly once.
func is_terminal() -> bool:
	return outcome in [
		OUTCOME_VALIDATED, OUTCOME_COMMITTED, OUTCOME_MOVED, OUTCOME_ROTATED,
		OUTCOME_FLIPPED, OUTCOME_REMOVED, OUTCOME_RESTORED, OUTCOME_REJECTED,
		OUTCOME_CANCELLED, OUTCOME_FAILED,
	]


## True for a successful terminal outcome: validated, committed, moved,
## rotated, flipped, removed, or restored.
func is_successful() -> bool:
	return outcome in [
		OUTCOME_VALIDATED, OUTCOME_COMMITTED, OUTCOME_MOVED,
		OUTCOME_ROTATED, OUTCOME_FLIPPED, OUTCOME_REMOVED, OUTCOME_RESTORED,
	]


## True when validation refused the operation; [member reason] says why.
func is_rejection() -> bool:
	return outcome == OUTCOME_REJECTED


## True when the caller cancelled the operation.
func is_cancellation() -> bool:
	return outcome == OUTCOME_CANCELLED


## Stamps the reservation, placed-instance, world, and session ids. Returns
## self for chaining. Called by placement services; games read the fields.
func set_identity(
	p_reservation_id: StringName = &"",
	p_placed_instance_id: StringName = &"",
	p_world_id: StringName = &"",
	p_session_id: StringName = &"",
) -> PlacementLifecycleResult:
	reservation_id = p_reservation_id
	placed_instance_id = p_placed_instance_id
	world_id = p_world_id
	session_id = p_session_id
	return self


## Stamps what was placed and where: definition key, dimension, coordinate
## mode, mount mode, coordinates, footprint, orientation, and yaw. Returns self
## for chaining. Called by placement services.
func set_geometry(
	p_definition_key: StringName,
	p_dimension: StringName,
	p_coordinate_mode: StringName,
	p_mount_mode: StringName,
	p_coordinates: Variant,
	p_footprint: Variant,
	p_orientation: Variant,
	p_yaw: float = 0.0,
) -> PlacementLifecycleResult:
	definition_key = p_definition_key
	dimension = p_dimension
	coordinate_mode = p_coordinate_mode
	mount_mode = p_mount_mode
	coordinates = p_coordinates
	footprint = p_footprint
	orientation = p_orientation
	yaw = p_yaw
	return self


## Sets the terminal [param p_outcome] and [param p_reason]. A second call is
## recorded as a violation in [member diagnostics] and does not overwrite the
## first outcome. Returns self.
func terminalize(p_outcome: StringName, p_reason: StringName = REASON_NONE) -> PlacementLifecycleResult:
	if is_terminal():
		terminalization_violation = true
		diagnostics[&"duplicate_terminalization"] = {
			"existing_outcome": outcome,
			"requested_outcome": p_outcome,
		}
		return self
	terminalization_count += 1
	outcome = p_outcome
	reason = p_reason
	return self


## Terminalizes as rejected with [param p_reason]. Returns self.
func reject(p_reason: StringName) -> PlacementLifecycleResult:
	return terminalize(OUTCOME_REJECTED, p_reason)


## Terminalizes as cancelled. Returns self.
func cancel(p_reason: StringName = REASON_CALLER_CANCELLED) -> PlacementLifecycleResult:
	return terminalize(OUTCOME_CANCELLED, p_reason)


## Terminalizes as failed (an internal error such as a rollback that could not
## complete). Returns self.
func fail(p_reason: StringName = REASON_ROLLBACK_FAILURE) -> PlacementLifecycleResult:
	return terminalize(OUTCOME_FAILED, p_reason)


## Records one piece of transition evidence (for example the previous transform
## of a move). Returns self.
func add_transition(p_key: StringName, p_value: Variant) -> PlacementLifecycleResult:
	transition_evidence[p_key] = p_value
	return self


## Records one diagnostic value for logs and tests. Returns self.
func add_diagnostic(p_key: StringName, p_value: Variant) -> PlacementLifecycleResult:
	diagnostics[p_key] = p_value
	return self


## Serializes every field to a JSON-safe dictionary tagged with [constant
## SCHEMA_VERSION].
func to_dict() -> Dictionary:
	return {
		"schema_version": schema_version,
		"operation": String(operation),
		"attempt_id": String(attempt_id),
		"reservation_id": String(reservation_id),
		"placed_instance_id": String(placed_instance_id),
		"world_id": String(world_id),
		"session_id": String(session_id),
		"definition_key": String(definition_key),
		"dimension": String(dimension),
		"coordinate_mode": String(coordinate_mode),
		"mount_mode": String(mount_mode),
		"coordinates": _encode_variant(coordinates),
		"footprint": _encode_variant(footprint),
		"orientation": _encode_variant(orientation),
		"yaw": yaw,
		"outcome": String(outcome),
		"reason": String(reason),
		"transition_evidence": transition_evidence.duplicate(true),
		"correlation_context": correlation_context.duplicate(true),
		"diagnostics": diagnostics.duplicate(true),
		"terminalization_count": terminalization_count,
		"terminalization_violation": terminalization_violation,
	}


## [method to_dict] as a JSON string, for logs, telemetry, or a network
## message.
func to_json() -> String:
	return JSON.stringify(to_dict())


## Rebuilds a result from [method to_dict] output. Returns null when the schema
## version does not match.
static func from_dict(p_data: Dictionary) -> PlacementLifecycleResult:
	if p_data == null or int(p_data.get("schema_version", -1)) != SCHEMA_VERSION:
		return null
	var result := PlacementLifecycleResult.new(
		StringName(str(p_data.get("operation", OP_VALIDATE))),
		StringName(str(p_data.get("attempt_id", ""))),
		_dict_or_empty(p_data.get("correlation_context", {}), "correlation_context"),
	)
	result.schema_version = SCHEMA_VERSION
	result.reservation_id = StringName(str(p_data.get("reservation_id", "")))
	result.placed_instance_id = StringName(str(p_data.get("placed_instance_id", "")))
	result.world_id = StringName(str(p_data.get("world_id", "")))
	result.session_id = StringName(str(p_data.get("session_id", "")))
	result.definition_key = StringName(str(p_data.get("definition_key", "")))
	result.dimension = StringName(str(p_data.get("dimension", "")))
	result.coordinate_mode = StringName(str(p_data.get("coordinate_mode", "")))
	result.mount_mode = StringName(str(p_data.get("mount_mode", "")))
	result.coordinates = _decode_variant(p_data.get("coordinates"))
	result.footprint = _decode_variant(p_data.get("footprint"))
	result.orientation = _decode_variant(p_data.get("orientation"))
	result.yaw = float(p_data.get("yaw", 0.0))
	result.outcome = StringName(str(p_data.get("outcome", OUTCOME_STARTED)))
	result.reason = StringName(str(p_data.get("reason", REASON_NONE)))
	result.transition_evidence = _dict_or_empty(p_data.get("transition_evidence", {}), "transition_evidence").duplicate(true)
	result.diagnostics = _dict_or_empty(p_data.get("diagnostics", {}), "diagnostics").duplicate(true)
	result.terminalization_count = int(p_data.get("terminalization_count", 1 if result.is_terminal() else 0))
	result.terminalization_violation = bool(p_data.get("terminalization_violation", false))
	return result


## Rebuilds a result from [method to_json] output. Returns null on invalid JSON
## or a schema mismatch.
static func from_json(p_json: String) -> PlacementLifecycleResult:
	var parsed: Variant = JSON.parse_string(p_json)
	return from_dict(parsed as Dictionary) if parsed is Dictionary else null


static func _encode_variant(p_value: Variant) -> Variant:
	if p_value == null:
		return null
	if p_value is Vector2 or p_value is Vector2i or p_value is Vector3 \
		or p_value is Vector3i or p_value is Transform2D or p_value is Transform3D \
		or p_value is Basis or p_value is AABB or p_value is Rect2:
		return {
			"encoding": "godot_variant",
			"value": var_to_str(p_value),
		}
	return p_value


## Coerces one wire-format evidence field: a mistyped value is reported
## loudly and replaced with an empty dict so one corrupt field cannot
## void the outcome-bearing result (or error in duplicate()).
static func _dict_or_empty(p_value: Variant, p_field: String) -> Dictionary:
	if p_value is Dictionary:
		return p_value
	PlacementLogger.error("PlacementLifecycleResult.from_dict: '%s' must be a Dictionary (got %s); using {}." % [p_field, str(p_value)])
	return {}


static func _decode_variant(p_value: Variant) -> Variant:
	if not p_value is Dictionary:
		return p_value
	var encoded := p_value as Dictionary
	if encoded.get("encoding", "") != "godot_variant":
		return p_value
	return str_to_var(str(encoded.get("value", "")))
