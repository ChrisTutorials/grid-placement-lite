## Parked per-session selection/preview slots for [ObjectPlacementService3D].
##
## Split-screen players share one 3D service: committed occupancy is one
## world, but each session keeps its own selected entry, ghost, yaw, mount,
## and replace-hidden node. The service holds the bound session's slot in its
## own fields; this store holds every other session's [Slot], keyed by session
## id, and owns their presentation cleanup. It never validates or commits.
##
## [ObjectPlacementService3D.capture_preview_slot] /
## [ObjectPlacementService3D.restore_preview_slot] return and accept
## [ObjectPlacementPreviewSlots3D.Slot], so a caller that temporarily borrows
## a session (a headless placement command) owes the full slot back — entry,
## ghost, tint, ring, cell, yaw, mount, and the drag-span pool — not just the
## selected entry.
class_name ObjectPlacementPreviewSlots3D
extends RefCounted

const _PreviewPool3D = preload("res://addons/grid_placement/systems/building/3d/object_placement_preview_pool_3d.gd")


## One session's parked selection and preview presentation. A fresh slot
## holds the service's empty defaults.
class Slot:
	extends RefCounted

	var entry: ScenePlacementEntry
	var ghost: Node3D
	var ghost_valid: bool = false
	var hidden_replaced: Node3D
	## Null restores a fresh tint/ring.
	var tint: ObjectPlacementGhostTint3D
	var ring: PlacementContactRing3D
	var cell: Vector3i = GridCellRaycaster3D.MISS
	var yaw: int = 0
	## [enum ObjectPlacementService3D.PreviewMount]; 0 is NONE.
	var mount: int = 0
	var edge: Vector3i = Vector3i.ZERO
	## Drag-span ghosts and their verdicts.
	var pool_ghosts: Array[Node3D] = []
	var pool_valids: Array[bool] = []
	var pool_cells: Array[Vector3i] = []

	## Drops the placed-preview state and keeps the selection (entry, yaw),
	## the ghost, and its presentation helpers.
	func clear_placement() -> void:
		hidden_replaced = null
		ghost_valid = false
		cell = GridCellRaycaster3D.MISS
		mount = 0
		edge = Vector3i.ZERO
		pool_ghosts.clear()
		pool_valids.clear()
		pool_cells.clear()


var bound_pool := _PreviewPool3D.new()
var _slots: Dictionary[StringName, Slot] = {}


## Snapshots [param p_service]'s bound-session preview state into a fresh
## [Slot].
##
## Lives here rather than on the service because this is the [Slot] type's
## own field contract: every field below is declared above, so the two cannot
## drift. [param p_service] is the owning
## [ObjectPlacementService3D] — the coupling is one-directional and explicit.
static func capture_from(p_service: ObjectPlacementService3D) -> Slot:
	var slot := Slot.new()
	slot.entry = p_service._active_entry
	slot.ghost = p_service._ghost if is_instance_valid(p_service._ghost) else null
	slot.ghost_valid = p_service._ghost_valid
	slot.hidden_replaced = p_service._preview_hidden_replaced \
		if is_instance_valid(p_service._preview_hidden_replaced) else null
	slot.tint = p_service._ghost_tint
	slot.ring = p_service._contact_ring
	slot.cell = p_service._preview_cell
	slot.yaw = p_service._preview_yaw_steps
	slot.mount = p_service._preview_mount
	slot.edge = p_service._preview_edge
	slot.pool_ghosts = p_service._preview_slots.bound_pool.ghosts.duplicate()
	slot.pool_valids = p_service._preview_slots.bound_pool.valids.duplicate()
	slot.pool_cells = p_service._preview_slots.bound_pool.cells.duplicate()
	return slot


