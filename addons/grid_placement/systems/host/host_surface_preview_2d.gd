## Host 2D surface-preview collaborator: the shared stacking-socket index and
## the per-frame seat that keeps the live 2D ghost on the socket under the
## cursor.
##
## Extracted from GridPlacementHost to keep the host under its architecture
## ceiling. Owns no scene state: session, mode and service reads go through the
## host reference (same seam as [HostMoveCarryPolicy]).
extends RefCounted

var _host: GridPlacementHost

## Host-owned 2D stacking-socket index. Shared rather than per-session because
## a surface is a property of the committed world, not of a session: two
## split-screen sessions looking at the same table must see the same taken
## slots, or one session hands out a socket the other already filled.
var _registry: ObjectSurfaceMountRegistry2D


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## The shared index, created on first use. Handed to every per-session
## [ObjectPlacementService] and to [PlacementWorldRestoreCoordinator2D] so the
## live path and a save/load read one ledger.
func registry() -> ObjectSurfaceMountRegistry2D:
	if _registry == null:
		_registry = ObjectSurfaceMountRegistry2D.new()
	return _registry


## Points [param p_service] at the shared ledger. Called whenever the host
## hands a session its object-placement service.
func bind_to_service(p_service: ObjectPlacementService) -> void:
	if p_service != null:
		p_service.set_surface_registry(registry())


## Seats the 2D live preview on the SURFACE socket under the cursor, once per
## physics frame.
##
## The preview is parented under the positioner, so it inherits the cursor's
## motion; resolving the socket only at commit left the ghost on the floor cell
## and made it jump onto the host at confirm — a legal-looking preview for an
## object that lands somewhere else. Re-seating every frame is what makes the
## ghost track the socket. 3D's equivalent lives on the fill span
## ([code]ObjectFillSpan3D.preview_edges[/code]), which is per-dispatch.
##
## GRID only: a SMOOTH ghost belongs to the smooth service and has no cell to
## resolve a surface against.
func tick_preview() -> void:
	var session := _host.get_session()
	if session == null or _host._is_3d_session(session):
		return
	if session.placement_coordinate_mode != PlacementEnums.PlacementCoordinateMode.GRID:
		return
	var scene_entry := session.selected_entry
	if scene_entry == null or not scene_entry.stacks_on_surface:
		return
	if not _host._session_mode_is_placement(session):
		return
	var service := _host.get_object_placement_service()
	if service == null or service.get_preview() == null:
		return
	service.update_surface_preview()
