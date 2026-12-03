## Factory for creating [PlacementServiceGroup] instances.
##
## Reads the host [GridPlacementBundle]'s [GridPlacementSettings] to determine
## which domain services to instantiate. Games opt out of domains by nulling the
## corresponding settings (e.g. [code]settings.manipulation = null[/code]).
##
## The factory selects 2D or 3D service variants based on
## [member GridPlacementSettings.dimensions].
##
## Usage:
## [codeblock]
## var group := PlacementServiceGroupFactory.create_from_bundle(host.grid_placement_bundle, session)
## host.configure(session, group)
## [/codeblock]
class_name PlacementServiceGroupFactory
extends RefCounted


## Creates a [PlacementServiceGroup] with services derived directly from
## a [GridPlacementBundle], independent of any specific session's
## config fields. The session is still required for runtime state
## (states, contexts, logger) and is bound to the group.
##
## [param p_bundle] The host bundle providing settings, actions, and templates.
## [param p_session] The session providing runtime state (states, contexts, logger).
## [returns] A fully configured [PlacementServiceGroup].
static func create_from_bundle(p_bundle: GridPlacementBundle, p_session: PlacementSession) -> PlacementServiceGroup:
	var group := PlacementServiceGroup.new()
	var settings: GridPlacementSettings = p_bundle.settings if p_bundle else null
	var dims := settings.dimensions if settings else Dimensions.DIMENSIONS_2D
	var is_3d: bool = dims == Dimensions.DIMENSIONS_3D

	# 6.0.0-211: every slot injected via the contract register_* surface.
	group.register_targeting(_create_targeting_service(is_3d))
	group.register_manipulation(_create_manipulation_service(is_3d))
	group.register_terrain(_create_terrain_service(is_3d))

	# 6.0.0-210: capability-gate brush. The factory refuses to attach a
	# brush whose supported_dimensions() does not cover the active
	# dimension. A 3D group therefore leaves brush_service null rather
	# than crashing in 2D-only BrushCoordinator.configure.
	if not is_3d and (settings == null or settings.building != null):
		var brush := BrushCoordinator.new()
		if (brush.supported_dimensions() & BrushServiceContract.DIMENSION_2D) != 0:
			group.register_brush(brush)
		else:
			PlacementLogger.warn("PlacementServiceGroupFactory: 2D brush has no DIMENSION_2D capability; skipping brush attach.")

	# Refund only when manipulation is wired.
	if group.manipulation_service != null:
		group.refund_service = RefundService.new()
	group.drag_service = DragService.new()

	# 2D object placement: created whenever building settings exist, so the
	# host can dispatch PLACE_SINGLE_OBJECT without a scene node.
	# The internal 3D path owns its separate ObjectPlacementService3D and must
	# never receive this Node2D preview/instantiation service.
	if not is_3d and (settings == null or settings.building != null):
		group.object_placement_service = ObjectPlacementService.new()

	# Hover highlight: 2D CanvasItem modulate only. 3D highlighting lives in
	# target_highlight_3d, so 3D groups leave this null.
	if not is_3d:
		group.target_highlighter = TargetHighlighterService.new()

	group.configure(p_session, settings, p_bundle.actions if p_bundle else null)
	return group


## Creates the terrain service variant for the given dimension mode.
static func _create_terrain_service(p_is_3d: bool) -> RefCounted:
	if p_is_3d:
		return TerrainPlacementService3D.new()
	return TerrainPlacementService2D.new()


## Creates the manipulation service variant for the given dimension mode.
static func _create_manipulation_service(p_is_3d: bool) -> RefCounted:
	if p_is_3d:
		return ManipulationService3D.new()
	return ManipulationService2D.new()


## Creates the grid targeting service variant for the given dimension mode.
static func _create_targeting_service(p_is_3d: bool) -> RefCounted:
	if p_is_3d:
		return GridTargetingService3D.new()
	return GridTargetingService.new()