## Writes [param p_slot] back onto [param p_service], replacing its bound
## preview state wholesale. A null slot is a no-op.
static func restore_into(p_service: ObjectPlacementService3D, p_slot: Slot) -> void:
	if p_slot == null:
		return
	p_service._active_entry = p_slot.entry
	p_service._ghost = p_slot.ghost if is_instance_valid(p_slot.ghost) else null
	p_service._ghost_valid = p_slot.ghost_valid and p_service._ghost != null
	p_service._preview_hidden_replaced = p_slot.hidden_replaced \
		if is_instance_valid(p_slot.hidden_replaced) else null
	p_service._ghost_tint = p_slot.tint if p_slot.tint != null else ObjectPlacementGhostTint3D.new()
	p_service._contact_ring = p_slot.ring if p_slot.ring != null else PlacementContactRing3D.new()
	p_service._preview_slots.bound_pool.restore(p_slot.pool_ghosts, p_slot.pool_valids, p_slot.pool_cells)
	var has_preview := p_service._ghost != null or p_service.is_span_preview_active()
	p_service._preview_cell = p_slot.cell if has_preview else GridCellRaycaster3D.MISS
	# A restored slot is the owner's own preview, not a cleared one: the tick
	# must be free to pose it at that cell again.
	p_service._preview_cleared_cell = GridCellRaycaster3D.MISS
	p_service._preview_yaw_steps = p_slot.yaw
	p_service._preview_mount = p_slot.mount if has_preview \
		else ObjectPlacementService3D.PreviewMount.NONE
	p_service._preview_edge = p_slot.edge if has_preview else Vector3i.ZERO


## Parks [param p_slot] for [param p_session_id].
func park(p_session_id: StringName, p_slot: Slot) -> void:
	_slots[p_session_id] = p_slot


## Removes and returns [param p_session_id]'s slot; a fresh slot on first use.
func take(p_session_id: StringName) -> Slot:
	var slot: Slot = _slots.get(p_session_id, Slot.new())
	_slots.erase(p_session_id)
	return slot


## Frees [param p_session_id]'s parked presentation and drops its slot.
func forget(p_session_id: StringName) -> void:
	if not _slots.has(p_session_id):
		return
	_free_presentation(_slots[p_session_id])
	_slots.erase(p_session_id)


## Hides [param p_session_id]'s parked ghost and ring and shows anything its
## replace preview hid. The parked entry and yaw are kept.
func hide_preview(p_session_id: StringName) -> void:
	if not _slots.has(p_session_id):
		return
	var slot := _slots[p_session_id]
	if is_instance_valid(slot.hidden_replaced):
		slot.hidden_replaced.visible = true
	if is_instance_valid(slot.ghost):
		slot.ghost.visible = false
	for preview_ghost in slot.pool_ghosts:
		if is_instance_valid(preview_ghost):
			preview_ghost.visible = false
	if slot.ring != null:
		slot.ring.hide()
	slot.clear_placement()


## Frees every parked ghost while keeping each session's entry and yaw, so a
## rebuilt level re-creates ghosts from each selection instead of stranding
## them.
func free_ghosts() -> void:
	for sid: StringName in _slots.keys():
		var slot := _slots[sid]
		_free_presentation(slot)
		var kept := Slot.new()
		kept.entry = slot.entry
		kept.yaw = slot.yaw
		_slots[sid] = kept


## Frees every parked slot and forgets every session.
func clear() -> void:
	for slot: Slot in _slots.values():
		_free_presentation(slot)
	_slots.clear()


## Frees a slot's ghost and contact ring, and shows again the placed node its
## replace preview hid.
static func _free_presentation(p_slot: Slot) -> void:
	if is_instance_valid(p_slot.hidden_replaced):
		p_slot.hidden_replaced.visible = true
	if p_slot.tint != null:
		p_slot.tint.untrack_ghost()
	if is_instance_valid(p_slot.ghost):
		p_slot.ghost.queue_free()
	for preview_ghost in p_slot.pool_ghosts:
		if is_instance_valid(preview_ghost):
			preview_ghost.queue_free()
	if p_slot.ring != null:
		p_slot.ring.dispose()
