extends RefCounted

## Meters a replace ghost may sit from the piece it hides and still count
## as the same pose (float noise only; a one-tile offset is a full cell).
const REPLACE_ALIGN_TOLERANCE: float = 0.01

## The keys every diagnostic event carries. One builder so the envelope
## cannot drift between the decision and preview shapes.
static func _envelope(
	p_kind: String, p_mount_mode: StringName, p_cell: Vector3i,
	p_normal: Vector3i, p_ghost: Node3D, p_valid: bool,
	p_issues: Array[String]
) -> PlacementPreviewEvidence:
	var evidence := PlacementPreviewEvidence.new()
	evidence.kind = StringName(p_kind)
	evidence.dimension = &"3d"
	evidence.coordinate_mode = &"GRID"
	evidence.mount_mode = StringName(String(p_mount_mode).to_upper())
	evidence.target = p_cell
	evidence.resolved = p_ghost.global_transform if p_ghost != null else Transform3D.IDENTITY
	evidence.valid = p_valid
	evidence.reason = StringName(p_issues[0] if not p_issues.is_empty() else "none")
	evidence.occupancy = str(p_cell) if p_normal == Vector3i.ZERO else "%s:%s" % [str(p_cell), str(p_normal)]
	evidence.issues = p_issues
	return evidence

static func emit_decision(
	p_sink: Callable, p_cell: Vector3i, p_mount_mode: StringName,
	p_issues: Array[String], p_normal: Vector3i, p_ghost: Node3D
) -> void:
	if not p_sink.is_valid():
		return
	p_sink.call(_envelope("decision", p_mount_mode, p_cell, p_normal, p_ghost, p_issues.is_empty(), p_issues).to_dictionary())

static func emit_preview(
	p_sink: Callable, p_cell: Vector3i, p_mount_mode: StringName, p_valid: bool,
	p_issues: Array[String], p_normal: Vector3i, p_ghost: Node3D,
	p_entry: ScenePlacementEntry, p_replaced: Node3D = null
) -> void:
	var event := _envelope("preview", p_mount_mode, p_cell, p_normal, p_ghost, p_valid, p_issues)
	if p_entry != null:
		event.definition_key = p_entry.resource_path
		event.display_name = String(p_entry.display_name)
	event.replace_alignment = StringName(replace_alignment(p_ghost, p_replaced))
	event.replaced = p_replaced.global_transform if p_replaced != null else null
	p_sink.call(event.to_dictionary())


## How a replace preview sits on the piece it hides: NONE when nothing is
## hidden, ALIGNED when the ghost's root pose matches the hidden piece's
## (the replacement lands where the original stands), MISALIGNED otherwise
## (the original vanished while the ghost shows somewhere else).
static func replace_alignment(p_ghost: Node3D, p_replaced: Node3D) -> String:
	if p_replaced == null or not is_instance_valid(p_replaced):
		return "NONE"
	if p_ghost == null or not is_instance_valid(p_ghost):
		return "MISALIGNED"
	var ghost := p_ghost.global_transform
	var original := p_replaced.global_transform
	if ghost.origin.distance_to(original.origin) > REPLACE_ALIGN_TOLERANCE:
		return "MISALIGNED"
	if ghost.basis.z.normalized().dot(original.basis.z.normalized()) < 0.999:
		return "MISALIGNED"
	return "ALIGNED"
