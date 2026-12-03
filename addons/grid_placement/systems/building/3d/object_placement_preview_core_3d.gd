## Preview core for ObjectPlacementService3D: the CELL preview update, the shared
## head and tail every mount preview uses, replace-hide concealment, and preview
## clearing and yaw rotation.
##
## Extracted from ObjectPlacementService3D (which was over its line ceiling).
## The service still owns the state (the preview ghost, the preview cell and
## mount, the replaced-node pointer, the active entry, the validation cache) and
## keeps every public method as a one-line delegate, so no signature changes.
## Each service member the core reads or writes is reached as _service.<name>.
##
## No class_name by convention (same as the other 3D service collaborators):
## the service references it through a preload const.
extends RefCounted


var _service: ObjectPlacementService3D


func _init(p_service: ObjectPlacementService3D) -> void:
	_service = p_service


## Shared head of every update_preview_* mount: drops the replace-hide and
## seats a visible ghost on [param p_cell] as [param p_mount]. False (with
## the preview cleared) when there is no entry, service, cell, or ghost.
func begin(p_cell: Vector3i, p_mount: int) -> bool:
	set_hidden_replaced(null)
	_service._preview_slots.bound_pool.hide()
	if not _service.is_configured() or _service._active_entry == null \
			or p_cell == ObjectPlacementService3D.MISS:
		clear()
		return false
	_service._ensure_ghost()
	if _service._ghost == null:
		return false
	_service._preview_cell = p_cell
	_service._preview_mount = p_mount
	_service._preview_edge = Vector3i.ZERO
	# A posed preview ends any "draw nothing here" hold: the caller asked for
	# this pose, so the per-frame tick owns the cell again.
	_service._preview_cleared_cell = ObjectPlacementService3D.MISS
	_service._ghost.visible = true
	return true


## Shared tail of every update_preview_* mount: tints the ghost for
## [param p_valid] and emits [signal ObjectPlacementService3D.preview_validity_changed]
## on a flip.
func apply_validity(p_valid: bool) -> void:
	_service._ghost_tint.tint(
		_service._ghost, _service._settings.valid_color if p_valid else _service._settings.invalid_color,
		p_valid, _service._settings, _service._objects_parent, _service._contact_ring)
	_service._ghost.set_meta(&"gp3d_tinted", true)
	if p_valid != _service._ghost_valid:
		_service._ghost_valid = p_valid
		_service.preview_validity_changed.emit(p_valid)


## Moves the ghost onto CELL mount [param p_cell], validates it, and tints it.
## Returns true when a commit there would succeed.
func update_cell(p_cell: Vector3i) -> bool:
	if not begin(p_cell, ObjectPlacementService3D.PreviewMount.CELL):
		return false
	return pose_cell(p_cell)


## The host's per-frame hover tick: [method update_cell], except that a cell a
## consumer cleared stays clear instead of being re-posed every frame. The hold
## is per cursor cell, so moving to another cell drops it, and an explicit
## [method update_preview_cell] (or a mount preview) always poses the ghost.
## Returns true when a commit there would succeed.
func tick_cell(p_cell: Vector3i) -> bool:
	if p_cell != ObjectPlacementService3D.MISS \
			and p_cell == _service._preview_cleared_cell:
		return false
	return update_cell(p_cell)


## Poses and validates [param p_cell] after [method begin] seated the ghost.
func pose_cell(p_cell: Vector3i) -> bool:
	var validation := _service._cell_validation_result(p_cell, _service._active_entry)
	_service._ghost.global_transform = _service._resolved_cell_transform(p_cell, _service._active_entry, validation)
	var issues: Array[String] = validation.issues
	_service._emit_decision_diagnostic(p_cell, &"cell", issues)
	var valid: bool = validation.is_valid()
	apply_validity(valid)
	_service._emit_preview_diagnostic(p_cell, &"cell", valid, issues)
	return valid


## Points the replace-preview concealment at a new target (null clears):
## restores the previous target first, so at most one placed node is ever
## hidden and freed targets are never touched.
func set_hidden_replaced(p_node: Node3D) -> void:
	if _service._preview_hidden_replaced == p_node:
		return
	if _service._preview_hidden_replaced != null and is_instance_valid(_service._preview_hidden_replaced):
		_service._preview_hidden_replaced.visible = true
	_service._preview_hidden_replaced = null
	if p_node != null and is_instance_valid(p_node):
		p_node.visible = false
		_service._preview_hidden_replaced = p_node


## Hides the bound session's ghost and forgets its preview cell and mount. The
## selection and yaw are kept.
func clear() -> void:
	set_hidden_replaced(null)
	# Remember where the ghost was: the per-frame hover tick must not resurrect
	# a preview the consumer cleared (see tick_cell).
	_service._preview_cleared_cell = _service._preview_cell
	_service._preview_cell = ObjectPlacementService3D.MISS
	_service._preview_mount = ObjectPlacementService3D.PreviewMount.NONE
	_service._preview_edge = Vector3i.ZERO
	_service._invalidate_cell_validation_cache()
	if _service._ghost != null:
		_service._ghost.visible = false
	_service._preview_slots.bound_pool.hide()
	_service._ghost_valid = false
	_service._contact_ring.hide()


## Rotates a CELL preview by [param p_steps] quarter turns and re-validates it.
## EDGE, FACE, TOP, and CORNER previews take their orientation from the mount,
## so they ignore this and return the current yaw.
func rotate(p_steps: int) -> int:
	var mount := _service._preview_mount
	if mount == ObjectPlacementService3D.PreviewMount.EDGE \
			or mount == ObjectPlacementService3D.PreviewMount.FACE \
			or mount == ObjectPlacementService3D.PreviewMount.TOP \
			or mount == ObjectPlacementService3D.PreviewMount.CORNER:
		return _service._preview_yaw_steps
	_service._preview_yaw_steps = posmod(_service._preview_yaw_steps + p_steps, 4)
	_service._invalidate_cell_validation_cache()
	if _service._preview_cell != ObjectPlacementService3D.MISS:
		update_cell(_service._preview_cell)
	return _service._preview_yaw_steps
