## Brush shape policy for the host: which shape a session may use, and how
## the shape follows scene_entry and terrain selection.
##
## Extracted from GridPlacementHost (which was over its line ceiling). The
## state stays where it was (the session's brush state and its meta markers);
## this class owns the rules that decide when that state may change. The host
## keeps the public [method GridPlacementHost.set_brush_shape_for_session] and
## [method GridPlacementHost.sync_brush_shape_to_terrain] as thin delegates.
##
## No class_name by convention (same as HostSceneConsumerBinder): the host
## references it through a preload const so headless runs resolve it
## without an editor import scan.
extends RefCounted


var _host: GridPlacementHost


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Keeps the session brush shape across scene_entry selection.
##
## Selecting a different object or terrain is a choice of *what to place*,
## never of *how* to place it. So the rule is support-based: while the
## newly selected entry can do the live shape, the shape survives the
## switch untouched -- whatever it is, and whatever the new entry's own
## preferred tool happens to be. A FILL chosen by the user survives
## picking a prop that lists SINGLE first, and a deliberately chosen
## SINGLE survives picking a wall that prefers LINE.
##
## The single exception is a shape the entry genuinely cannot perform
## (a LINE/FILL/OUTLINE drag over a SINGLE-only 1x1 prop). That clamps
## to SINGLE -- the user's other default -- rather than to the entry's
## first multi-cell tool, because a single piece has nothing to fill and
## auto-selecting a drag mode the user did not ask for is the same
## surprise in miniature.
##
## On a pristine session (no recorded choice) an entry that opts into a
## multi-cell tool still auto-selects its preferred tool, so picking a
## wall or floor starts ready to drag. The session is marked so
## [method restore_after_entry] can reset it on
## deselection.
func sync_to_entry(p_entry: ScenePlacementEntry, p_session: PlacementSession) -> void:
	if p_session == null or _host._group == null:
		return
	if p_entry == null or not is_instance_valid(p_entry):
		return
	var brush_state := _host._ensure_brush_state_for_session(p_session)
	var current := brush_state.get_brush_shape()
	var has_user_choice := p_session.has_meta(&"gp_brush_shape_user_choice")
	var preferred := preferred_for_entry(p_entry)

	# A pristine session has no mode of its own, so the entry picks one:
	# a multi-cell-capable entry starts ready to drag. Once the user has
	# touched the mode bar, their choice outranks the entry's default.
	if not has_user_choice:
		if current == preferred:
			return
		apply(p_session, preferred)
		p_session.set_meta(&"gp3d_brush_shape_from_entry", true)
		return

	# The user chose this mode; keep it while the entry supports it.
	if p_entry.resolve_object_tools().has(current):
		return
	apply(p_session, PlacementEnums.ObjectTool.SINGLE)
	p_session.set_meta(&"gp3d_brush_shape_from_entry", true)

## Resets a scene_entry-driven brush shape on deselection. Falls back to the
## user's last explicit brush choice when one was recorded via
## [method set_brush_shape_for_session], otherwise to SINGLE; terrain palette
## choices survive either way.
func restore_after_entry(p_session: PlacementSession) -> void:
	if p_session == null or not p_session.has_meta(&"gp3d_brush_shape_from_entry"):
		return
	p_session.remove_meta(&"gp3d_brush_shape_from_entry")
	var fallback := int(p_session.get_meta(&"gp_brush_shape_user_choice", PlacementEnums.ObjectTool.SINGLE))
	apply(p_session, fallback)


## Sets [param p_shape] through the brush coordinator when one is bound, else
## on [param p_session]'s registry brush state (3D sessions have no coordinator).
func apply(p_session: PlacementSession, p_shape: int) -> void:
	if _host._group != null and _host._group.brush_coordinator != null:
		_host._group.brush_coordinator.set_brush_shape(p_shape)
	else:
		_host._ensure_brush_state_for_session(p_session).set_brush_shape(p_shape)

