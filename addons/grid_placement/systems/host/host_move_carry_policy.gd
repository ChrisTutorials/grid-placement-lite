## Host 3D move ground-carry policy: which GRID moves ride the terrain,
## the ground-follow carry height, the live drop-validity preview, and the
## drop-grounding gate that mirrors the manipulation confirm path.
##
## Extracted from GridPlacementHost to keep the host under its architecture
## ceiling. Owns no scene state: service/registry/session reads go through
## the host reference (same seam as HostManipulationDispatch).
extends RefCounted

var _host: GridPlacementHost


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## True when a 3D GRID move rides the ground and ignores other objects'
## volumes: CELL (or unprofiled) entries without attachment requirements.
## Smooth moves, attached/socket mounts, and unknown provenance stay strict
## (object-aware carry + full overlap checks). Overlap leniency only — carry
## height is a geometry question answered by [_wants_ground_carry].
func is_lenient_move(p_move: ManipulationData) -> bool:
	if not _wants_ground_carry(p_move):
		return false
	var profile := _grid_move_profile(p_move)
	if profile == null:
		return true
	var settings: ObjectPlacementSettings3D = null
	if _host._object_placement_service_3d != null:
		settings = _host._object_placement_service_3d.get_settings()
	return profile.resolve_attachment(settings) != PlacementSnapProfile3D.AttachmentRequirement.REQUIRED


## True when a 3D GRID move's carried ghost should ground-follow: CELL (or
## unprofiled) entries, whose origin lives on the ground plane. Attachment
## requirements gate DROP validity, never carry height — a CELL piece that
## needs walls nearby (roof slopes) still rides the grid surface. Riding the
## 3D cursor instead would lurch the carry with every wall-top hit and
## strand drops at cursor height. Smooth moves, socket mounts, and unknown
## provenance stay strict (cursor-riding carry).
func _wants_ground_carry(p_move: ManipulationData) -> bool:
	if not _is_grid_move(p_move):
		return false
	var profile := _grid_move_profile(p_move)
	if profile == null:
		return true
	return profile.snap_mode == PlacementSnapProfile3D.SnapMode.CELL


## True when the move carries a live 3D GRID record with a resolvable
## source node. Shared provenance gate for the carry predicates.
func _is_grid_move(p_move: ManipulationData) -> bool:
	if p_move == null or p_move.source == null:
		return false
	var source_node := p_move.source.root as Node3D
	if source_node == null or not is_instance_valid(source_node):
		return false
	if _host._placement_world_registry_3d == null:
		return false
	var record := _host._placement_world_registry_3d.get_record_for_root(source_node)
	return record != null \
		and record.coordinate_mode == PlacementWorldRecord.CoordinateMode.GRID


## Snap profile governing a GRID move's source, or null when the entry or
## its profile cannot be resolved. Call only after [_is_grid_move].
func _grid_move_profile(p_move: ManipulationData) -> PlacementSnapProfile3D:
	var source_node := p_move.source.root as Node3D
	var entry: ScenePlacementEntry = _host._smooth_coordinator_or_create().entry_for_node(source_node)
	if entry == null:
		return null
	return entry.snap_profile_3d


## Grid surface height under a world XZ for ground-follow carry. Grid cells
## only, so props never lift the carried ghost. Returns
## [constant ObjectPlacementGeometry3D.NO_GROUND] when the column has no
## ground (the carry holds height and the preview red-lights).
func ground_height(p_world_pos: Vector3) -> float:
	if _host._object_placement_service_3d == null:
		return ObjectPlacementGeometry3D.NO_GROUND
	# Untyped fetch: assigning a freed GridMap to a typed var script-errors,
	# and a level rebuild may free the map under a live carry. NO_GROUND
	# holds carry height — the documented no-ground fallback.
	var grid_raw := _host._object_placement_service_3d.get_grid()
	if grid_raw == null or not is_instance_valid(grid_raw):
		return ObjectPlacementGeometry3D.NO_GROUND
	var grid: GridMap = grid_raw
	var cell := grid.local_to_map(grid.to_local(p_world_pos))
	return ObjectPlacementGeometry3D.resolve_surface_height(
		cell, grid, _host._object_placement_service_3d.get_settings())


