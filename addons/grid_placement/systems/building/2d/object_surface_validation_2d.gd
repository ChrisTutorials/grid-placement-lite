## Legality of stacking a 2D object onto another object's surface.
##
## The decision authority for the SURFACE mount, split from
## [ObjectSurfaceMountRegistry2D] (which only records who holds each slot) so a
## registry bookkeeping bug can never authorize a placement.
##
## Two rejections, mirroring how 3D TOP reports its failures:
## [codeblock]
## SURFACE_OCCUPIED — another object already holds that slot
## SURFACE_TOO_HIGH — the band sits above the host's declared top surface
## [/codeblock]
##
## Every failure names the cell and slot, because a stacking rejection without
## coordinates is unactionable: the player cannot tell WHICH surface was full.

class_name ObjectSurfaceValidation2D
extends RefCounted

enum Reason {
	NONE = 0,
	## No host entry offers a surface at the targeted cell.
	NO_HOST_SURFACE = 1,
	## The requested slot is already held by a committed object.
	SURFACE_OCCUPIED = 2,
	## The requested band is above the host's declared top surface.
	SURFACE_TOO_HIGH = 3,
	## The host node is gone or invalid, so its declared surface cannot be
	## trusted. Fails closed rather than inheriting an empty surface.
	HOST_UNAVAILABLE = 4,
}

## Player-facing message for a rejection reason. Single source of truth so the
## activity log and the service tag cannot drift apart.
const MSG_SURFACE_OCCUPIED: String = "That surface spot is already taken."
const MSG_NO_HOST_SURFACE: String = "Nothing here has a surface to stack on."
const MSG_HOST_UNAVAILABLE: String = "The thing you're stacking on is gone."


## Verdict for one candidate surface mount.
##
## [member host_entry] is the host's [ScenePlacementEntry] (needed for its
## declared surface size) and [member host_node] the committed node holding it.
class Verdict:
	extends RefCounted

	## One of [enum Reason]. NONE means the mount is legal.
	var reason: int = Reason.NONE
	## The committed host node, or null when the rejection is about the host.
	var host_node: Node2D = null
	## Human-readable reason with the offending cell and slot named.
	var message: String = ""

	func ok() -> bool:
		return reason == Reason.NONE


## True when [param p_entry] declares a stackable top surface.
static func offers_surface(p_entry: ScenePlacementEntry) -> bool:
	if p_entry == null:
		return false
	return PlacementMount2D.slot_count_for(p_entry.surface_size_2d_cells) > 0


## The number of slots [param p_host_entry]'s declared surface offers.
static func host_slot_count(p_host_entry: ScenePlacementEntry) -> int:
	if p_host_entry == null:
		return 0
	return PlacementMount2D.slot_count_for(p_host_entry.surface_size_2d_cells)


## The highest band a host of [param p_host_entry] can offer stacking on.
##
## Band 0 is the host's own top surface, and [member
## ScenePlacementEntry.surface_height_2d] adds one band per extra level it
## declares. A flat table (height 0) therefore offers band 0 ONLY, which is
## what "flat" has to mean: a 2x3 table is wide and deep, not tall, and its
## horizontal extent must never be mistaken for vertical capacity.
##
## Negative when the host offers no surface at all.
static func max_host_band(p_host_entry: ScenePlacementEntry) -> int:
	if not offers_surface(p_host_entry):
		return -1
	return maxi(0, p_host_entry.surface_height_2d)