## First opt-in multi-cell tool of [param p_entry], or SINGLE.
func preferred_for_entry(p_entry: ScenePlacementEntry) -> int:
	if p_entry == null or not is_instance_valid(p_entry):
		return PlacementEnums.ObjectTool.SINGLE
	for tool_value: int in p_entry.resolve_object_tools():
		if tool_value != PlacementEnums.ObjectTool.SINGLE:
			return tool_value
	return PlacementEnums.ObjectTool.SINGLE

## Fail-closed shape gate for stale buttons and code callers. The UI hides
## illegal shapes, but a press must still report instead of silently applying.
func allowed_for_session(p_session: PlacementSession, p_shape: int) -> bool:
	if p_session == null:
		return false
	var object_entry: ScenePlacementEntry = p_session.selected_entry
	if object_entry != null:
		return object_entry.resolve_object_tools().has(p_shape)
	if not p_session.selected_terrain_name.is_empty():
		return terrain_shapes_allowed(p_session).has(p_shape)
	# No active selection yet: the route bar's dimensional set is the only
	# restriction. A concrete object/terrain profile above is authoritative.
	return true


## Dimensional terrain tool set intersected with the selected tile entry.
## A blank or unresolved selection offers SINGLE only.
func terrain_shapes_allowed(p_session: PlacementSession) -> Array[PlacementEnums.ObjectTool]:
	if p_session == null:
		return [PlacementEnums.ObjectTool.SINGLE]
	var allowed: Array[PlacementEnums.ObjectTool] = [PlacementEnums.ObjectTool.SINGLE]
	if _host._is_3d_session(p_session):
		allowed.append_array([
			PlacementEnums.ObjectTool.LINE,
			PlacementEnums.ObjectTool.RECTANGLE_OUTLINE,
			PlacementEnums.ObjectTool.RECTANGLE_FILL,
		])
	else:
		allowed.append_array([
			PlacementEnums.ObjectTool.LINE,
			PlacementEnums.ObjectTool.RECTANGLE_OUTLINE,
			PlacementEnums.ObjectTool.RECTANGLE_FILL,
			PlacementEnums.ObjectTool.FLOOD_FILL,
		])
	var terrain_name: StringName = p_session.selected_terrain_name
	if terrain_name.is_empty():
		return allowed
	var entry: TilePlacementEntry = p_session.selected_terrain_entry
	if entry == null:
		var palette: TerrainPalette = p_session.selected_terrain_palette
		if palette != null:
			for candidate: TilePlacementEntry in palette.get_entries():
				if candidate != null and candidate.terrain_name == terrain_name:
					entry = candidate
					break
		if entry == null:
			var catalog := TerrainCatalogFilter.catalog_from_session(p_session)
			if catalog != null:
				entry = catalog.find_tile_entry(terrain_name)
	if entry == null:
		return allowed
	return entry.resolve_terrain_tools(allowed)

## Coerces a stale brush shape when the selected terrain entry restricts
## tools: a shape the entry omits falls back to SINGLE (or the entry's first
## listed tool when SINGLE itself is omitted). Writes the brush state
## directly without recording a user choice, mirroring
## [method sync_to_entry]. No-ops without a session, a
## selected terrain entry, or a tool restriction; the brush bar calls this
## on every refresh so route switches cannot strand an unsupported shape
## behind hidden buttons.
func sync_to_terrain(p_session: PlacementSession) -> void:
	if p_session == null or _host._group == null:
		return
	var entry: TilePlacementEntry = p_session.selected_terrain_entry
	if entry == null or entry.supported_terrain_tools.is_empty():
		return
	var state := _host._ensure_brush_state_for_session(p_session)
	if entry.supported_terrain_tools.has(state.get_brush_shape()):
		return
	var fallback := PlacementEnums.ObjectTool.SINGLE
	if not entry.supported_terrain_tools.has(fallback):
		fallback = int(entry.supported_terrain_tools[0])
	apply(p_session, fallback)
