## Mount-family CELL placement: edge, top, corner and face validation, preview
## and commit for ObjectPlacementService3D.
##
## Extracted from ObjectPlacementService3D (which was over its line ceiling).
## The collaborator owns the mount logic only; the service still owns the
## shared state (the mount registry, the active entry, the preview ghost, the
## world registry and the diagnostics) and passes it through the service
## reference. Every service member the family reads or writes is reached as
## _service.<name>, so the state stays single-owned.
##
## No class_name by convention (same as the other 3D service collaborators):
## the service references it through a preload const.
extends RefCounted


var _service: ObjectPlacementService3D


func _init(p_service: ObjectPlacementService3D) -> void:
	_service = p_service


## Blocking issues for mounting [param p_entry] on the [param p_edge] edge of
## host cell [param p_cell]; empty means valid. Replacing a wall that still
## carries mounted pieces is refused.
func validate_edge(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	_service._warm_entry_span(p_entry)
	var issues := PlacementValidation3D.validate_edge(p_cell, p_edge, p_entry, _service._validation_context()).issues
	if issues.is_empty() and can_replace_edge(p_cell, p_edge, p_entry) \
			and _edge_replace_has_dependents(p_cell, p_edge):
		issues.append("That wall supports mounted pieces; remove them before replacing it.")
	return issues

## True when mounting [param p_entry] on [param p_edge] of [param p_cell]
## replaces the current occupant. Delegates to the validator's replace gate
## (same-type family, different entry, allowed) so preview, validation, and
## commit cannot disagree.
func can_replace_edge(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> bool:
	var edge_key := ObjectPlacementGeometry3D.edge_key(p_cell, p_edge)
	if not _service._mounts.edges.has(edge_key):
		return false
	var node := _service._mounts.edges[edge_key] as Node3D
	if node == null or not is_instance_valid(node):
		return false
	return PlacementValidation3D.is_same_type_edge_replace(_service._validation_context(), edge_key, p_entry)

## Mount of the committed EDGE piece whose span covers the [param p_edge]
## slot of [param p_cell], as [code][anchor_cell, anchor_edge][/code];
## [code][GridCellRaycaster3D.MISS, ZERO][/code] when no piece covers it. A piece wider than one
## cell (a 2 m house wall) registers only its anchor slot, so a cursor aimed
## at its second tile names a slot the piece covers but does not own. Only
## pieces on the same line and level (parallel edges) count; a
## perpendicular piece merely touching the slot is not covering it.
func get_edge_occupant_mount(p_cell: Vector3i, p_edge: Vector3i) -> Array[Vector3i]:
	var none: Array[Vector3i] = [GridCellRaycaster3D.MISS, Vector3i.ZERO]
	if absi(p_edge.x) + absi(p_edge.z) != 1 or p_edge.y != 0:
		return none
	var owner := _service.get_edge_node(p_cell, p_edge)
	if owner != null:
		var owned := _service._mounts.placement_records.get(owner) as PlacementMount
		if owned != null:
			return [owned.cell, owned.edge]
		return [p_cell, p_edge]
	if _service._grid == null or not is_instance_valid(_service._grid):
		return none
	var slot_local: Vector3 = _service._grid.map_to_local(ObjectPlacementGeometry3D.column_key(p_cell)) \
		+ Vector3(float(p_edge.x) * _service._grid.cell_size.x * 0.5, 0.0,
			float(p_edge.z) * _service._grid.cell_size.z * 0.5)
	var slot_world: Vector3 = _service._grid.to_global(slot_local)
	var slot := Vector2(slot_world.x, slot_world.z)
	var along_x := p_edge.z != 0
	var context := _service._validation_context()
	for key: Variant in _service._mounts.edges:
		var node := _service._mounts.edges[key] as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var mount := _service._mounts.placement_records.get(node) as PlacementMount
		if mount == null or mount.entry == null or (mount.edge.z != 0) != along_x:
			continue
		if mount.cell.y != p_cell.y:
			continue
		var span: Rect2 = PlacementValidation3D._span_world_rect(mount.cell, mount.edge, mount.entry, context)
		if span.size.x <= 0.0 or span.size.y <= 0.0:
			continue
		# Strictly inside along the line: a neighbor's span END touches the
		# slot boundary, never its midpoint, but float noise must not count.
		var lo := span.position.x if along_x else span.position.y
		var hi := span.end.x if along_x else span.end.y
		var at := slot.x if along_x else slot.y
		var across_lo := span.position.y if along_x else span.position.x
		var across_hi := span.end.y if along_x else span.end.x
		var across := slot.y if along_x else slot.x
		if at > lo + 0.01 and at < hi - 0.01 and across >= across_lo - 0.01 and across <= across_hi + 0.01:
			return [mount.cell, mount.edge]
	return none

## True when the occupant of an occupied edge carries mounted FACE or TOP
## dependents, which block same-type replacement until removed.
func _edge_replace_has_dependents(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	var node := _service.get_edge_node(p_cell, p_edge)
	if node == null:
		return false
	var snapshot := _service._mounts.capture(node)
	return _service._mounts.has_face_dependents(snapshot, node) \
		or _service._mounts.has_top_dependents(snapshot, node)

## Validates every candidate cell of a CELL drag span once, in commit order,
## and returns the per-cell evidence parallel to [param p_cells]. See
## [method ObjectPlacementSpanGhosts3D.resolve_cell_span].
func resolve_cell_span(p_cells: Array[Vector3i]) -> Array[PlacementValidation3D.Result]:
	return ObjectPlacementSpanGhosts3D.resolve_cell_span(_service, p_cells)


## Ghosts a CELL drag span: one pooled ghost per candidate cell, tinted from
## [param p_valids] — the caller's ordered verdicts, in commit order. See
## [method ObjectPlacementSpanGhosts3D.preview_cell_span].
func update_preview_cell_span(
	p_cells: Array[Vector3i],
	p_valids: Array[bool],
	p_validations: Array[PlacementValidation3D.Result] = [],
) -> Array[bool]:
	return ObjectPlacementSpanGhosts3D.preview_cell_span(_service, p_cells, p_valids, p_validations)


## Edge of the EDGE mount the preview is posed on, or [constant Vector3i.ZERO]
## when the preview is not an EDGE mount.
func get_preview_edge() -> Vector3i:
	return _service._preview_edge


## Grid cells an EDGE mount's span covers on [param p_edge] of [param p_cell],
## rotated with the mount. Empty when the entry authors no span. Indicators draw
## these tiles so they match the footprint the wall stands on.
func edge_span_cells(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> Array[Vector3i]:
	return PlacementValidation3D.edge_span_cells(p_cell, p_edge, p_entry, _service._validation_context())


## Moves/tints the ghost for an EDGE placement. Returns validity.
func update_preview_edge(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	if not _service._begin_preview(p_cell, ObjectPlacementService3D.PreviewMount.EDGE):
		return false
	_service._preview_edge = p_edge
	if not _pose_edge_node(_service._ghost, p_cell, p_edge):
		_service.clear_preview()
		return false
	var issues: Array[String] = validate_edge(p_cell, p_edge, _service._active_entry)
	_service._emit_decision_diagnostic(p_cell, &"edge", issues, p_edge)
	var valid: bool = issues.is_empty()
	_service._apply_preview_validity(valid)
	if valid and can_replace_edge(p_cell, p_edge, _service._active_entry):
		_service._set_preview_hidden_replaced(_service.get_edge_node(p_cell, p_edge))
	_service._emit_preview_diagnostic(p_cell, &"edge", valid, issues, p_edge)
	return valid
## Ghosts an EDGE drag span: one pooled ghost per authored mount. See
## [method ObjectPlacementSpanGhosts3D.preview_edge_span].
func _update_preview_edge_span(p_cells: Array[Vector3i], p_edges: Array[Vector3i]) -> Array[bool]:
	return ObjectPlacementSpanGhosts3D.preview_edge_span(_service, p_cells, p_edges)


## Returns the placed root node, or null when invalid (issues to the logger).
func try_place_at_edge(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	return try_place_report_edge(p_cell, p_edge).placed


## Structured report for an EDGE mount. On success [member PlacementReport.placed]
## holds the mounted root node; when blocked, [method PlacementReport.get_issues]
## carries every failed [method validate_edge] rule so consumers can surface the
## exact rejection reason (occupied socket, incompatible snap-family, missing
## adjacent mount) instead of only observing a null node. Mirrors
## [method try_place_report] for grid-cell commits.
func try_place_report_edge(p_cell: Vector3i, p_edge: Vector3i) -> PlacementReport:
	return _try_place_mount_report(p_cell, p_edge, "edge", validate_edge, _commit_edge)

## Shared EDGE / FACE / TOP / CORNER commit report: validates with
## [param p_validate], commits with [param p_commit], and names the mount
## [param p_kind] in the failure message.
func _try_place_mount_report(
	p_cell: Vector3i, p_mount: Vector3i, p_kind: String,
	p_validate: Callable, p_commit: Callable,
) -> PlacementReport:
	var report := PlacementReport.new(null, _service._ghost, null, PlacementEnums.Action.PLACE)
	if not _service.is_configured():
		PlacementLogger.error("[ObjectPlacementService3D] Not configured (call _service.configure() first).")
		report.add_issue("Placement isn't ready yet.")
		return report
	if p_cell == GridCellRaycaster3D.MISS:
		report.add_issue("Point at a grid cell to place.")
		return report
	if _service._active_entry == null:
		report.add_issue("Select an object to place first.")
		return report
	var issues: Array[String] = p_validate.call(p_cell, p_mount, _service._active_entry)
	if not issues.is_empty():
		for issue: String in issues:
			report.add_issue(issue)
		return report
	var node := p_commit.call(p_cell, p_mount) as Node3D
	if node == null:
		PlacementLogger.error("[ObjectPlacementService3D] Failed to mount '%s' on %s %s of %s as Node3D" % [
			_service._active_entry.display_name, p_kind, str(p_mount), str(p_cell)])
		report.add_issue("This object can't be placed here.")
		return report
	report.placed = node
	return report


## Replaces a same-type EDGE mount after registering its successor.
func _commit_edge(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	var replaced := _service.get_edge_node(p_cell, p_edge)
	var world_snapshot: PlacementWorldRegistry.Snapshot = (
		_service._world_registry.snapshot_state() if replaced != null and _service._world_registry != null else null)
	if replaced != null:
		if not can_replace_edge(p_cell, p_edge, _service._active_entry) \
			or _edge_replace_has_dependents(p_cell, p_edge):
			return null
	var node: Node3D = _service._active_entry.packed_scene.instantiate() as Node3D
	if node == null:
		return null
	_service._objects_parent.add_child(node, true)
	if not _pose_edge_node(node, p_cell, p_edge):
		node.free()
		return null
	var mount := PlacementMount.for_edge(p_cell, p_edge, _service._active_entry)
	if not _service._occupancy_gate_or_create().can_apply_edge(p_cell, p_edge, _service._active_entry, replaced) \
		or not _service._register_world_record(node, _service._active_entry, mount, null, {
			&"edge_socket": ObjectPlacementGeometry3D.edge_key(p_cell, p_edge),
		}):
		node.free()
		return null
	if replaced != null and not _remove_superseded_node(replaced):
		if not _service._world_registry.restore_state(world_snapshot):
			PlacementLogger.error("ObjectPlacementService3D: edge replacement rollback failed")
		_service._set_preview_hidden_replaced(null)
		node.free()
		return null
	_service._record_projection(node, _service._active_entry, mount)
	_service.object_placed.emit(p_cell, node, _service._active_entry)
	if replaced != null:
		PlacementLogger.info("[ObjectPlacementService3D] replaced edge %s of %s with '%s'" % [
				str(p_edge), str(p_cell), _service._active_entry.display_name])
	else:
		PlacementLogger.info("[ObjectPlacementService3D] mounted '%s' on edge %s of %s" % [
				_service._active_entry.display_name, str(p_edge), str(p_cell)])
	return node

## Removes an old EDGE node only when its registry removal succeeds.
func _remove_superseded_node(p_old: Node3D) -> bool:
	if p_old == null or not is_instance_valid(p_old):
		return true
	var record: PlacementWorldRecord = null
	if _service._world_registry != null:
		record = _service._world_registry.get_record_for_root(p_old)
	var removed := true
	if record != null:
		removed = _service._unregister_placed_node(p_old, record)
	elif _service._mounts.placement_records.has(p_old):
		removed = _service.unregister_placed_node_local(p_old)
	if not removed:
		return false
	if _service._preview_hidden_replaced == p_old:
		_service._preview_hidden_replaced = null
	if is_instance_valid(p_old):
		p_old.free()
	return true


## Temporarily unregisters decor; the caller restores it on failed commit.
func _clear_decor_for_commit(p_cell: Vector3i, p_validation: PlacementValidation3D.Result) -> bool:
	if p_validation.cleared_decor.is_empty():
		return true
	for node: Node3D in p_validation.cleared_decor:
		if not is_instance_valid(node):
			continue
		if not _service._unregister_placed_node(node):
			PlacementLogger.warn("[ObjectPlacementService3D] decor removal refused; commit aborted at %s" % str(p_cell))
			return false
	_service._invalidate_cell_validation_cache()
	for cell: Vector3i in ObjectPlacementGeometry3D.footprint_cells(p_cell, _service._active_entry, _service._preview_yaw_steps):
		var storey := ObjectPlacementGeometry3D.occupancy_storey(p_cell, _service._active_entry)
		if _service._mounts.occupant_at(Vector3i(cell.x, storey, cell.z)) != null:
			PlacementLogger.warn("[ObjectPlacementService3D] column %s still occupied after decor clear; commit aborted" % str(cell))
			return false
	return true

## Blocking issues for mounting [param p_entry] on a registered vertical face;
## empty means valid.
func validate_face(p_cell: Vector3i, p_face_normal: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return PlacementValidation3D.validate_face(p_cell, p_face_normal, p_entry, _service._validation_context()).issues

## Moves/tints the ghost for a FACE placement. Returns validity.
func update_preview_face(p_cell: Vector3i, p_face_normal: Vector3i) -> bool:
	if not _service._begin_preview(p_cell, ObjectPlacementService3D.PreviewMount.FACE):
		return false
	var resolution := FaceMountResolver3D.resolve(
		p_cell, p_face_normal, _service._active_entry, _service._grid, _service._settings,
		_faces_provider_for(p_cell, p_face_normal))
	_service._ghost.global_transform = resolution.transform
	var issues: Array[String] = validate_face(p_cell, p_face_normal, _service._active_entry)
	_service._emit_decision_diagnostic(p_cell, &"face", issues, p_face_normal)
	var valid: bool = issues.is_empty()
	_service._apply_preview_validity(valid)
	_service._emit_preview_diagnostic(p_cell, &"face", valid, issues, p_face_normal)
	return valid

## Commits the active FACE entry on a registered wall face. Returns the placed
## root node, or null when invalid (issues to the logger).
func try_place_at_face(p_cell: Vector3i, p_face_normal: Vector3i) -> Node3D:
	return try_place_report_face(p_cell, p_face_normal).placed


## Structured report for a FACE mount. On success [member PlacementReport.placed]
## holds the mounted root node; when blocked, [method PlacementReport.get_issues]
## carries every failed [method validate_face] rule so consumers can surface the
## exact rejection reason (unregistered face, occupied height band, incompatible
## snap-family) instead of only observing a null node. Mirrors
## [method try_place_report] for grid-cell commits.
func try_place_report_face(p_cell: Vector3i, p_face_normal: Vector3i) -> PlacementReport:
	return _try_place_mount_report(p_cell, p_face_normal, "face", validate_face, _commit_face)


## The provider node that registered the given face, via the face's owning
## placement node. Null when the face is unregistered (callers fall back).
func _faces_provider_for(p_cell: Vector3i, p_face_normal: Vector3i) -> Node3D:
	var owner: Node3D = _service._mounts.faces.get(ObjectPlacementGeometry3D.face_key(p_cell, p_face_normal))
	if owner != null and is_instance_valid(owner):
		return owner
	return null


## Seats a FACE node through the mount resolver (declared-socket mate or
## cell-derived fallback). Shared by commits and move drops so a moved
## window lands exactly where a fresh placement would. Returns whether the
## declared-socket path served the pose.
func _pose_face_node(
	p_node: Node3D, p_cell: Vector3i, p_face_normal: Vector3i, p_entry: ScenePlacementEntry
) -> bool:
	var resolution := FaceMountResolver3D.resolve(
		p_cell, p_face_normal, p_entry, _service._grid, _service._settings,
		_faces_provider_for(p_cell, p_face_normal))
	p_node.global_transform = resolution.transform
	return resolution.socket_declared


## Shared FACE-commit path used by [method try_place_report_face]. Assumes the
## face already validated clean.
func _commit_face(p_cell: Vector3i, p_face_normal: Vector3i) -> Node3D:
	var node: Node3D = _service._active_entry.packed_scene.instantiate() as Node3D
	if node == null:
		return null
	_service._objects_parent.add_child(node, true)
	var socket_declared := _pose_face_node(node, p_cell, p_face_normal, _service._active_entry)
	if not socket_declared:
		PlacementLogger.info(
			"[ObjectPlacementService3D] face mount '%s' used cell-derived fallback transform" % _service._active_entry.display_name)
	else:
		PlacementLogger.info(
			"[ObjectPlacementService3D] face mount '%s' used declared FaceSocket transform" % _service._active_entry.display_name)
	var mount := PlacementMount.for_face(p_cell, p_face_normal, _service._active_entry)
	if not _service._occupancy_gate_or_create().can_apply_face(p_cell, p_face_normal, _service._active_entry) \
		or not _service._register_world_record(node, _service._active_entry, mount, null, {
			&"face_socket": ObjectPlacementGeometry3D.face_occupancy_key(
				p_cell, p_face_normal, ObjectPlacementGeometry3D.mount_height_band(_service._active_entry)),
		}):
		node.free()
		return null
	_service._record_projection(node, _service._active_entry, mount)
	_service.object_placed.emit(p_cell, node, _service._active_entry)
	PlacementLogger.info("[ObjectPlacementService3D] mounted '%s' on face %s of %s" % [
			_service._active_entry.display_name, str(p_face_normal), str(p_cell)])
	return node


## True when a committed piece (roof, gable) is mounted on the TOP mount above
## the [param p_edge] edge of [param p_cell].
func is_top_occupied(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	return _service._mounts.tops.has(ObjectPlacementGeometry3D.top_key(p_cell, p_edge))


## Blocking issues for mounting [param p_entry] on the TOP mount above the
## [param p_edge] edge of [param p_cell]; empty means valid.
func validate_top(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return PlacementValidation3D.validate_top(p_cell, p_edge, p_entry, _service._validation_context()).issues


## Blocking issues for mounting [param p_entry] on the [param p_corner] corner
## of [param p_cell]; empty means valid.
func validate_corner(p_cell: Vector3i, p_corner: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return PlacementValidation3D.validate_corner(p_cell, p_corner, p_entry, _service._validation_context()).issues


## Moves the ghost onto the TOP mount above the [param p_edge] edge of [param
## p_cell] and validates it. Returns true when a commit there would succeed.
func update_preview_top(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	if not _service._begin_preview(p_cell, ObjectPlacementService3D.PreviewMount.TOP):
		return false
	var host := _top_host_for(p_cell, p_edge)
	if not _pose_top_node(_service._ghost, p_cell, p_edge, host):
		_service.clear_preview()
		return false
	var issues: Array[String] = validate_top(p_cell, p_edge, _service._active_entry)
	_service._emit_decision_diagnostic(p_cell, &"top", issues, p_edge)
	var valid: bool = issues.is_empty()
	_service._apply_preview_validity(valid)
	_service._emit_preview_diagnostic(p_cell, &"top", valid, issues, p_edge)
	return valid

## Moves the ghost onto the [param p_corner] corner of [param p_cell] and
## validates it. Returns true when a commit there would succeed.
func update_preview_corner(p_cell: Vector3i, p_corner: Vector3i) -> bool:
	if not _service._begin_preview(p_cell, ObjectPlacementService3D.PreviewMount.CORNER):
		return false
	_service._ghost.global_transform = _resolved_corner_transform(p_cell, p_corner)
	var issues: Array[String] = validate_corner(p_cell, p_corner, _service._active_entry)
	_service._emit_decision_diagnostic(p_cell, &"corner", issues, p_corner)
	var valid: bool = issues.is_empty()
	_service._apply_preview_validity(valid)
	_service._emit_preview_diagnostic(p_cell, &"corner", valid, issues, p_corner)
	return valid

## Commits the active entry on a TOP mount and returns the placed node, or
## null. See [method try_place_report_top].
func try_place_at_top(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	return try_place_report_top(p_cell, p_edge).placed


## Commits the active entry on a CORNER mount and returns the placed node, or
## null. See [method try_place_report_corner].
func try_place_at_corner(p_cell: Vector3i, p_corner: Vector3i) -> Node3D:
	return try_place_report_corner(p_cell, p_corner).placed


## Commits the active entry on the TOP mount above the [param p_edge] edge of
## [param p_cell] and returns the report; issues explain a rejection.
func try_place_report_top(p_cell: Vector3i, p_edge: Vector3i) -> PlacementReport:
	return _try_place_mount_report(p_cell, p_edge, "top", validate_top, _commit_top)

## Commits the active entry on the [param p_corner] corner of [param p_cell]
## and returns the report; issues explain a rejection.
func try_place_report_corner(p_cell: Vector3i, p_corner: Vector3i) -> PlacementReport:
	return _try_place_mount_report(p_cell, p_corner, "corner", validate_corner, _commit_corner)

func _top_host_for(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	if p_edge == Vector3i.ZERO:
		for candidate: Vector3i in [
			Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)
		]:
			var top_piece: Node3D = _service._mounts.tops.get(ObjectPlacementGeometry3D.top_key(p_cell, candidate))
			if top_piece != null and is_instance_valid(top_piece):
				return top_piece
		for candidate: Vector3i in [
			Vector3i(1, 0, 0), Vector3i(-1, 0, 0), Vector3i(0, 0, 1), Vector3i(0, 0, -1)
		]:
			var wall: Node3D = _service._mounts.edges.get(ObjectPlacementGeometry3D.edge_key(p_cell, candidate))
			if wall != null and is_instance_valid(wall):
				return wall
		return null
	var top_key := ObjectPlacementGeometry3D.top_key(p_cell, p_edge)
	# Stack onto an existing TOP wall (upper story) before the ground EDGE wall.
	var stacked: Node3D = _service._mounts.tops.get(top_key) as Node3D
	if stacked != null and is_instance_valid(stacked) \
			and (_service._mounts.top_families.get(top_key, &"") as StringName) == &"wall":
		return stacked
	var wall: Node3D = _service._mounts.edges.get(ObjectPlacementGeometry3D.edge_key(p_cell, p_edge))
	if wall != null and is_instance_valid(wall):
		return wall
	return null


func _top_height_factor(_p_entry: ScenePlacementEntry) -> float:
	# Decks and story walls seat on the current host wall plate.
	return 1.0


func _apply_grid_edge_pose(
	p_node: Node3D, p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry = null
) -> void:
	var surface := ObjectPlacementGeometry3D.resolve_surface_height(
		ObjectPlacementGeometry3D.column_key(p_cell), _service._grid, _service._settings)
	p_node.global_position = ObjectPlacementGeometry3D.edge_position(
		p_cell, p_edge, _service._grid, surface)
	var entry := p_entry if p_entry != null else _service._active_entry
	var profile: PlacementSnapProfile3D = entry.snap_profile_3d if entry != null else null
	p_node.global_rotation = Vector3(
		0.0, ObjectPlacementGeometry3D._edge_mount_yaw(profile, p_edge), 0.0)


func _apply_grid_top_pose(
		p_node: Node3D,
		p_cell: Vector3i,
		p_edge: Vector3i,
		p_host: Node3D,
		p_entry: ScenePlacementEntry = null,
) -> void:
	var surface := ObjectPlacementGeometry3D.resolve_surface_height(
		ObjectPlacementGeometry3D.column_key(p_cell), _service._grid, _service._settings)
	var entry := p_entry if p_entry != null else _service._active_entry
	p_node.global_position = ObjectPlacementGeometry3D.top_position(
		p_cell, p_edge, _service._grid, surface, p_host, _top_height_factor(entry))
	var top_profile: PlacementSnapProfile3D = entry.snap_profile_3d if entry != null else null
	var top_family: StringName = top_profile.family if top_profile != null else &"roof"
	p_node.global_rotation = Vector3(0.0, ObjectPlacementGeometry3D.top_yaw(p_edge, top_family), 0.0)


## Seats an EDGE piece on Grid EDGE geometry (cell + edge + support height).
func _pose_edge_node(p_node: Node3D, p_cell: Vector3i, p_edge: Vector3i) -> bool:
	if p_node == null:
		return false
	_apply_grid_edge_pose(p_node, p_cell, p_edge)
	return true


## Seats a TOP piece on Grid TOP geometry (cell + edge + host stack height).
func _pose_top_node(
		p_node: Node3D,
		p_cell: Vector3i,
		p_edge: Vector3i,
		p_host: Node3D,
) -> bool:
	if p_node == null:
		return false
	_apply_grid_top_pose(p_node, p_cell, p_edge, p_host)
	return true


func _commit_top(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	var node: Node3D = _service._active_entry.packed_scene.instantiate() as Node3D
	if node == null:
		return null
	var host := _top_host_for(p_cell, p_edge)
	_service._objects_parent.add_child(node)
	if not _pose_top_node(node, p_cell, p_edge, host):
		node.free()
		return null
	var mount := PlacementMount.for_top(p_cell, p_edge, _service._active_entry)
	if not _service._occupancy_gate_or_create().can_apply_top(p_cell, p_edge, _service._active_entry) \
		or not _service._register_world_record(node, _service._active_entry, mount, null, {
			&"top_socket": ObjectPlacementGeometry3D.top_key(p_cell, p_edge),
		}):
		node.free()
		return null
	_service._record_projection(node, _service._active_entry, mount)
	_service.object_placed.emit(p_cell, node, _service._active_entry)
	PlacementLogger.info("[ObjectPlacementService3D] mounted '%s' on top %s of %s" % [
			_service._active_entry.display_name, str(p_edge), str(p_cell)])
	return node


func _resolved_corner_transform(p_cell: Vector3i, p_corner: Vector3i) -> Transform3D:
	var surface := ObjectPlacementGeometry3D.resolve_surface_height(
		ObjectPlacementGeometry3D.column_key(p_cell), _service._grid, _service._settings)
	return Transform3D(
		Basis(Vector3.UP, ObjectPlacementGeometry3D.corner_yaw(p_corner)),
		ObjectPlacementGeometry3D.corner_position(p_cell, p_corner, _service._grid, surface))


func _commit_corner(p_cell: Vector3i, p_corner: Vector3i) -> Node3D:
	var node: Node3D = _service._active_entry.packed_scene.instantiate() as Node3D
	if node == null:
		return null
	_service._objects_parent.add_child(node)
	node.global_transform = _resolved_corner_transform(p_cell, p_corner)
	var mount := PlacementMount.for_corner(p_cell, p_corner, _service._active_entry)
	if not _service._occupancy_gate_or_create().can_apply_corner(p_cell, p_corner, _service._active_entry) \
		or not _service._register_world_record(node, _service._active_entry, mount, null, {
			&"corner_socket": ObjectPlacementGeometry3D.corner_key(p_cell, p_corner),
		}):
		node.free()
		return null
	_service._record_projection(node, _service._active_entry, mount)
	_service.object_placed.emit(p_cell, node, _service._active_entry)
	PlacementLogger.info("[ObjectPlacementService3D] mounted '%s' on corner %s of %s" % [
			_service._active_entry.display_name, str(p_corner), str(p_cell)])
	return node

