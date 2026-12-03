## Runtime service composition derived from [GridPlacementSettings].
##
## Holds nullable domain services — the factory reads the game's settings
## to decide which services to instantiate. A terrain-only game omits
## [member manipulation_service]; a platformer omits [member terrain_service].
##
## The group is [RefCounted] (not a [Resource]) because service composition
## is a runtime decision derived from existing settings, not editor-authored
## data. The settings already express domain decisions (e.g.
## [code]settings.manipulation == null[/code] means no manipulation).
##
## Lifecycle:
## [codeblock]
## var group := PlacementServiceGroupFactory.create_from_bundle(session.grid_placement_bundle, session)
## host.configure(session, group)
## # ... runtime ...
## group.dispose()
## [/codeblock]
class_name PlacementServiceGroup
extends RefCounted

# -- Domain services (nullable — partial groups are valid) ------------

## 6.0.0-211: terrain slot typed by capability contract.
## Concrete instance is 2D or 3D depending on factory injection.
var terrain_service: TerrainServiceContract

## 6.0.0-211: manipulation slot typed by capability contract.
var manipulation_service: ManipulationServiceContract

## 6.0.0-211: targeting slot typed by capability contract.
var grid_targeting_service: TargetingServiceContract

## 6.0.0-210/211: brush slot typed by capability contract. Factory
## refuses to attach a brush whose supported_dimensions() does not
## include the active dimension; 3D groups simply leave this null.
var brush_service: BrushServiceContract

## Typed 2D view of [member brush_service]: the host's 2D brush paths need
## [BrushCoordinator]-only methods. Null when no service is set or the
## service is a 3D-only implementation.
var brush_coordinator: BrushCoordinator:
	get:
		return brush_service as BrushCoordinator if brush_service != null else null

## Scene-free refund service. Null when manipulation not configured.
var refund_service: RefundService

## Scene-free drag service. Always available (zero cost when unused).
var drag_service: DragService

## Scene-free object placement service. Owns the build/place flow without
## requiring a scene node — wraps [PlacementBuildOrchestrator] directly.
## Created when
## [GridPlacementSettings.building] is non-null for a 2D group. The internal
## 3D path uses its separate [ObjectPlacementService3D].
var object_placement_service: ObjectPlacementService

## Scene-free hover highlighter. Tints the hovered target by mode and
## Manipulatable state (movable/demolishable/info colors). Created for 2D
## groups only: it modulates CanvasItems, so the 3D path (which owns its
## separate target_highlight_3d) leaves this null.
var target_highlighter: TargetHighlighterService

## Session-owned object placement services. The compatibility field above
## remains the service configured for [member session]; secondary sessions get
## independent helpers so object previews/builds cannot cross an activation
## boundary through [method swap_active_states].
var _object_placement_services_by_session: Dictionary = {}
var _object_building_settings: PlacementSettings

# --- 6.0.0-211 register_* injector surface -------------------------

## Factory hook: inject the concrete terrain implementation.
func register_terrain(p_contract: TerrainServiceContract) -> void:
	terrain_service = p_contract

## Factory hook: inject the concrete manipulation implementation.
func register_manipulation(p_contract: ManipulationServiceContract) -> void:
	manipulation_service = p_contract

## Factory hook: inject the concrete grid-targeting implementation.
func register_targeting(p_contract: TargetingServiceContract) -> void:
	grid_targeting_service = p_contract

## Factory hook: inject the concrete brush service implementation.
## Factory MUST verify brush_service.supported_dimensions() covers the
## desired dimension before calling this.
func register_brush(p_contract: BrushServiceContract) -> void:
	brush_service = p_contract


## Returns the object-placement capability owned by [param p_session]. The
## configured service is retained as the compatibility path for the primary
## session; secondary sessions receive a service of the same concrete script
## type with their own state and cached helpers.
func get_object_placement_service_for_session(p_session: PlacementSession) -> ObjectPlacementService:
	if p_session == null or object_placement_service == null:
		return null
	if _object_placement_services_by_session.has(p_session):
		return _object_placement_services_by_session[p_session]
	var service: ObjectPlacementService = object_placement_service
	if p_session != session:
		var service_script: Script = object_placement_service.get_script()
		if service_script != null:
			var created: Object = service_script.new()
			if created is ObjectPlacementService:
				service = created as ObjectPlacementService
		if service == object_placement_service:
			service = ObjectPlacementService.new()
		var settings := p_session.get_settings()
		var building_settings: PlacementSettings = settings.building if settings else _object_building_settings
		service.configure(p_session.get_states(), building_settings, p_session.get_contexts().indicator)
	_object_placement_services_by_session[p_session] = service
	return service

# -- Source session (for re-wiring on multi-session dispatch) ---------

## The session this group was configured from.
var session: PlacementSession

# -- Lifecycle -------------------------------------------------------