## Validates [param p_mount] against the committed world.
##
## [param p_mount] the candidate mount (SURFACE only).
## [param p_registry] the slot index; its answer on slot occupancy is the only
## occupancy authority, so a slot held here is exactly a slot held in the world.
## [param p_host_lookup] resolves a cell to the committed node holding it, and
## that node's [ScenePlacementEntry]. This is a Callable rather than a direct
## registry read so the 2D service, the ordered drag sim, and tests can each
## supply the authority appropriate to their own world.
## [param p_exclude] node allowed to hold the slot already (the node being
## moved), or null.
##
## Fails closed: a null mount, a null registry, an unresolvable host, or a host
## that offers no surface are all rejections, never a permissive default.
static func can_place_on_surface(
	p_mount: PlacementMount2D,
	p_registry: ObjectSurfaceMountRegistry2D,
	p_host_lookup: Callable,
	p_exclude: Node = null,
) -> Verdict:
	var verdict := Verdict.new()
	if p_mount == null or p_mount.type != PlacementMount2D.Type.SURFACE:
		verdict.reason = Reason.NO_HOST_SURFACE
		verdict.message = MSG_NO_HOST_SURFACE
		return verdict
	if p_registry == null or not p_host_lookup.is_valid():
		verdict.reason = Reason.HOST_UNAVAILABLE
		verdict.message = MSG_HOST_UNAVAILABLE
		return verdict
	if p_mount.slot_index < 0 or p_mount.slot_index > PlacementMount2D.MAX_SLOT_INDEX:
		verdict.reason = Reason.SURFACE_OCCUPIED
		verdict.message = MSG_SURFACE_OCCUPIED
		return verdict

	var resolved: Variant = p_host_lookup.call(p_mount.host_cell)
	var host_node: Node2D = null
	var host_entry: ScenePlacementEntry = null
	if resolved is Dictionary:
		var pair := resolved as Dictionary
		host_node = pair.get("node", null) as Node2D
		host_entry = pair.get("entry", null) as ScenePlacementEntry
	elif resolved is Array and (resolved as Array).size() >= 2:
		var pair := resolved as Array
		host_node = pair[0] as Node2D
		host_entry = pair[1] as ScenePlacementEntry
	if host_node == null or not is_instance_valid(host_node):
		verdict.reason = Reason.HOST_UNAVAILABLE
		verdict.message = MSG_HOST_UNAVAILABLE
		return verdict
	verdict.host_node = host_node
	if not offers_surface(host_entry):
		verdict.reason = Reason.NO_HOST_SURFACE
		verdict.message = "%s at cell %s has no surface to stack on." % [
			str(host_entry.display_name) if host_entry != null else "That object",
			str(p_mount.host_cell),
		]
		return verdict

	# Band check: a host's own top surface is band 0, so the deepest band it
	# can host is max_host_band(). A taller stack means the object below ran
	# out of declared surface, not that the player aimed wrong.
	if p_mount.host_slot > max_host_band(host_entry):
		verdict.reason = Reason.SURFACE_TOO_HIGH
		verdict.message = "Slot band %d of cell %s is above the host's top surface (max band %d)." % [
			p_mount.host_slot, str(p_mount.host_cell), max_host_band(host_entry),
		]
		return verdict

	# Slot check within the band. The band width shrinks as the stack grows
	# only if a host narrows its surface; a uniform surface keeps every band the
	# same width, so slot_count is read from the host directly.
	if host_slot_count(host_entry) <= 0 or p_mount.slot_index >= host_slot_count(host_entry):
		verdict.reason = Reason.SURFACE_OCCUPIED
		verdict.message = "Slot %d of cell %s is outside the host's surface (%d slots)." % [
			p_mount.slot_index, str(p_mount.host_cell), host_slot_count(host_entry),
		]
		return verdict

	if p_registry.conflicts_with_other(p_mount, p_exclude):
		verdict.reason = Reason.SURFACE_OCCUPIED
		verdict.message = "Slot %d of cell %s (band %d) is already taken." % [
			p_mount.slot_index, str(p_mount.host_cell), p_mount.host_slot,
		]
		return verdict
	return verdict


## The first legal (band, slot) mount on [param p_host_entry]'s surface, or null
## when the whole surface is taken. Used by the placement preview so a player
## placing a stackable onto a full table gets a concrete "no" rather than an
## arbitrary slot choice.
static func first_free_mount(
	p_host_cell: Vector2i,
	p_host_entry: ScenePlacementEntry,
	p_registry: ObjectSurfaceMountRegistry2D,
) -> PlacementMount2D:
	if not offers_surface(p_host_entry):
		return null
	var band := PlacementMount2D.new()
	band.type = PlacementMount2D.Type.SURFACE
	band.host_cell = p_host_cell
	band.host_slot = 0
	band.entry = p_host_entry
	var top_band := max_host_band(p_host_entry)
	if top_band < 0:
		return null
	var width := host_slot_count(p_host_entry)
	for height in range(0, top_band + 1):
		band.host_slot = height
		var index := p_registry.first_free_slot(band, width) if p_registry != null else 0
		if index >= 0:
			var found := PlacementMount2D.for_surface(p_host_cell, height, index, p_host_entry)
			found.host_cell = p_host_cell
			return found
	return null
