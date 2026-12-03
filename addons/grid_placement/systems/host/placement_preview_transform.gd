class_name PlacementPreviewTransform
extends RefCounted

## Stateless collaborator for placement-preview rotation/flip.
##
## Extracted from [GridPlacementHost] so the host stays an input-routing
## facade ("services do logic, sessions own state, host routes input").
## Every method is [code]static[/code] and takes its dependencies
## explicitly (the active [PlacementSession], the [ManipulationSettings],
## and the 3D flag) so this collaborator owns NO host-owned dictionaries
## and mutates nothing on the host — it only drives the session's
## [ManipulationParent], which already hosts the preview.
##
## Future placement-preview transform changes belong here, not on the host.

## True when [param p_session] is in a 2D placement-preview state that
## should consume rotation/flip input (PLACE mode, a selected
## scene_entry, no active manipulation target, and not a 3D session).
static func applies(p_session: PlacementSession, p_is_3d: bool) -> bool:
	if p_session == null or p_session.states == null:
		return false
	var mode: int = p_session.states.mode.current if p_session.states.mode else PlacementEnums.Mode.OFF
	var is_place_mode := PlacementEnums.is_placement_mode(mode)
	if not is_place_mode:
		return false
	if p_session.selected_entry == null:
		return false
	if p_is_3d:
		# 3D sessions use the dedicated yaw-rotation path
		# (ObjectPlacementService3D.rotate_preview); the 2D path below is
		# ManipulationParent-only and would silently no-op for 3D.
		return false
	var manip := p_session.states.manipulation if p_session.states else null
	if manip != null and manip.active_manipulatable != null:
		# An active manipulation target (MOVE picked up an object) defers to
		# the manipulation path even if the mode hasn't fully switched yet.
		return false
	return true


## Applies rotation to the session's preview [ManipulationParent], honoring
## [member ManipulationSettings.enable_rotate] + [member ManipulationSettings.rotate_increment_degrees].
static func apply_rotation(p_session: PlacementSession, p_settings: ManipulationSettings, p_clockwise: bool) -> void:
	if p_session == null or p_session.states == null:
		return
	var parent: ManipulationParent = p_session.states.manipulation.parent if p_session.states.manipulation else null
	if parent == null or not is_instance_valid(parent):
		return
	if p_settings != null and not p_settings.enable_rotate:
		return
	var increment: float = p_settings.rotate_increment_degrees if p_settings != null else 90.0
	var degrees: float = -increment if p_clockwise else increment
	parent.apply_rotation(degrees)


## Applies flip to the session's preview [ManipulationParent], honoring the
## per-axis [member ManipulationSettings.enable_flip_horizontal] /
## [member ManipulationSettings.enable_flip_vertical] gates.
static func apply_flip(p_session: PlacementSession, p_settings: ManipulationSettings, p_horizontal: bool) -> void:
	if p_session == null or p_session.states == null:
		return
	var parent: ManipulationParent = p_session.states.manipulation.parent if p_session.states.manipulation else null
	if parent == null or not is_instance_valid(parent):
		return
	if p_settings != null:
		if p_horizontal and not p_settings.enable_flip_horizontal:
			return
		if not p_horizontal and not p_settings.enable_flip_vertical:
			return
	if p_horizontal:
		parent.apply_horizontal_flip()
	else:
		parent.apply_vertical_flip()
