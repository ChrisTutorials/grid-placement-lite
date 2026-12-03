## Typed schema for the preview/decision evidence the placement services emit.
##
## The producers ([ObjectPlacementService], [SmoothPlacementService3D] and
## [ObjectPlacementPreviewDiagnostics3D]) build one of these and hand
## [method to_dictionary] to their diagnostic sink;
## [method PlacementTelemetry.snapshot_preview] reads it back through
## [method from_dictionary]. The wire keys therefore live in ONE file instead of
## being spelled again at every producer and consumer, so renaming a field is a
## parse error rather than a snapshot field that silently reads its default.
##
## The dictionary stays at the sink boundary on purpose: the diagnostic entry
## points are public and accept plain dictionaries, and [method from_dictionary]
## keeps those callers working. [member extra_keys] records keys this schema
## does not know, so a producer that renames a key surfaces as a mismatch
## instead of a silently dropped field.
class_name PlacementPreviewEvidence
extends RefCounted

## Every wire key this schema accepts, including the decision-only keys that
## [method PlacementTelemetry.snapshot_decision] adds to the same envelope.
## A producer spelling anything else lands in [member extra_keys].
const ACCEPTED_KEYS: PackedStringArray = [
	"kind",
	"entry",
	"definition_key",
	"dimension",
	"coordinate_mode",
	"mount_mode",
	"target",
	"resolved",
	"valid",
	"attempt_id",
	"placed_instance_id",
	"reason",
	"occupancy",
	"provider",
	"socket",
	"fallback_reason",
	"replace_alignment",
	"replaced",
	"scenario",
	"checkpoint",
	"issues",
	"cell",
	"failed_rules",
	"conflict_owner",
]

## The event kind carried on the envelope ("preview" or "decision").
var kind: StringName = &"preview"
## The wire key is "entry": the entry's resource path. This is the value the
## snapshot reports as `definition_key`.
var definition_key: String = ""
## The wire key is "definition_key": the entry's human label. The 3D producer
## sends both, and the snapshot does not report this one.
var display_name: String = ""
var dimension: StringName = &""
var coordinate_mode: StringName = &""
var mount_mode: StringName = &""
## Cell, position or transform the attempt targeted; shape depends on dimension.
var target: Variant = null
## Where the preview actually landed: Transform2D/Transform3D.
var resolved: Variant = null
var valid: bool = false
var attempt_id: StringName = &""
var placed_instance_id: StringName = &""
var reason: StringName = &"none"
## The occupied cell (3D) or cell:normal pair, as the producers render it.
var occupancy: String = ""
var provider: StringName = &""
var socket: StringName = &""
var fallback_reason: StringName = &""
var replace_alignment: StringName = &"NONE"
var replaced: Variant = null
var scenario: String = ""
var checkpoint: String = ""
## Issues that refused the attempt. Reported by the decision snapshot only.
var issues: Array = []
## The rule that refused the attempt, when a rule owned the refusal.
var conflict_owner: StringName = &""

## Keys the source dictionary carried that this schema does not know. Empty is
## the only healthy value: a non-empty list means a producer and this schema
## disagree about the contract.
var extra_keys: PackedStringArray = []


## Reads the wire contract. Every field falls back to the value the snapshot
## used before this type existed, so a sparse producer dictionary is unchanged.
static func from_dictionary(p_data: Dictionary) -> PlacementPreviewEvidence:
	var evidence := PlacementPreviewEvidence.new()
	evidence.kind = StringName(str(p_data.get("kind", "preview")))
	evidence.definition_key = str(p_data.get("entry", ""))
	evidence.display_name = str(p_data.get("definition_key", ""))
	evidence.dimension = StringName(str(p_data.get("dimension", "")))
	evidence.coordinate_mode = StringName(str(p_data.get("coordinate_mode", "")))
	evidence.mount_mode = StringName(str(p_data.get("mount_mode", "")))
	evidence.target = p_data.get("target")
	evidence.resolved = p_data.get("resolved")
	evidence.valid = bool(p_data.get("valid", false))
	evidence.attempt_id = StringName(str(p_data.get("attempt_id", "")))
	evidence.placed_instance_id = StringName(str(p_data.get("placed_instance_id", "")))
	evidence.reason = StringName(str(p_data.get("reason", "none")))
	evidence.occupancy = str(p_data.get("occupancy", ""))
	evidence.provider = StringName(str(p_data.get("provider", "")))
	evidence.socket = StringName(str(p_data.get("socket", "")))
	evidence.fallback_reason = StringName(str(p_data.get("fallback_reason", "")))
	evidence.replace_alignment = StringName(str(p_data.get("replace_alignment", "NONE")))
	evidence.replaced = p_data.get("replaced")
	evidence.scenario = str(p_data.get("scenario", ""))
	evidence.checkpoint = str(p_data.get("checkpoint", ""))
	var issues: Variant = p_data.get("issues")
	evidence.issues = issues if issues is Array else []
	evidence.conflict_owner = StringName(str(p_data.get("conflict_owner", "")))
	for key: Variant in p_data.keys():
		if not ACCEPTED_KEYS.has(str(key)):
			evidence.extra_keys.append(str(key))
	return evidence


## The wire contract. Emits plain Strings so the payload stays JSON-safe and
## byte-identical to what the producers used to build by hand.
func to_dictionary() -> Dictionary:
	return {
		"kind": String(kind),
		"entry": definition_key,
		"definition_key": display_name,
		"dimension": String(dimension),
		"coordinate_mode": String(coordinate_mode),
		"mount_mode": String(mount_mode),
		"target": target,
		"resolved": resolved,
		"valid": valid,
		"attempt_id": String(attempt_id),
		"placed_instance_id": String(placed_instance_id),
		"reason": String(reason),
		"occupancy": occupancy,
		"provider": String(provider),
		"socket": String(socket),
		"fallback_reason": String(fallback_reason),
		"replace_alignment": String(replace_alignment),
		"replaced": replaced,
		"scenario": scenario,
		"checkpoint": checkpoint,
		"issues": issues,
		"conflict_owner": String(conflict_owner),
	}