## Wires all non-null services to the given session's states.
## [param p_session] The session providing runtime state (states, contexts, logger).
## [param p_settings] Optional settings override; when null, reads from [p_session.get_settings()].
## [param p_actions] Optional actions override; when null, reads from [p_session.get_actions()].
func configure(p_session: PlacementSession, p_settings: GridPlacementSettings = null, p_actions: PlacementActions = null) -> void:
	session = p_session
	if p_session == null:
		return
	var states := p_session.get_states()
	if states == null:
		return

	var settings: GridPlacementSettings = p_settings if p_settings != null else p_session.get_settings()
	var actions: PlacementActions = p_actions if p_actions != null else p_session.get_actions()
	_object_building_settings = settings.building if settings else null
	# Terrain (contract dispatch)
	if terrain_service != null:
		terrain_service.configure(states, settings.building if settings else null)
		terrain_service.set_catalog(p_session.catalog)

	# Brush (depends on terrain service)
	if brush_service != null and terrain_service != null:
		brush_service.configure(states, terrain_service)

	# Targeting (contract dispatch)
	if grid_targeting_service != null and settings:
		var targeting_settings: GridTargetingSettings = settings.targeting
		var mode_state: ModeState = states.mode
		# Dimension gating: the factory wires the right adapter; here we
		# only invoke the matching signature on the contract. 6.0.0-211.
		if settings.dimensions == Dimensions.DIMENSIONS_3D:
			grid_targeting_service.configure_for_3d(
				states.targeting,
				targeting_settings,
				mode_state,
			)
		else:
			var path_manager := PlacementAStarPathManager.new(targeting_settings)
			grid_targeting_service.configure_for_2d(
				states.targeting,
				targeting_settings,
				mode_state,
				path_manager,
			)

	# Manipulation and object placement share the session's own actions and
	# indicator context. No stand-ins: a detached IndicatorContext would
	# collect indicators no manager ever shows, so a missing one must fail
	# where it is used instead.
	var indicator_ctx: IndicatorContext = p_session.get_contexts().indicator
	if manipulation_service != null:
		var manip_settings: ManipulationSettings = settings.manipulation if settings else null
		manipulation_service.configure(
			states,
			manip_settings,
			actions,
			indicator_ctx,
			null,
			settings.building if settings else null,
		)

	# Refund
	if refund_service != null and states:
		refund_service.configure(
			states.manipulation,
			states.targeting,
			null,  # locator (set by demo/injector code if needed)
			null,  # container_override (set by test code)
		)
		refund_service.register()

	# Object placement (host-path build/place — no scene node needed).
	if object_placement_service != null:
		object_placement_service.configure(
			states,
			settings.building if settings else null,
			indicator_ctx,
		)
		_object_placement_services_by_session[p_session] = object_placement_service

	# Hover highlight (2D CanvasItem modulate; 3D leaves this null).
	if target_highlighter != null:
		target_highlighter.resolve_placement_dependencies(p_session)

	# Drag: NOT wired here. The host provides callbacks. See GridPlacementHost.configure().


## Swaps active states for multi-session dispatch.
## Called by the host before each [code]_unhandled_input[/code] when
## the device-resolved session differs from the previously active one.
##
## Brush / terrain / manipulation are pure state swaps and can be rebound here.
## Drag is intentionally excluded: its session contract also includes host-owned
## callbacks and actions, so GridPlacementHost._rebind_drag_service() owns that
## complete rebind exactly once per session activation.
func swap_active_states(p_states: PlacementStates) -> void:
	# 6.0.0-211: contract dispatch. The group only sees the contract
	# surface; 3D-mode services answer set_states() via their own overload.
	if brush_service != null:
		brush_service.set_states(p_states)
	if terrain_service != null and p_states:
		terrain_service.set_states(p_states)
	if manipulation_service != null and p_states:
		manipulation_service.set_states(p_states)


## Releases all retained state references.
func dispose() -> void:
	if refund_service != null:
		refund_service.dispose()
	var default_object_service := object_placement_service
	for service: ObjectPlacementService in _object_placement_services_by_session.values():
		if service != null and service != default_object_service:
			service.dispose()
	_object_placement_services_by_session.clear()
	if default_object_service != null:
		default_object_service.dispose()
	terrain_service = null
	manipulation_service = null
	grid_targeting_service = null
	brush_service = null
	refund_service = null
	drag_service = null
	object_placement_service = null
	target_highlighter = null
	_object_building_settings = null
	session = null


## Removes and disposes the per-session object placement service for a
## session being unregistered. Prevents unbounded dictionary growth when
## sessions are created and destroyed dynamically (e.g. split-screen).
func remove_session(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	var service: ObjectPlacementService = _object_placement_services_by_session.get(p_session)
	if service != null and service != object_placement_service:
		service.dispose()
	_object_placement_services_by_session.erase(p_session)


## Aggregates runtime issues from all non-null services.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if terrain_service == null and manipulation_service == null:
		issues.append("PlacementServiceGroup: no domain services configured (terrain and manipulation both null)")
	if grid_targeting_service == null:
		issues.append("PlacementServiceGroup: grid targeting service is not configured")
	else:
		# 6.0.0-211: contract surface; both 2D and 3D adapters expose it.
		issues.append_array(grid_targeting_service.get_runtime_issues())
	if brush_service != null:
		# 6.0.0-211: brush diagnostic lives on the contract surface.
		issues.append_array(brush_service.get_runtime_issues())
	if refund_service != null:
		issues.append_array(refund_service.get_runtime_issues())
	if drag_service != null:
		issues.append_array(drag_service.get_runtime_issues())
	if object_placement_service != null:
		issues.append_array(object_placement_service.get_runtime_issues())
	if target_highlighter != null:
		issues.append_array(target_highlighter.get_runtime_issues())
	return issues
