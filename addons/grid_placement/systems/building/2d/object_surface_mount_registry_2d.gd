## Local GRID surface projection of the 2D committed world: which node holds
## each (host_cell, host_slot, slot_index) stacking socket, and the mount each
## node was placed on.
##
## The [PlacementWorldRegistry] stays the shared authority for WHETHER a
## placement is legal; this registry is the per-socket index of WHICH node
## holds each slot, so validation can answer "is slot 2 of this table's surface
## taken?" in O(1) instead of scanning committed records.
##
## This is the 2D sibling of [ObjectMountRegistry3D], and it carries the same
## relationship the 3D one applies between [code]tops[/code] and
## [code]edges[/code]: the host keeps its own cell occupancy while the stacked
## object lives in a separate slot table, so the two coexist instead of
## fighting over one key.
##
## [b]Authority[/b]: nothing here decides legality. Callers validate through
## [method ObjectSurfaceValidation2D.can_place_on_surface] first; this registry
## only records and answers "who is there". That split is what keeps a registry
## bug from silently authorizing a placement.

class_name ObjectSurfaceMountRegistry2D
extends RefCounted

## Slot key ([method PlacementMount2D.slot_key]) -> the node mounted there.
var slots: Dictionary = {}
## Node -> the [PlacementMount2D] it was placed on.
var placement_records: Dictionary = {}
## Band key ([method PlacementMount2D.band_key]) -> slot keys already taken in
## that height band. Lets the first-free-slot search skip occupied slots without
## walking every host.
var band_slots: Dictionary = {}
## Incremented by every mutation, so cached validation can tell the state
## changed without re-querying.
var revision: int = 0


## The [PlacementMount2D] [param p_node] was placed on, or null.
func mount_of(p_node: Node) -> PlacementMount2D:
	return placement_records.get(p_node, null) as PlacementMount2D


## The node holding [param p_mount]'s exact slot, or null when it is free.
##
## Reads CELL mounts too. A surface host occupies its cell under the CELL key,
## and the same lookup that finds stacked objects is what finds the host, so a
## CELL-only lookup returning null here would make every host undiscoverable.
func node_at(p_mount: PlacementMount2D) -> Node2D:
	if p_mount == null:
		return null
	return slots.get(p_mount.slot_key(), null) as Node2D


## Records [param p_node] of [param p_entry] on [param p_mount]. A node that
## already holds a different slot releases that slot first, so re-registering a
## moved node cannot leave a ghost holding the old key.
##
## A CELL mount is accepted and recorded under the CELL key rather than
## rejected: a surface HOST must be able to register the cell it occupies,
## and keeping that record is what makes the host discoverable through
## [method node_at] by the same lookup surface stacking uses.
##
## [b]Out-of-range indices are REFUSED, not stored[/b]. [method
## PlacementMount2D.for_surface] and [method PlacementMount2D.from_dict] clamp,
## but a caller can hand this a mount it built field-by-field, and storing that
## unvetted key would alias a legal mount's slot — the eviction this class
## exists to prevent. Refusing leaves the slot table trustworthy; the caller
## rebuilds the mount through the clamping constructor and retries.
func register_surface_node(
	p_node: Node2D,
	p_entry: ScenePlacementEntry,
	p_mount: PlacementMount2D,
) -> bool:
	if p_node == null or p_mount == null:
		return false
	if not _indices_in_range(p_mount):
		return false
	release(p_node)
	var key := p_mount.slot_key()
	slots[key] = p_node
	placement_records[p_node] = p_mount
	var band := p_mount.band_key()
	if not band_slots.has(band):
		band_slots[band] = []
	var taken: Array = band_slots[band]
	if not taken.has(key):
		taken.append(key)
	revision += 1
	return true


