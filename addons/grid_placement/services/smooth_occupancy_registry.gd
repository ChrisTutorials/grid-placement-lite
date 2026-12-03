## Shared node-keyed bookkeeping for the smooth occupancy registries.
##
## Owns the entry list, node identity lookups, freed-node pruning, snapshot and
## restore, and the projection rebuild from [member world_registry]. The
## dimension subclasses [SmoothOccupancyRegistry2D] and
## [SmoothOccupancyRegistry3D] own the geometry: entry records, world bounds,
## and the positive-area overlap test.
##
## Key design decisions:
## - Occupancy is registered only after a successful commit.
## - Failed placements create no registry record.
## - Move operations exclude the object being moved (update in place).
## - Demolish unregisters occupancy.
## - **Shared world**: all entries are checked regardless of session.
##   Split-screen players in the same world see each other's objects.
##   Separate registries are for separate placement worlds only.
@abstract
class_name SmoothOccupancyRegistry
extends RefCounted


## One occupied footprint, keyed by a weak reference to its placed node.
class Entry:
	extends RefCounted

	## Weak reference to the placed node. Entries whose node was freed are
	## pruned by [method SmoothOccupancyRegistry.clear_invalid_entries].
	var placed_node: WeakRef

	func _init(p_node: Node) -> void:
		placed_node = weakref(p_node)

	## Returns the placed node, or null once it has been freed.
	func get_placed_node() -> Node:
		return placed_node.get_ref() as Node

	## Returns true when [param p_node] is this entry's placed node.
	func is_node(p_node: Node) -> bool:
		var ref := get_placed_node()
		return ref != null and ref == p_node

	## A copy bound to [param p_node], or null when the node or the footprint
	## does not fit this entry's dimension.
	func copy_for(_p_node: Node) -> Entry:
		return null

	## Returns the projection fields for debugging.
	func to_record() -> Dictionary:
		return {}

	## Returns [method to_record] plus derived world bounds for debugging.
	func to_debug_record() -> Dictionary:
		return to_record()


## All entries currently tracked by this registry.
var _entries: Array[Entry] = []
## Shared committed-placement authority. [method rebuild_from_scene] reads only
## SMOOTH records it holds; save/load itself uses the restore coordinators.
var world_registry: PlacementWorldRegistry


## Returns true when [param p_node] has a live occupancy entry.
func has_node(p_node: Node) -> bool:
	return _find_entry(p_node) != null


## Unregisters the occupancy for [param p_node]. Called during demolish or
## when a smooth-placed object is removed from the scene.
func unregister(p_node: Node) -> bool:
	var entry := _find_entry(p_node)
	if entry == null:
		return false
	_entries.erase(entry)
	return true


## Removes entries whose placed nodes have been freed. Called automatically
## by the public query/register methods. Also available for manual cleanup
## (e.g., before save/load rebuild).
func clear_invalid_entries() -> void:
	_clear_invalid_entries()


## Clears all entries. Called on session reset or mode switch.
func clear_all() -> void:
	_entries.clear()


## Returns the number of tracked entries.
func size() -> int:
	_clear_invalid_entries()
	return _entries.size()


## Captures the projection without exposing the internal entry list to
## restore coordinators. The nodes remain live; only the entries are copied.
func snapshot_state() -> Array[Entry]:
	var result: Array[Entry] = []
	_clear_invalid_entries()
	for entry in _entries:
		result.append(entry.copy_for(entry.get_placed_node()))
	return result


## Replaces every entry with copies of [param p_snapshot]. All-or-nothing: a
## null or wrong-dimension entry, a freed node, or a duplicate node rejects
## the whole snapshot and leaves the current entries untouched.
func restore_state(p_snapshot: Array[Entry]) -> bool:
	var restored: Array[Entry] = []
	var seen_nodes: Dictionary[int, bool] = {}
	for source in p_snapshot:
		var node := source.get_placed_node() if source != null else null
		if not is_instance_valid(node) or seen_nodes.has(node.get_instance_id()):
			return false
		var entry := source.copy_for(node)
		if entry == null or not _accepts(entry):
			return false
		seen_nodes[node.get_instance_id()] = true
		restored.append(entry)
	_entries = restored
	return true


## Rebuilds only the SMOOTH projection for roots already committed to
## [member world_registry]. Save/load and scene restoration must use the
## restore coordinators, which create the world records first; a scene scan
## cannot infer GRID versus SMOOTH from a [SceneEntryInstance] alone.
##
## Fails closed: a missing authority leaves the registry empty, and one
## malformed projection clears every entry rather than projecting a partial
## world.
func rebuild_from_scene(p_parent: Node) -> void:
	clear_all()
	if not is_instance_valid(p_parent) or world_registry == null:
		return
	var snapshot: Array[Entry] = []
	for child in p_parent.get_children():
		if child.is_queued_for_deletion():
			continue
		var record := world_registry.get_record_for_root(child)
		if record == null or record.dimension != _dimension() \
			or record.coordinate_mode != PlacementWorldRecord.CoordinateMode.SMOOTH:
			continue
		var projection: Variant = record.projections.get_projection(&"smooth_occupancy")
		if not projection is Entry:
			return
		var entry := (projection as Entry).copy_for(child)
		if entry == null:
			return
		snapshot.append(entry)
	restore_state(snapshot)


## Returns a debug representation of all tracked entries.
func debug_entries() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	_clear_invalid_entries()
	for entry in _entries:
		var node := entry.get_placed_node()
		var record := {"node": str(node) if node else "<freed>"}
		record.merge(entry.to_debug_record())
		result.append(record)
	return result


## Dimension of the [PlacementWorldRecord]s this registry projects.
@abstract func _dimension() -> PlacementWorldRecord.Dimension


## True when [param p_entry] is this registry's entry type.
@abstract func _accepts(p_entry: Entry) -> bool


func _find_entry(p_node: Node) -> Entry:
	_clear_invalid_entries()
	for entry in _entries:
		if entry.is_node(p_node):
			return entry
	return null


func _clear_invalid_entries() -> void:
	var i := 0
	while i < _entries.size():
		if _entries[i].get_placed_node() == null:
			_entries.remove_at(i)
		else:
			i += 1
