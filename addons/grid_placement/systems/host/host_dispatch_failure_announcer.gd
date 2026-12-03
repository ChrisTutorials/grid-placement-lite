## Publishes host facade rejections on the matching action channel.
extends RefCounted

static func announce(
	p_session: PlacementSession,
	p_report: PlacementReport,
	p_message: String,
	p_action: PlacementEnums.Action,
) -> void:
	if p_session == null or p_session.states == null:
		return
	if p_action == PlacementEnums.Action.PLACE:
		if p_session.states.building == null:
			return
		if p_session.selected_entry == null \
			and not String(p_session.selected_terrain_name).is_empty():
			var terrain_data := PlacementActionData.build_terrain_action(
				p_report, PlacementEnums.PlacementType.TERRAIN,
				p_session.selected_terrain_name,
				PlacementActionData.INVALID_CELL, 0)
			p_session.states.building.action_performed.emit(terrain_data)
			return
		var entry: ScenePlacementEntry = p_session.selected_entry
		var data := PlacementActionData.build_object_action(
			entry, p_report, PlacementEnums.PlacementType.SINGLE, entry,
			StringName(), PlacementActionData.INVALID_CELL, 0)
		p_session.states.building.action_performed.emit(data)
		return
	if p_session.states.manipulation == null:
		return
	var manipulation: ManipulationState = p_session.states.manipulation
	var failed := ManipulationData.new(
		manipulation.get_manipulator(),
		manipulation.active_manipulatable,
		null,
		p_action)
	failed.message = p_message
	failed.status = PlacementEnums.Status.FAILED
	manipulation.action_performed.emit(failed)