## Drops every slot and record [param p_node] holds. Safe to call on an
## untracked node.
func release(p_node: Node) -> void:
	var mount := placement_records.get(p_node, null) as PlacementMount2D
	if mount == null:
		return
	var key := mount.slot_key()
	if slots.get(key, null) == p_node:
		slots.erase(key)
	var band := mount.band_key()
	if band_slots.has(band):
		var taken: Array = band_slots[band]
		taken.erase(key)
		if taken.is_empty():
			band_slots.erase(band)
		else:
			band_slots[band] = taken
	placement_records.erase(p_node)
	revision += 1


## True when [param p_mount]'s exact slot is already held.
func is_slot_occupied(p_mount: PlacementMount2D) -> bool:
	return node_at(p_mount) != null


## True when [param p_mount]'s exact slot is held by something OTHER than
## [param p_candidate]. A slot held by the candidate itself is free for the
## purpose of revalidating that candidate — that is what lets a book be dragged
## across its own table without conflicting with itself.
##
## Note the polarity: this is the CONFLICT predicate. A free slot and a
## self-held slot both mean "no conflict", so both must answer false here.
## Returning true for a self-held slot would reject every valid move, and
## returning true for a free slot would permit double-booking one slot.
func conflicts_with_other(p_mount: PlacementMount2D, p_candidate: Node) -> bool:
	var holder := node_at(p_mount)
	if holder == null:
		return false
	return holder != p_candidate


## Lowest slot index in [param p_band] that nothing holds, scanning
## [param p_band_size] slots. Returns -1 when the band is full. O(claimed) via
## the band ledger rather than O(band_size) over the slot table.
func first_free_slot(p_band: PlacementMount2D, p_band_size: int) -> int:
	if p_band == null or p_band_size <= 0:
		return -1
	var taken: Array = band_slots.get(p_band.band_key(), [])
	for index in range(p_band_size):
		var probe := PlacementMount2D.new()
		probe.type = PlacementMount2D.Type.SURFACE
		probe.host_cell = p_band.host_cell
		probe.host_slot = p_band.host_slot
		probe.slot_index = index
		# Check the slot table, not the ledger: the ledger only carries SURFACE
		# keys, so relying on it alone would miss a slot held under another
		# mount type and hand the same space out twice.
		if not slots.has(probe.slot_key()) and not taken.has(probe.slot_key()):
			return index
	return -1


## Every node mounted on a surface, in registration order. Used by demolish and
## by host removal to find what a departing host takes with it.
func surface_nodes() -> Array[Node2D]:
	var nodes: Array[Node2D] = []
	for node: Variant in placement_records.keys():
		if node is Node2D:
			nodes.append(node as Node2D)
	return nodes


## Everything [param p_node] holds, for a transactional restore.
func capture(p_node: Node) -> PlacementMount2D:
	return mount_of(p_node)


## Puts back what [method capture] recorded. A slot taken in the meantime by
## another node is NOT stolen: the restore reports false so the caller can roll
## back rather than evict committed state.
func restore(p_node: Node2D, p_mount: PlacementMount2D) -> bool:
	if p_mount == null:
		release(p_node)
		return true
	var holder := node_at(p_mount)
	if holder != null and holder != p_node:
		return false
	return register_surface_node(p_node, p_mount.entry, p_mount)


## Drops every slot and record. Used by a scene reset.
func clear() -> void:
	slots.clear()
	placement_records.clear()
	band_slots.clear()
	revision += 1


## True when both occupancy indices sit inside the legal range, so this mount's
## key cannot alias a DIFFERENT in-range mount's key. A CELL mount carries
## neither index and is always in range; an unknown type is refused rather than
## stored, because its name would land in the key space unchecked.
func _indices_in_range(p_mount: PlacementMount2D) -> bool:
	if p_mount.type == PlacementMount2D.Type.CELL:
		return true
	if p_mount.type != PlacementMount2D.Type.SURFACE:
		return false
	return p_mount.host_slot >= 0 \
		and p_mount.host_slot <= PlacementMount2D.MAX_SLOT_INDEX \
		and p_mount.slot_index >= 0 \
		and p_mount.slot_index <= PlacementMount2D.MAX_SLOT_INDEX