## Arms ground-follow carry for a CELL GRID grab (no-op otherwise): the
## ghost keeps its rest height above the grid surface under the cursor.
## Elevated sources descend by whole cells (sub-cell origin height kept), so
## legacy floats land instead of stranding the carry.
func begin_carry(p_move: ManipulationData) -> void:
	if not _wants_ground_carry(p_move):
		return
	if _host._object_placement_service_3d == null:
		return
	var session := _host._current_session()
	if session == null or session.states == null or session.states.manipulation == null:
		return
	# Untyped fetch: the rig rides the positioner, so a teardown frees
	# it under the live session — and assigning freed to a typed var
	# script-errors. No rig, no ground-follow (plain carry continues).
	var parent_raw := session.states.manipulation.parent_3d
	if parent_raw == null or not is_instance_valid(parent_raw):
		return
	var parent_3d: ManipulationParent3D = parent_raw
	var source_node := p_move.source.root as Node3D
	var ghost := p_move.target.root as Node3D
	if source_node == null or ghost == null:
		return
	if not is_instance_valid(source_node) or not is_instance_valid(ghost):
		return
	var offset := 0.0
	var grid_raw := _host._object_placement_service_3d.get_grid()
	if grid_raw != null and is_instance_valid(grid_raw):
		var grid: GridMap = grid_raw
		var source_cell := grid.local_to_map(grid.to_local(source_node.global_position))
		var surface := ObjectPlacementGeometry3D.resolve_surface_height(
			source_cell, grid, _host._object_placement_service_3d.get_settings())
		if surface != ObjectPlacementGeometry3D.NO_GROUND:
			var cell_h: float = grid.cell_size.y
			if cell_h <= 0.0:
				cell_h = 1.0
			offset = fmod(maxf(0.0, source_node.global_position.y - surface), cell_h)
	parent_3d.begin_ground_carry(_host, ghost, offset)


## Live drop preview for the active 3D move carry: mirrors the confirm gates
## (overlap, grounding, grid projection) without mutating. Drives the
## green/red carry highlight. Authored move_rules still gate only the commit
## (they are service-owned and not reachable for live evaluation).
func drop_preview_valid() -> bool:
	var session := _host._current_session()
	if session == null or session.states == null or session.states.manipulation == null:
		return false
	var data := session.states.manipulation.data
	if data == null or data.action != PlacementEnums.Action.MOVE:
		return false
	if data.source == null or data.target == null:
		return false
	var source_node := data.source.root as Node3D
	var ghost := data.target.root as Node3D
	if source_node == null or ghost == null:
		return false
	if not is_instance_valid(source_node) or not is_instance_valid(ghost):
		return false
	if _host._smooth_move_blocked(data):
		return false
	if not grounded(data):
		return false
	if _host._placement_world_registry_3d != null and _host._object_placement_service_3d != null:
		var record := _host._placement_world_registry_3d.get_record_for_root(source_node)
		if record != null and record.coordinate_mode == PlacementWorldRecord.CoordinateMode.GRID:
			if not _host._object_placement_service_3d.would_projection_apply_for_move(source_node, ghost):
				return false
	return true


## 3D move-drop grounding: the carried ghost must rest on the terrain,
## like a fresh CELL placement. Overlap stays with the commit path (which
## fails closed); this closes only the floating-drop gap the commit never
## sees. Socket-mounted records (edge/face/top/corner) rest on provider
## geometry by design, so the mount projection authority owns their drop
## validity and grounding applies to CELL moves only. Permissive on
## anything it cannot evaluate (2D, missing service/registry/record).
func grounded(p_move: ManipulationData) -> bool:
	if p_move == null or p_move.target == null or p_move.source == null:
		return true
	var target_node := p_move.target.root as Node3D
	if target_node == null or not is_instance_valid(target_node):
		return true
	if _host._object_placement_service_3d == null:
		return true
	if _host._placement_world_registry_3d != null:
		var source_node := p_move.source.root as Node3D
		if source_node != null and is_instance_valid(source_node):
			var record := _host._placement_world_registry_3d.get_record_for_root(source_node)
			if record != null and record.mount_classification != &"" \
				and record.mount_classification != &"cell":
				return true
	return _host._object_placement_service_3d.is_position_grounded(target_node.global_position)
