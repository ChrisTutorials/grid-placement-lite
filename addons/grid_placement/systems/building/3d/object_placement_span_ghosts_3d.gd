## Pooled drag-span ghost pass for [ObjectPlacementService3D].
##
## One pooled ghost per candidate of a CELL or EDGE drag span, tinted from the
## verdicts the release follows, plus the shared machinery both span paths need:
## pool preparation, the per-ghost pose/tint/track step, and the tail that
## hides the surplus ghosts and publishes the span's validity.
##
## This lives outside the service because it is presentation over an already
## resolved candidate set, never authority: the service still owns validation,
## the ghost, the tint, the contact ring, and the preview cell/mount it writes.
## The service's [method ObjectPlacementService3D.update_preview_cell_span],
## [method ObjectPlacementService3D.resolve_cell_span] and
## [method ObjectPlacementService3D._update_preview_edge_span] delegate here.
##
## Before this pass existed, a CELL LINE/RECTANGLE drag left only the single
## cursor ghost in place, so the preview showed one object where the release
## stamped a whole run. CELL and EDGE now share one implementation, so neither
## path can drift back into previewing less than it commits.
class_name ObjectPlacementSpanGhosts3D
extends RefCounted


## Ghosts a CELL span: one pooled ghost per candidate cell, tinted from
## [param p_valids] — the caller's ordered verdicts, in commit order.
##
## [param p_validations] carries the same cells' evidence from
## [method ObjectPlacementService3D.resolve_cell_span]; omitted, each cell is
## validated here instead. Returns the verdicts actually applied; empty when
## there is nothing to preview (the preview is cleared in that case).
static func preview_cell_span(
	p_service: ObjectPlacementService3D,
	p_cells: Array[Vector3i],
	p_valids: Array[bool],
	p_validations: Array[PlacementValidation3D.Result] = [],
) -> Array[bool]:
	if not _begin(p_service, p_cells, ObjectPlacementService3D.PreviewMount.CELL):
		return []
	var entry := p_service._active_entry
	var valids: Array[bool] = []
	var all_valid := true
	for i: int in range(p_cells.size()):
		var cell := p_cells[i]
		var valid := bool(p_valids[i]) if i < p_valids.size() else false
		var validation := p_validations[i] if i < p_validations.size() \
			else p_service._cell_validation_result(cell, entry)
		var ghost := p_service._preview_slots.bound_pool.ghosts[i]
		ghost.global_transform = p_service._resolved_cell_transform(cell, entry, validation)
		_tint_and_track(p_service, i, valid)
		valids.append(valid)
		all_valid = all_valid and valid
	return _finish(p_service, p_cells.size(), valids, all_valid)


## Ghosts an EDGE span: one pooled ghost per authored mount, posed and
## validated by the service exactly as the release will place it. Returns the
## verdicts actually applied; empty clears the preview.
static func preview_edge_span(
	p_service: ObjectPlacementService3D,
	p_cells: Array[Vector3i],
	p_edges: Array[Vector3i],
) -> Array[bool]:
	if not _begin(p_service, p_cells, ObjectPlacementService3D.PreviewMount.EDGE):
		return []
	var entry := p_service._active_entry
	var valids: Array[bool] = []
	var all_valid := true
	for i: int in range(p_cells.size()):
		var cell := p_cells[i]
		var edge := p_edges[i] if i < p_edges.size() else Vector3i(0, 0, 1)
		var ghost := p_service._preview_slots.bound_pool.ghosts[i]
		var posed := p_service._pose_edge_node(ghost, cell, edge)
		var issues: Array[String] = []
		if posed:
			issues = p_service.validate_edge(cell, edge, entry)
		var valid := posed and issues.is_empty()
		_tint_and_track(p_service, i, valid)
		valids.append(valid)
		all_valid = all_valid and valid
	return _finish(p_service, p_cells.size(), valids, all_valid)


## Validates every candidate cell of a CELL span once, in commit order, and
## returns the per-cell evidence parallel to [param p_cells].
##
## A drag span has several consumers per frame — the ghost pass, the indicator
## band, and the release's commit — and each needs the cell's full
## [PlacementValidation3D.Result], not only its issue strings, because the
## ghost transform reads the support anchor and seam shift out of it. Resolving
## the span once and passing the results down keeps a 64-cell LINE at 64
## validations instead of one full pass per consumer, and guarantees every
## consumer describes the same candidate set from the same evidence.
static func resolve_cell_span(
	p_service: ObjectPlacementService3D,
	p_cells: Array[Vector3i],
) -> Array[PlacementValidation3D.Result]:
	var results: Array[PlacementValidation3D.Result] = []
	var entry := p_service._active_entry
	if entry == null:
		return results
	for cell: Vector3i in p_cells:
		results.append(p_service._cell_validation_result(cell, entry))
	return results


## Shared head of both span passes: clears the preview and returns false when
## there is no entry, no configured service, or no candidate; otherwise drops
## the replace-hide, sizes the pool, and records the span's preview cell and
## mount. The pool ghosts replace the single cursor ghost for the whole span.
static func _begin(
	p_service: ObjectPlacementService3D,
	p_cells: Array[Vector3i],
	p_mount: int,
) -> bool:
	if not p_service.is_configured() or p_service._active_entry == null or p_cells.is_empty():
		p_service.clear_preview()
		return false
	p_service._set_preview_hidden_replaced(null)
	if not p_service._preview_slots.bound_pool.prepare(
		p_cells.size(), p_service._active_entry, p_service._objects_parent):
		p_service.clear_preview()
		return false
	p_service._preview_cell = p_cells[0]
	p_service._preview_mount = p_mount
	p_service._preview_edge = Vector3i.ZERO
	p_service._preview_slots.bound_pool.cells = p_cells.duplicate()
	if p_service._ghost != null:
		p_service._ghost.visible = false
	return true


## Shows span ghost [param p_index], tints it from [param p_valid], and records
## the verdict the commit follows.
static func _tint_and_track(
	p_service: ObjectPlacementService3D,
	p_index: int,
	p_valid: bool,
) -> void:
	var ghost := p_service._preview_slots.bound_pool.ghosts[p_index]
	ghost.visible = true
	p_service._ghost_tint.tint(
		ghost,
		p_service._settings.valid_color if p_valid else p_service._settings.invalid_color,
		p_valid, p_service._settings, p_service._objects_parent, p_service._contact_ring)
	ghost.set_meta(&"gp3d_tinted", true)
	p_service._preview_slots.bound_pool.valids[p_index] = p_valid


## Shared tail: hides the pool's surplus ghosts and emits the span's validity
## on a flip, exactly as the single-ghost preview does.
static func _finish(
	p_service: ObjectPlacementService3D,
	p_count: int,
	p_valids: Array[bool],
	p_all_valid: bool,
) -> Array[bool]:
	p_service._preview_slots.bound_pool.hide_from(p_count)
	if p_service._ghost_valid != p_all_valid:
		p_service._ghost_valid = p_all_valid
		p_service.preview_validity_changed.emit(p_all_valid)
	return p_valids
