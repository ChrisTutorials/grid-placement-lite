## Runs Grid Placement: handles input, switches modes, and does the placing,
## moving, and demolishing.
##
## Add one to your scene and assign [member grid_placement_bundle]. Each
## player has a [PlacementSession]; for split-screen, register one session
## per player with the same host.
class_name GridPlacementHost
extends Node

## Grid Placement configuration for the whole game.
@export var grid_placement_bundle: GridPlacementBundle

## Optional session this host configures itself from at [method _ready]. Assign
## it to skip the controller-side bootstrap; leave it empty when a controller
## owns session lifetime (split-screen, save/load, runtime-created sessions).
@export var session: PlacementSession

## When [code]true[/code], [method _ready] composes the services from
## [member session] and binds the scene's consumers. Off by default: a
## controller that configures the host itself must not compose services twice.
@export var auto_configure: bool = false

## When true (default), the host creates the 3D placement feedback nodes
## (indicator manager, target highlight, indicator layer) itself in 3D
## mode. Set false to instance them manually for custom wiring.
@export var auto_create_3d_feedback: bool = true

## When true (default), the host creates the 2D placement feedback node
## (indicator manager) itself in 2D mode. Set false to instance it manually.
@export var auto_create_2d_feedback: bool = true

## Settings for the 3D object service that [member auto_configure] builds.
## Null falls back to the defaults. A service bound by the scene wins over it.
@export var object_placement_settings_3d: ObjectPlacementSettings3D

## Resolves InputEvents into [enum PlacementInputHandler.InputIntent] values.
var _input_handler: PlacementInputHandler

## Placement mode state machine.
var _place_machine: PlaceModeMachine

## Settings-driven service group holding the domain services this game needs.
var _group: PlacementServiceGroup

var _disposed: bool = false

## The session this host is bound to, set by [method configure]. When the
## registry has entries, this is only the single-controller fallback.
var _session: PlacementSession

## Session being dispatched, set before [method _match_dispatch].
## Internal helpers read it so they use the device-resolved session.
var _active_session: PlacementSession
## Backing field for the latest dispatch result. Internal resets assign this
## directly so a no-dispatch reset never emits a terminal lifecycle on the bus
## (contract: one dispatch produces at most one terminal emission).
var _last_dispatch_result_value: HostDispatchResult = null
## The original input/pick/preview captured before a dispatch, joined with the
## result once it exists (#1841). Cleared after every published attempt.
var _attempt_origin: Dictionary = {}
## The last correlated attempt: input -> pick -> preview -> commit/removal.
var _last_attempt_trace: Dictionary = {}
## The last preview seat published to the session, kept because a press can
## hide the ghost before the attempt records what the player was looking at.
var _last_preview_seat: Dictionary = {}
var _last_dispatch_result: HostDispatchResult:
	get:
		return _last_dispatch_result_value
	set(value):
		_last_dispatch_result_value = value
		# Every published result carries the world and session identity, so a
		# console line, a bus emission and a telemetry envelope all name the
		# same world and session even on the paths that do not stamp them
		# themselves.
		_stamp_lifecycle_identity(value)
		_stamp_placer_evidence(value)
		# Emission is a side effect of assignment: every assignment here is a
		# dispatch outcome and produces at most one terminal lifecycle. The
		# no-dispatch reset in _match_dispatch assigns the backing field
		# directly so it never emits.
		_lifecycle_emitter_or_create().publish(value)
		# Join the attempt to the action that produced it while the attempt id is
		# in scope. Only a published result has an id to join on.
		_last_attempt_trace = PlacementAttemptTrace.complete(
			_attempt_origin, self, _current_session(), value)
		_attempt_origin = {}

## Fills the world and session identity on a dispatch result that does not
## carry it yet. The host owns both identities, so it is the one place that
## can complete them for the paths that do not stamp them themselves. The
## session is the acting one, not the configured default: in split-screen the
## second player's commit must not be recorded under the first player.
func _stamp_lifecycle_identity(p_result: HostDispatchResult) -> void:
	if p_result == null:
		return
	var lifecycle := p_result.get_lifecycle_result()
	if lifecycle == null:
		return
	if lifecycle.world_id == &"":
		lifecycle.world_id = get_placement_world_id()
	if lifecycle.session_id == &"":
		lifecycle.session_id = _session_id_for(_current_session())

## Stamps the acting placer onto the terminal evidence of every published
## result, once, at the single funnel that also stamps identity — so the
## console line, the bus emission, the telemetry record and a failing
## assertion all name the same placer in the same words.
##
## A service that stamped its own [code]placer_state[/code] wins: this only
## fills a gap. Three states, and "missing" is only a defect when a rule needs
## a placer — [method PlacementSession.placer_requirement] is the authority
## that decides, and its rule id rides along so a refusal points at the
## dependency instead of at the click (#1841 / #1872).
func _stamp_placer_evidence(p_result: HostDispatchResult) -> void:
	if p_result == null:
		return
	var lifecycle := p_result.get_lifecycle_result()
	if lifecycle == null or lifecycle.diagnostics.has(&"placer_state"):
		return
	var session := _current_session()
	if session == null:
		return
	var placer := session.get_placer_root()
	if placer != null and is_instance_valid(placer):
		lifecycle.add_diagnostic(&"placer_state", "bound")
		var path := str(placer.get_path())
		if not path.is_empty():
			lifecycle.add_diagnostic(&"placer_path", path)
		return
	var requirement := session.placer_requirement()
	if requirement == &"":
		lifecycle.add_diagnostic(&"placer_state", "not_required")
		return
	lifecycle.add_diagnostic(&"placer_state", "missing_required")
	lifecycle.add_diagnostic(&"placer_required_by", str(requirement))


## True when the session already owns a LIVE indicator manager. The host's
## auto-created feedback must stand down in that case: replacing a manager
## the session (or the game, or a test) installed changes which rules judge
## every placement, silently.
##
## A queued or freed manager does not count: it is on its way out, and a
## session pointing at it would fail every placement with "previously freed
## instance".
func _session_has_indicator_manager() -> bool:
	if _session == null:
		return false
	var contexts := _session.get_contexts()
	if contexts == null or contexts.indicator == null:
		return false
	var manager := contexts.indicator.get_manager_or_null()
	return manager != null and is_instance_valid(manager) and not manager.is_queued_for_deletion()


## Clears the session's indicator context when it still points at
## [param p_manager], so a freed manager is never handed out.
func _release_session_indicator_manager(p_manager: IndicatorManager) -> void:
	if _session == null:
		return
	var contexts := _session.get_contexts()
	if contexts == null or contexts.indicator == null:
		return
	if contexts.indicator.get_manager_or_null() == p_manager:
		contexts.indicator.set_manager(null)


## Lifecycle-result emission, attempt-id minting, and telemetry recording
## (see host_lifecycle_emitter.gd). Extracted to keep this hotspot under its
## line ceiling; owns the bus, the allocator, and the diagnostic recorder, so
## the public methods below stay thin delegates.
const HostLifecycleEmitter = preload("res://addons/grid_placement/systems/host/host_lifecycle_emitter.gd")

var _lifecycle_emitter: HostLifecycleEmitter

func _lifecycle_emitter_or_create() -> HostLifecycleEmitter:
	if _lifecycle_emitter == null:
		_lifecycle_emitter = HostLifecycleEmitter.new()
	return _lifecycle_emitter

## Opt-in zero-code startup: composes the services from [member session] and
## binds the scene's consumers, replacing the four bootstrap calls a consumer
## would otherwise write ([method configure], [method register_session],
## [method bind_scene_consumers], [method watch_scene_consumers]). A controller
## that configured first wins, because its [code]_enter_tree[/code] runs before
## this, and nothing is composed twice.
func _ready() -> void:
	if is_ready():
		_ensure_object_service_3d()
		return
	if not auto_configure:
		# A session with nothing to compose it is a wiring mistake: report it
		# loudly rather than leaving a silently idle host.
		if session != null and not is_ready():
			PlacementLogger.error(
				"GridPlacementHost: a PlacementSession is assigned, but nothing configured the host. Turn on auto_configure, or call configure() from the controller.")
		return
	if session == null:
		PlacementLogger.warn(
			"GridPlacementHost: auto_configure is on but no PlacementSession is assigned.")
		return
	configure(session)
	register_session(self, session)
	# Two passes, and the order between them is load-bearing.
	#
	# 1. Bind consumers first. PlacementLevelContext applies the level surface
	#    (target_map_3d, placed_parent) through resolve_placement_dependencies(),
	#    so composing the 3D service before this pass builds nothing: the service
	#    is never created and every iso-locked POC suite fails.
	var consumers_root := get_tree().current_scene
	if consumers_root == null:
		consumers_root = get_owner()
	if consumers_root == null:
		consumers_root = get_parent()
	bind_scene_consumers(consumers_root, session)
	watch_scene_consumers(consumers_root, session)
	_ensure_object_service_3d()
	_refresh_bound_consumers_runtime(consumers_root, session)
	# Initialize the AStar grid region from targeting settings so zero-code
	# scenes report a usable region without manual update_astar_grid calls.
	var _gts := get_grid_targeting_service()
	if _gts != null and _gts.has_method("update_astar_grid"):
		_gts.update_astar_grid(null)

## Zero-code 3D scenes: with a 3D-dimensions bundle and no demo-bound
## service, the host builds the authoritative GRID service itself from the
## bound level context (grid + placed parent), so instancing the plugin's
## own nodes is enough and no scene script is required. An already-bound service is retained without reconfiguration.
func _ensure_object_service_3d() -> void:
	if _object_placement_service_3d != null or _session == null:
		return
	var bundle_settings: GridPlacementSettings = null
	if grid_placement_bundle != null:
		bundle_settings = grid_placement_bundle.settings
	if bundle_settings == null or bundle_settings.dimensions != Dimensions.DIMENSIONS_3D:
		return
	var grid: GridMap = _session.get_states().targeting.target_map_3d
	var parent: Node = _session.get_building_state().placed_parent
	if grid == null or parent == null:
		PlacementLogger.warn(
			"GridPlacementHost: 3D bundle without a bound level context; not building the object service.")
		return
	var settings := object_placement_settings_3d
	if settings == null and bundle_settings != null and bundle_settings.object_placement_3d != null:
		settings = bundle_settings.object_placement_3d
	if settings == null:
		settings = ObjectPlacementSettings3D.new()
	var service := ObjectPlacementService3D.new()
	service.configure(grid, parent, settings, null,
		get_placement_world_registry_3d())
	set_object_placement_service_3d(service)

## Returns the plugin-owned [PlacementLifecycleBus]. Connect to
## [signal PlacementLifecycleBus.lifecycle_result_emitted] to observe typed
## lifecycle results.
func get_lifecycle_bus() -> PlacementLifecycleBus:
	return _lifecycle_emitter_or_create().bus()

## Returns the latest structured diagnostics (read-only).
func get_diagnostic_records() -> Array[Dictionary]:
	return _lifecycle_emitter_or_create().records()

## Records a preview observation; identical evidence is ignored so pointer
## motion does not flood the diagnostic history.
func record_preview_diagnostic(
	p_evidence: Dictionary,
	p_session: PlacementSession = null,
) -> bool:
	return _lifecycle_emitter_or_create().record_preview(
		self, p_session if p_session != null else get_session(), p_evidence)

## Records validation and rejection evidence without per-frame logs.
func record_decision_diagnostic(
	p_evidence: Dictionary,
	p_session: PlacementSession = null,
) -> bool:
	return _lifecycle_emitter_or_create().record_decision(
		self, p_session if p_session != null else get_session(), p_evidence)

## Returns the latest diagnostic envelope as JSON, or empty when nothing was recorded.
func get_latest_diagnostics_json() -> String:
	return _lifecycle_emitter_or_create().latest_json()

## Clears developer diagnostics only; placement state is untouched.
func clear_diagnostics() -> void:
	_lifecycle_emitter_or_create().clear()

## Applies the session's evidence-detail setting without changing log severity.
func refresh_diagnostic_detail() -> void:
	_lifecycle_emitter_or_create().apply_detail_policy(get_session())

## Mints the plugin-owned attempt_id for a host dispatch. The only source;
## consumer correlation must never override it.
func _allocate_attempt_id() -> StringName:
	return _lifecycle_emitter_or_create().allocate_attempt_id()

## Missing-dependency warning dedupe and precondition evaluation
## (architecture Guard 6).
var _dependency_health: HostDependencyHealth

## Defers intents from _unhandled_input into _physics_process so placement runs
## inside the safe physics-query window; dispatching from input reads a stale
## ShapeCast snapshot and can accept an overlapping placement (gbd-542).
var _intent_scheduler: PlacementIntentScheduler = PlacementIntentScheduler.new()

const DEFAULT_MAX_BRUSH_CELLS: int = BrushShapeGenerator.DEFAULT_BRUSH_CELLS

const _PLACE_INTENT_PHYSICS: Array[int] = [
	PlacementInputHandler.InputIntent.START_TERRAIN_DRAG,
	PlacementInputHandler.InputIntent.START_DEMOLISH_DRAG,
	PlacementInputHandler.InputIntent.COMPLETE_TERRAIN_DRAG,
	PlacementInputHandler.InputIntent.COMPLETE_DEMOLISH_DRAG,
	PlacementInputHandler.InputIntent.PLACE_SINGLE_TERRAIN,
	PlacementInputHandler.InputIntent.DEMOLISH_SINGLE,
	PlacementInputHandler.InputIntent.ANCHOR_FLOOD_FILL,
	PlacementInputHandler.InputIntent.COMMIT_PENDING,
	PlacementInputHandler.InputIntent.PLACE_SINGLE_OBJECT,
	PlacementInputHandler.InputIntent.COMPLETE_OBJECT_LINE,
	PlacementInputHandler.InputIntent.COMPLETE_OBJECT_LINE_PRESS,
]

## Controller/session registrations, device routing, and per-session collaborators.
var _session_registry: PlacementSessionRegistry = PlacementSessionRegistry.new()

## Coordinate-mode callbacks keyed by session; the signal is session-scoped, so
## the callback must not infer its source from [_active_session].
var _coordinate_mode_callbacks: Dictionary = {}

## Mode-cancel callbacks keyed by session, mirroring [_coordinate_mode_callbacks].
var _mode_cancel_callbacks: Dictionary = {}

## Bound cell_changed session keyed by controller. The connection check
## cannot see bind arguments, so without this a re-registered controller
## keeps driving its REPLACED session.
var _positioner_cell_sessions: Dictionary = {}

## Owns per-session smooth service caches and shared occupancy registries.
var _smooth_coordinator: SmoothPlacementCoordinator

## Committed-placement authority shared by the 3D GRID and SMOOTH paths.
var _placement_world_registry_3d: PlacementWorldRegistry
## Scene-owned GRID projection adapter; owns GRID cells and mount/socket
## projections while the host owns manipulation input.
var _object_placement_service_3d: ObjectPlacementService3D
## Scene root that owns this level's [PlacementLevelContext], recorded when its
## consumers bind. A session registered later is wired from the same level.
var _level_root: Node

## Host-owned 3D target highlight (null until a 3D service is built). Created
## internally so consumers do not need to instance the template node.
var _target_highlight_3d: TargetHighlight3D

## Host-owned 3D indicator layer (null until a 3D service is built). Created
## internally so consumers do not need to instance the template node.
var _indicator_layer_3d: IndicatorLayer3D

## Host-owned 2D indicator manager (null until configured in 2D mode).
var _indicator_manager_2d: IndicatorManager

## Stable world identifier surfaced on every [PlacementLifecycleResult];
## minted once per configure so all sessions in one level share it.
var _placement_world_id: StringName

## Terrain selection lives on [member PlacementSession.selected_terrain_name],
## not the host, so split-screen sessions stay independent.
##
## The host holds no direct @export node references: positioner, targeting
## cast, terrain preview, and indicator manager self-register into the session
## and context at _ready, so the host resolves them from the session.

## Finds the nearest [GridPlacementHost] above [param p_start], or null
## (injector-pattern fallback). Searches the parent's subtree first, then
## walks up for deeply nested positioners.
static func find_host_from(p_start: Node) -> GridPlacementHost:
	var parent := p_start.get_parent()
	if parent == null:
		return null
	var found := parent.find_child("GridPlacementHost", true, false)
	if found is GridPlacementHost:
		return found
	# Walk up for deeply nested positioners.
	var ancestor := parent.get_parent()
	while ancestor != null:
		var result := ancestor.find_child("GridPlacementHost", true, false)
		if result is GridPlacementHost:
			return result
		ancestor = ancestor.get_parent()
	return null

## Registers a controller's [PlacementSession]. Call from the controller's
## _ready; multiple controllers can register (split-screen). [param p_device]
## routes input per device.
func register_session(p_controller: Node, p_session: PlacementSession, p_device: int = -1) -> void:
	_session_registry.register_session(
		p_controller,
		p_session,
		p_device,
		_on_session_terrain_selected,
		_on_session_entry_selected,
	)
	_connect_coordinate_mode_signal(p_session)
	_connect_positioner_cell_changed(p_controller, p_session)
	_connect_mode_cancel_signal(p_session)
	_wire_registered_session(p_session)


## Gives a session registered after [method configure] the level it places
## against and an indicator manager of its own — the two things
## [method configure] resolves for the configured session.
##
## A second player's session starts with neither, so its commits refuse with
## `missing_dependency kind=placed_parent` and then `Placement isn't ready yet.`
## Every split-screen consumer would otherwise repeat this wiring by hand, and
## get one of the steps wrong.
func _wire_registered_session(p_session: PlacementSession) -> void:
	if p_session == null or p_session == _session:
		return
	_apply_level_to_session(p_session)
	if not auto_create_2d_feedback:
		return
	var settings := p_session.get_settings()
	if settings == null or settings.dimensions != Dimensions.DIMENSIONS_2D:
		return
	if p_session.get_contexts().indicator.has_manager():
		return
	# The manager belongs to this session alone: the binder skips a node another
	# session already claimed, so the first player's watch cannot take it.
	var mgr := IndicatorManager.new()
	# Claim it before it enters the tree: another session's scene watch would
	# otherwise bind it first and the last write would point that player's
	# indicators at this player's manager.
	_consumer_binder().claim_consumer(mgr, p_session)
	add_child(mgr)
	mgr.resolve_placement_dependencies(p_session)
	mgr.resolve_placement_runtime(self, p_session)


## Applies every [PlacementLevelContext] under the bound scene root to
## [param p_session], when the session has not been given a surface yet.
func _apply_level_to_session(p_session: PlacementSession) -> void:
	var targeting := p_session.get_states().targeting
	if targeting != null and (targeting.target_map != null or targeting.target_map_3d != null):
		return
	var root := _level_root
	if root == null:
		root = get_tree().current_scene if get_tree() != null else null
	if root == null:
		root = get_owner()
	if root == null:
		root = get_parent()
	var stack: Array[Node] = []
	if root != null:
		stack.append(root)
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is PlacementLevelContext:
			(node as PlacementLevelContext).apply_to(targeting, p_session.get_building_state())
		stack.append_array(node.get_children())

## Unregisters a controller's session. Call from _exit_tree or before freeing it.
##
## Session-scoped teardown lives in [method _on_session_retired]: a session may
## be registered under several controllers at once (the canonical demo wiring
## registers both the positioner and the host), and the registry is the only
## place that knows when the last one leaves. It also covers the two paths that
## never reach this method: controller replacement and dead-controller pruning.
func unregister_session(p_controller: Node) -> void:
	var registration := _session_registry.get_registration_for_controller(p_controller)
	if registration == null:
		return
	var session := registration.session
	_disconnect_positioner_cell_changed(p_controller)
	if _active_session == session:
		_active_session = null
	_session_registry.unregister_session(p_controller)


## Runs the session-scoped teardown once its last registration is gone.
##
## A disconnecting player must not strand a live carry: cancel it first, while
## states and services are still bound, or the ghost lingers parented and the
## stale STARTED data pollutes later play.
func _on_session_retired(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	_retire().cancel_manipulation(p_session)
	_retire().stop_drag(p_session)
	_intent_scheduler.discard_session(p_session)
	_release_session_bindings(p_session)
	_clear_smooth_services_for_session(p_session)
	if _group != null:
		_group.remove_session(p_session)
	if p_session == _session:
		# The configured default session keeps its host wiring: it is a
		# routing fallback, not a controller's registration.
		return
	_disconnect_coordinate_mode_signal(p_session)
	_disconnect_mode_cancel_signal(p_session)
	_retire().drop_stash(p_session)

## Releases the consumer bindings and scene watches owned by [param p_session].
func _release_session_bindings(p_session: PlacementSession) -> void:
	_consumer_binder().release_session(p_session)
	if _object_placement_service_3d != null:
		_object_placement_service_3d.forget_session(_session_id_for(p_session))

## Returns the session for [param p_controller], or null.
func get_session_for_controller(p_controller: Node) -> PlacementSession:
	var registration := _session_registry.get_registration_for_controller(p_controller)
	return registration.session if registration != null else null

## Binds scene consumers (UI, previews, targeting helpers) under [param p_root]
## through their typed contract hooks. Controllers call this after
## [method configure] so the session reaches authored nodes. Positioners
## self-register and are skipped.
func bind_scene_consumers(p_root: Node, p_session: PlacementSession = null) -> void:
	var session := p_session if p_session != null else get_session()
	if p_root == null or session == null:
		return
	# Remember the root that owns the level, so a session registered later can
	# be given the same surface without the consumer binding it by hand.
	if _level_root == null and _level_context_in(p_root) != null:
		_level_root = p_root
	_consumer_binder().bind_consumers(p_root, session)


## The first [PlacementLevelContext] under [param p_root], or null.
func _level_context_in(p_root: Node) -> PlacementLevelContext:
	var stack: Array[Node] = [p_root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is PlacementLevelContext:
			return node as PlacementLevelContext
		stack.append_array(node.get_children())
	return null

## Re-runs runtime resolution for the consumers already bound under
## [param p_root].
##
## The GRID service is composed after the first bind pass so that
## [PlacementLevelContext] has already applied the level surface. That leaves
## those consumers holding the transient null they first resolved, so this
## refreshes them once the shared service exists. Runtime resolution only --
## dependencies are not re-applied and nothing is rebound, so the bind-once
## contract in [HostSceneConsumerBinder] still holds.
func _refresh_bound_consumers_runtime(p_root: Node, p_session: PlacementSession) -> void:
	if p_root == null or p_session == null:
		return
	var stack: Array[Node] = [p_root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node == self or node is GridPositioner2D or node is GridPositioner3D:
			continue
		if node is PlacementControl:
			node.resolve_placement_runtime(self, p_session)
		elif node is PlacementButton:
			node.resolve_placement_runtime(self, p_session)
		elif node is PlacementNode2D:
			node.resolve_placement_runtime(self, p_session)
		elif node is PlacementNode3D:
			node.resolve_placement_runtime(self, p_session)
		elif node is PlacementSystemsComponent:
			node.resolve_placement_runtime(self, p_session)
		elif node is PlacementCachedShapeCast2D:
			node.resolve_placement_runtime(self, p_session)

## Keeps binding consumers that enter [param p_root] later (placed objects,
## runtime-built UI, loaded levels). The injector used to cover this with its
## scene-tree watch; without it, dynamically placed nodes would never receive
## their dependencies.
func watch_scene_consumers(p_root: Node, p_session: PlacementSession = null) -> void:
	var session := p_session if p_session != null else get_session()
	if p_root == null or session == null:
		return
	_consumer_binder().watch_consumers(p_root, session)

## Scene-consumer binding collaborator (bind/watch bookkeeping + typed dispatch).
const HostSceneConsumerBinder = preload("res://addons/grid_placement/systems/host/host_scene_consumer_binder.gd")

var _scene_consumer_binder: HostSceneConsumerBinder

func _consumer_binder() -> HostSceneConsumerBinder:
	if _scene_consumer_binder == null:
		_scene_consumer_binder = HostSceneConsumerBinder.new(self)
	return _scene_consumer_binder

## Session retirement collaborator (cancel live gestures, layer stash,
## programmatic exit), extracted to keep this hotspot under its line
## ceiling. Owns state + behavior + lifecycle; the two public API
## methods below stay thin delegates.
const HostSessionRetire = preload("res://addons/grid_placement/systems/host/host_session_retire.gd")

var _session_retire: HostSessionRetire

func _retire() -> HostSessionRetire:
	if _session_retire == null:
		_session_retire = HostSessionRetire.new(self)
	return _session_retire

## Returns the session for [param p_device], falling back to the first registered
## session or [member _session].
func _resolve_session_for_device(p_device: int) -> PlacementSession:
	return _session_registry.resolve_session_for_device(p_device)

## Returns all registered sessions.
func get_active_sessions() -> Array[PlacementSession]:
	return _session_registry.get_active_sessions()

## Returns the count of registered sessions (live controllers only).
func get_session_registry_count() -> int:
	return _session_registry.get_session_count()

## Binds the host to [param p_session] and composes domain services. With no
## [param p_group], a default group is created from the session's settings.
func configure(p_session: PlacementSession, p_group: PlacementServiceGroup = null) -> void:
	if not _dispose_services():
		return
	_disposed = false
	_dependency_health = HostDependencyHealth.new()
	_session = p_session
	if grid_placement_bundle == null and p_session and p_session.grid_placement_bundle:
		grid_placement_bundle = p_session.grid_placement_bundle

	# Infrastructure: always composed from session.
	_input_handler = PlacementInputHandler.new()
	_session_registry.set_default_session(
		_session,
		_on_session_terrain_selected,
		_on_session_entry_selected,
	)
	if not _session_registry.session_retired.is_connected(_on_session_retired):
		_session_registry.session_retired.connect(_on_session_retired)
	refresh_diagnostic_detail()
	_place_machine = _get_place_machine_for_session(_session)
	_ensure_brush_state_for_session(_session)

	# Domain services: from group or factory.
	_group = p_group if p_group else PlacementServiceGroupFactory.create_from_bundle(grid_placement_bundle, p_session)
	var object_service := _object_placement_service_for_session(_session)
	if object_service != null:
		object_service.set_preview_diagnostic_sink(
			record_preview_diagnostic.bind(_session))
		# The 2D path records decision evidence too, so "which rule refused
		# this cell" is structured in 2D like it is in 3D.
		object_service.set_decision_diagnostic_sink(
			record_decision_diagnostic.bind(_session))
	_configure_demolish_projection_gate()
	_configure_dependent_mutation_gate()
	_configure_move_validation_authority()

	# Wire brush coordinator to the typed terrain selection context.
	# The host owns this context. Runtime terrain state comes from the active
	# PlacementSession.
	if _group.brush_coordinator:
		var terrain_ctx := TerrainBrushContext.new()
		_group.brush_coordinator.set_terrain_context(terrain_ctx)
		_group.brush_coordinator.brush_state = _ensure_brush_state_for_session(_session)

	# Wire drag service callbacks directly to the host-owned object service.
	if _group.drag_service and _session.states:
		_configure_drag_service(_session)

	_configure_input_handler_for_session(_session)

	# Auto-create 2D feedback node when in 2D mode, unless disabled.
	#
	# A session that already owns an indicator manager keeps it: the host
	# must not replace it, or a game (or a test) that wired its own rules
	# loses them silently and every placement is judged by rules nobody
	# chose.
	if auto_create_2d_feedback and _indicator_manager_2d == null:
		var settings := get_settings()
		if settings != null and settings.dimensions == Dimensions.DIMENSIONS_2D:
			if not _session_has_indicator_manager():
				var mgr := IndicatorManager.new()
				add_child(mgr)
				mgr.resolve_placement_dependencies(_session)
				mgr.resolve_placement_runtime(self, _session)
				_indicator_manager_2d = mgr

	# React to terrain selection changes from the UI. The session is the
	# shared communication surface between the terrain palette and the host.
	_connect_session_terrain_signal(_session)
	# Clear smooth services when coordinate mode is switched away from SMOOTH.
	_connect_coordinate_mode_signal(_session)

	var summary := report_startup_diagnostics(_session)
	if not summary.is_empty():
		PlacementLogger.warn(summary)

## Returns startup/catalog issues for [param p_session]; safe before
## [method PlacementLogger.initialize].
func collect_startup_diagnostics(p_session: PlacementSession = null) -> Array[String]:
	var session := p_session if p_session != null else _session
	var issues: Array[String] = []
	if session == null:
		issues.append("GridPlacementHost: missing PlacementSession — assign a session before startup")
		return issues
	if session.catalog == null:
		# Catalog is optional.
		return issues
	var catalog_path: String = session.catalog.resource_path
	if catalog_path.is_empty():
		catalog_path = "<unsaved PlacementCatalog>"
	for issue in session.catalog.verify_catalog(catalog_path):
		issues.append(issue)
	return issues

## Returns one actionable startup-failure summary, or empty when healthy.
func report_startup_diagnostics(p_session: PlacementSession = null) -> String:
	var issues := collect_startup_diagnostics(p_session)
	if issues.is_empty():
		return ""
	if issues.size() == 1:
		return "GridPlacementHost startup failed: %s" % issues[0]
	return "GridPlacementHost startup failed (%d issues): %s" % [issues.size(), issues[0]]

## Disposes services before the node is freed.
func _notification(p_what: int) -> void:
	if p_what == NOTIFICATION_PREDELETE and _group:
		_dispose_services()

func _exit_tree() -> void:
	_dispose_services()

func _dispose_services() -> bool:
	# GRID disposal can fail while live attachments prevent unregistering a
	# support. Preserve consumer bindings and session routing until that
	# transactional cleanup succeeds; configure() may otherwise return with a
	# still-live service but disconnected input and consumers.
	var grid_service := _object_placement_service_3d
	if grid_service != null and not grid_service.dispose():
		PlacementLogger.error("GridPlacementHost: 3D placement projection cleanup failed during disposal")
		return false
	_consumer_binder().dispose()
	_disconnect_all_coordinate_mode_signals()
	_disconnect_all_mode_cancel_signals()
	_disconnect_all_positioner_cell_signals()
	_clear_all_smooth_services()
	if _placement_world_registry_3d != null:
		_placement_world_registry_3d.clear()
	_object_placement_service_3d = null
	if _target_highlight_3d != null and is_instance_valid(_target_highlight_3d):
		_target_highlight_3d.queue_free()
	_target_highlight_3d = null
	if _indicator_layer_3d != null and is_instance_valid(_indicator_layer_3d):
		_indicator_layer_3d.queue_free()
	_indicator_layer_3d = null
	if _indicator_manager_2d != null and is_instance_valid(_indicator_manager_2d):
		# The session's indicator context still points at the manager this
		# host is about to free. Clear that reference FIRST: a later
		# configure() asks the context whether a manager exists, and a
		# context that answers "yes" with a queued manager leaves the
		# session holding a freed instance.
		_release_session_indicator_manager(_indicator_manager_2d)
		_indicator_manager_2d.queue_free()
	_indicator_manager_2d = null
	if _disposed:
		return true
	_disposed = true
	_session_registry.clear()
	if _group != null:
		_group.dispose()
	_group = null
	_intent_scheduler.clear()
	_active_session = null
	_session = null
	_input_handler = null
	_place_machine = null
	_smooth_coordinator = null
	return true

## Returns the smooth-placement collaborator (test/demo accessor).
func get_smooth_coordinator() -> SmoothPlacementCoordinator:
	return _smooth_coordinator_or_create()

func _smooth_coordinator_or_create() -> SmoothPlacementCoordinator:
	if _smooth_coordinator == null:
		_smooth_coordinator = SmoothPlacementCoordinator.new(self)
	return _smooth_coordinator

## Brush shape rules: which shape a session may use, and how scene_entry and
## terrain selection move it (see host_brush_shape_policy.gd).
const HostBrushShapePolicy = preload("res://addons/grid_placement/systems/host/host_brush_shape_policy.gd")

var _brush_shape_policy := HostBrushShapePolicy.new(self)

## 2D surface-preview collaborator (shared stacking-socket ledger + the
## per-frame seat), extracted to keep this hotspot under its line ceiling.
const HostSurfacePreview2D = preload("res://addons/grid_placement/systems/host/host_surface_preview_2d.gd")

var _surface_preview := HostSurfacePreview2D.new(self)

## The host's shared 2D stacking-socket index. See [HostSurfacePreview2D].
func get_surface_registry_2d() -> ObjectSurfaceMountRegistry2D:
	return _surface_preview.registry()

func _clear_all_smooth_services() -> void:
	_smooth_coordinator_or_create().clear_all()

## Returns true when session, input handler, and states are all set.
func is_ready() -> bool:
	var session := get_session()
	return session != null and _input_handler != null and session.states != null

## Aggregates runtime issues from all services (empty when healthy).
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	var session := get_session()
	if session == null:
		issues.append("PlacementSession is not set")
		return issues

	if session.states == null:
		issues.append("PlacementStates is not set")
		return issues

	if _input_handler == null:
		issues.append("PlacementInputHandler is not configured")

	if _place_machine == null:
		issues.append("PlaceModeMachine is not configured")

	if _group != null:
		issues.append_array(_group.get_runtime_issues())
	else:
		issues.append("PlacementServiceGroup is not configured")

	# Leaf adapter checks (optional but helpful for diagnostics)
	if session and session.states and session.states.targeting:
		if _is_3d_session(session):
			if session.states.targeting.target_map_3d == null:
				issues.append("GridTargetingState.target_map_3d is not set")
		elif session.states.targeting.target_map == null:
			issues.append("GridTargetingState.target_map is not set")

	if _is_3d_session(session) and _group != null and _group.brush_coordinator == null:
		issues.append("3D terrain brush shapes persist on the registry brush state (no brush coordinator); flood fill has no GridMap backend")

	return issues

## Returns the active [PlacementSession], or null. The registry must own the
## result, so the legacy [_session] fallback cannot resurrect a dead controller.
func get_session() -> PlacementSession:
	if _active_session != null and _session_registry.owns_session(_active_session):
		return _active_session
	if _session != null and _session_registry.owns_session(_session):
		return _session
	return _session_registry.resolve_session_for_device(-1)

## Returns [GridPlacementSettings]: host bundle, then session bundle, then
## session settings.
func get_settings() -> GridPlacementSettings:
	if grid_placement_bundle and grid_placement_bundle.settings:
		return grid_placement_bundle.settings
	var session := get_session()
	if session and session.grid_placement_bundle and session.grid_placement_bundle.settings:
		return session.grid_placement_bundle.settings
	if session and session.settings:
		return session.settings
	return null

## Returns [PlacementActions]. Secondary sessions own their vocabulary; the host
## bundle wins for single-player scenes.
func get_actions() -> PlacementActions:
	return _get_actions_for_session(get_session())

func _get_actions_for_session(p_session: PlacementSession) -> PlacementActions:
	if p_session != null and p_session != _session:
		if p_session.grid_placement_bundle and p_session.grid_placement_bundle.actions:
			return p_session.grid_placement_bundle.actions
		return p_session.get_actions()
	if grid_placement_bundle and grid_placement_bundle.actions:
		return grid_placement_bundle.actions
	return p_session.get_actions() if p_session else null

func _configure_input_handler_for_session(p_session: PlacementSession) -> void:
	if _input_handler:
		_input_handler._configure_from_actions(_get_actions_for_session(p_session))

## Returns the host's [PlacementTemplates].
func get_templates() -> PlacementTemplates:
	if grid_placement_bundle and grid_placement_bundle.templates:
		return grid_placement_bundle.templates
	var session := get_session()
	if session and session.grid_placement_bundle and session.grid_placement_bundle.templates:
		return session.grid_placement_bundle.templates
	return null

## Returns host runtime checks from the bundle settings.
func get_runtime_checks() -> PlacementRuntimeChecks:
	var settings := get_settings()
	return settings.runtime_checks if settings else null

## Returns the owned [PlacementInputHandler] (test seam and dispatch layer).
func get_input_handler() -> PlacementInputHandler:
	return _input_handler

## Returns the last dispatch result as a typed [HostDispatchResult].
func get_last_dispatch_result() -> HostDispatchResult:
	return _last_dispatch_result

## Returns the last correlated attempt as one bounded record: the original
## pointer/pick/preview that aimed it, the attempt id it ran under, and the
## committed or removed result it produced. Empty before the first dispatch.
## Read this instead of re-casting a ray to explain what a click did.
func get_last_attempt_trace() -> Dictionary:
	return _last_attempt_trace

## The last preview seat the player saw (cell + transform), or empty when no
## preview has been published yet. Recorded while the ghost is on screen.
func get_last_preview_seat() -> Dictionary:
	return _last_preview_seat

## Records that a confirm press landed on GUI and will not reach
## [code]_unhandled_input[/code], so a failure snapshot names
## [constant HostDispatchResult.NoDispatchReason.UI_CONSUMED_GESTURE] instead
## of showing the previous dispatch as the latest one.
##
## Called by the positioners from [code]_input[/code], which runs before the
## GUI. Any other event is ignored, so hover and cancel over UI never erase the
## last result. Records no lifecycle attempt and emits nothing. If the control
## lets the press through after all, the host's own dispatch overwrites this.
func record_ui_consumed_gesture(p_event: InputEvent) -> void:
	if _input_handler == null or not _input_handler.is_confirm_pressed(p_event):
		return
	_last_dispatch_result_value = HostDispatchResult.empty(
		HostDispatchResult.NoDispatchReason.UI_CONSUMED_GESTURE
	)

## Records a dispatch result produced outside the host's own dispatch path
## (for example by the headless [PlacementRuntime]) so the lifecycle bus, the
## telemetry history and the structured event line see it too.
##
## The contract, in one line: **publish once, and only what the host did not
## already publish.** Assignment to the result property is what emits, so one
## call produces exactly one lifecycle result; calling it again with the same
## result produces a second one. A result the host's own dispatch path returned
## is already published — call this only for results you produced yourself, such
## as a headless command, and call it once.
##
## Opt-in: a caller that does not want its programmatic command published
## simply does not call this.
func record_external_dispatch_result(p_result: HostDispatchResult) -> void:
	if p_result == null:
		return
	_last_dispatch_result = p_result

## Public dispatch entry for smooth/free placement, routed through the same
## authority as the input path. [param p_correlation_context] is opaque and
## carried verbatim on the committed [PlacementLifecycleResult] for backend
## correlation.
func dispatch_smooth_placement(p_correlation_context: Dictionary = {}) -> PlacementReport:
	# One attempt id per placement: the host mints it and threads it into the
	# smooth service, so the id on the report, on the bus emission and in the
	# console is the same value.
	var attempt_id: StringName = _allocate_attempt_id()
	# The id is the correlation key for every log line this attempt emits.
	PlacementLogger.push_context({"attempt_id": String(attempt_id)})
	var session := _current_session()
	if session == null or session.states == null:
		var report := _failure_report("Smooth placement: no active session", PlacementEnums.Action.PLACE, p_correlation_context, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY, attempt_id)
		_last_dispatch_result = HostDispatchResult.from_report(report, attempt_id, p_correlation_context)
		HostDispatchFailureAnnouncer.announce(session, report, "Smooth placement: no active session", PlacementEnums.Action.PLACE)
		PlacementLogger.pop_context()
		return report
	if session.selected_entry == null:
		var report := _failure_report("Select an object to place first.", PlacementEnums.Action.PLACE, p_correlation_context, PlacementLifecycleResult.REASON_INVALID_DEFINITION, attempt_id)
		_last_dispatch_result = HostDispatchResult.from_report(report, attempt_id, p_correlation_context)
		HostDispatchFailureAnnouncer.announce(session, report, "Select an object to place first.", PlacementEnums.Action.PLACE)
		PlacementLogger.pop_context()
		return report
	var report := _smooth_coordinator_or_create().dispatch_placement(session, p_correlation_context, attempt_id)
	_last_dispatch_result = HostDispatchResult.from_report(report, attempt_id, p_correlation_context)
	PlacementLogger.pop_context()
	return report

## Returns the shared [SmoothOccupancyRegistry2D] for the smooth path.
func get_smooth_occupancy_registry_2d() -> SmoothOccupancyRegistry2D:
	return _smooth_coordinator_or_create().occupancy_registry_for_session(_session)

## Returns the shared [SmoothOccupancyRegistry3D].
func get_smooth_occupancy_registry_3d() -> SmoothOccupancyRegistry3D:
	return _smooth_coordinator_or_create().occupancy_registry_3d()

## Returns the 3D committed-placement authority for this configured level.
func get_placement_world_registry_3d() -> PlacementWorldRegistry:
	if _placement_world_registry_3d == null:
		_placement_world_registry_3d = PlacementWorldRegistry.new()
	return _placement_world_registry_3d

## Dimension-neutral alias for [method get_placement_world_registry_3d].
func get_placement_world_registry() -> PlacementWorldRegistry:
	return get_placement_world_registry_3d()

## Returns the plugin-owned lifecycle allocator.
func get_lifecycle_allocator() -> PlacementLifecycleAllocator:
	return _lifecycle_emitter_or_create().allocator()

## Returns the stable world identifier for [PlacementLifecycleResult].
## Pass false to inspect it without initializing a missing id.
func get_placement_world_id(p_create_if_missing: bool = true) -> StringName:
	if _placement_world_id == &"" and p_create_if_missing:
		_placement_world_id = _generate_world_id()
	return _placement_world_id

## Returns the stable session identity used by lifecycle diagnostics.
func get_placement_session_id(p_session: PlacementSession = null) -> StringName:
	var session := p_session if p_session != null else get_session()
	return _session_id_for(session)

## Returns lifecycle identity state (allocator snapshot and world_id) for the
## game's save boundary, so a re-opened scene continues the same attempt and
## placement-instance namespace. The plugin never writes the game save.
func snapshot_lifecycle() -> Dictionary:
	return {
		"schema_version": PlacementLifecycleResult.SCHEMA_VERSION,
		"allocator": get_lifecycle_allocator().snapshot(),
		"world_id": str(get_placement_world_id()),
	}

## Restores lifecycle state from [method snapshot_lifecycle]. Returns false
## when the snapshot is absent or malformed (a fresh namespace starts).
func restore_lifecycle(p_snapshot: Dictionary) -> bool:
	if p_snapshot == null or not p_snapshot is Dictionary:
		return false
	var allocator := get_lifecycle_allocator()
	if p_snapshot.has("allocator") and allocator.restore_snapshot(p_snapshot["allocator"]):
		if p_snapshot.has("world_id"):
			_placement_world_id = StringName(p_snapshot["world_id"])
		return true
	return false

## Stable world ID derived from the scene path, so a re-opened project keeps
## its attempt-ID namespace.
func _generate_world_id() -> StringName:
	var root := get_tree().get_current_scene() if get_tree() else null
	if root and root.scene_file_path:
		return StringName("gp-world-" + str(root.scene_file_path.hash()))
	return StringName("gp-world-%08x" % [Time.get_ticks_msec()])

## Stable session-scoped ID, distinguishing per-controller commits in a
## split-screen world.
func _session_id_for(p_session: PlacementSession) -> StringName:
	if p_session != null:
		return StringName("gp-session-" + str(p_session.get_instance_id()))
	return &""

## Binds the scene-owned GRID projection service. GRID/mount moves must update
## their local adapter before the shared record advances.
func set_object_placement_service_3d(p_service: ObjectPlacementService3D) -> void:
	# A configured host owns one shared GRID projection service. Replacing it
	# without disposal strands preview slots and committed occupancy records.
	# Use configure() to retire the existing service before installing another.
	if _object_placement_service_3d != null:
		if p_service == _object_placement_service_3d:
			# Rebinding the same instance must not reset its active session's
			# lifecycle identity or rebuild its callbacks while input is live.
			return
		PlacementLogger.error("GridPlacementHost: refusing to replace the active 3D placement service; dispose/reconfigure the host first.")
		return
	_object_placement_service_3d = p_service
	if p_service != null:
		p_service.set_preview_diagnostic_sink(
			record_preview_diagnostic)
		p_service.set_decision_diagnostic_sink(
			record_decision_diagnostic)
		# Auto-create 3D feedback nodes so placement feedback is on by default
		# without manual template instancing, unless disabled.
		if auto_create_3d_feedback:
			if _target_highlight_3d == null:
				var hl := TargetHighlight3D.new()
				add_child(hl)
				hl.resolve_placement_dependencies(_session)
				_target_highlight_3d = hl
			if _indicator_layer_3d == null:
				var layer := IndicatorLayer3D.new()
				add_child(layer)
				layer.resolve_placement_dependencies(_session)
				layer.resolve_placement_runtime(self, _session)
				_indicator_layer_3d = layer
	_configure_grid_lifecycle_context(p_service)
	_configure_demolish_projection_gate()
	_configure_dependent_mutation_gate()

## Scene-owned GRID projection service (null until bound). One service
## serves every session: committed occupancy is shared, and it holds one
## selection/preview slot per session, bound to whichever session last had
## input. Use [method get_object_placement_service_3d_for_session] to drive
## a specific player's preview.
func get_object_placement_service_3d() -> ObjectPlacementService3D:
	return _object_placement_service_3d

## Returns the host-owned 3D indicator manager (null in 2D or before a 3D
## service is built). Created automatically in 3D mode.
func get_indicator_manager_3d() -> IndicatorManager3D:
	return _indicator_layer_3d.get_manager() if is_instance_valid(_indicator_layer_3d) else null

## Returns the host-owned 3D target highlight (null in 2D or before a 3D
## service is built). Created automatically in 3D mode.
func get_target_highlight_3d() -> TargetHighlight3D:
	return _target_highlight_3d

## Returns the host-owned 3D indicator layer (null in 2D or before a 3D
## service is built). Created automatically in 3D mode.
func get_indicator_layer_3d() -> IndicatorLayer3D:
	return _indicator_layer_3d

## Returns the host-owned 2D indicator manager (null in 3D or before
## configuration). Created automatically in 2D mode.
func get_indicator_manager_2d() -> IndicatorManager:
	return _indicator_manager_2d

## Makes [param p_session] the input session and returns the shared 3D GRID
## service with that session's selection and preview slot bound, or null when
## the host does not own the session or no service is bound. Preview, rotate,
## and place calls on the result act for that player only; the other
## sessions' ghosts, yaw, and mounts stay parked where they were.
func get_object_placement_service_3d_for_session(p_session: PlacementSession) -> ObjectPlacementService3D:
	if _object_placement_service_3d == null or not owns_session(p_session):
		return null
	_activate_session(p_session)
	return _object_placement_service_3d

## Configures allocator and identity on the GRID projection service so commits
## emit a canonical [PlacementLifecycleResult].
func _configure_grid_lifecycle_context(p_service: ObjectPlacementService3D) -> void:
	if p_service == null:
		return
	p_service.configure_lifecycle(get_lifecycle_allocator(), get_placement_world_id(), _session_id_for(_session))
	# The service binds one session's selection/preview slot at a time;
	# start on whichever session currently has input.
	if _active_session != null and _active_session != _session:
		p_service.use_session(_session_id_for(_active_session))

## Installs the host-owned 3D demolish gate. The manipulation contract calls it
## before queue_free; the host only routes the removal into the world registry,
## whose record-exit transaction is owned by the service that registered the
## node. Returning false fails closed so a node is never freed while its
## placement projection is still registered.
func _configure_demolish_projection_gate() -> void:
	if _group == null or _group.manipulation_service == null:
		return
	_group.manipulation_service.set_demolish_projection_callback(
		_demolish_projection_gate)

func _demolish_projection_gate(p_root: Node) -> bool:
	if not p_root is Node3D and not p_root is Node2D:
		return true
	var record := get_placement_world_registry().get_record_for_root(p_root)
	if record == null:
		return true
	return get_placement_world_registry().remove_root(p_root)

## Installs the host-owned live-dependent gate. The manipulation contract
## calls it on move-start and rotate; the host only routes the query into
## the 3D placement service, which owns the socket-dependent maps.
## Returning false refuses the mutation so dependents are never stranded
## as floaters — the same rule the demolish gate enforces.
func _configure_dependent_mutation_gate() -> void:
	if _group == null or _group.manipulation_service == null:
		return
	_group.manipulation_service.set_dependent_gate_callback(
		_dependent_mutation_gate)

func _dependent_mutation_gate(p_root: Node) -> bool:
	if not p_root is Node3D:
		return true
	var service := get_object_placement_service_3d()
	if service == null:
		return true
	return not service.has_live_mount_dependents(p_root)


## Installs the explicit 3D move-rule validation authority. The host
## owns composition: the authority evaluates authored move rules headlessly
## (no indicator manager, no preview state) while the host keeps its
## scene-context gates (smooth occupancy, grounding, projection commit).
## Base rules come from the session bundle so game-wide move policy applies
## to 3D moves unless the moved object opts out. 2D services keep their
## indicator pipeline and are left unwired.
func _configure_move_validation_authority() -> void:
	if _group == null or _group.manipulation_service == null:
		return
	var service_3d := _group.manipulation_service as ManipulationService3D
	if service_3d == null:
		return
	var validator := MoveValidation3D.new()
	var session := get_session()
	if session != null:
		validator.set_base_rules(session.get_placement_rules())
	service_3d.set_move_validator_3d(validator)

## Returns the host-owned [SmoothPlacementService3D] for [param p_session].
func get_smooth_placement_service_3d(p_session: PlacementSession = null) -> SmoothPlacementService3D:
	var session := p_session if p_session != null else get_session()
	return _smooth_coordinator_or_create().placement_service_3d_for_session(session)

## Returns the host-owned [SmoothPlacementService] for [param p_session].
func get_smooth_placement_service_2d(p_session: PlacementSession = null) -> SmoothPlacementService:
	var session := p_session if p_session != null else get_session()
	return _smooth_coordinator_or_create().placement_service_for_session(session)

## Returns the owned [PlaceModeMachine].
func get_place_machine() -> PlaceModeMachine:
	return _place_machine

func _get_place_machine_for_session(p_session: PlacementSession) -> PlaceModeMachine:
	if p_session == null:
		if _place_machine == null:
			_place_machine = PlaceModeMachine.new()
		return _place_machine
	var machine := _session_registry.get_place_machine(p_session)
	if machine != null:
		return machine
	return _place_machine

func _ensure_brush_state_for_session(p_session: PlacementSession) -> BrushState:
	if p_session == null:
		return BrushState.new()
	var brush_state := _session_registry.get_brush_state(p_session)
	return brush_state if brush_state != null else BrushState.new()

func _configure_drag_service(p_session: PlacementSession) -> void:
	if _group == null or _group.drag_service == null or p_session == null:
		return
	var deps := DragServiceDependencies.new(
		func() -> bool: return p_session.selected_entry != null,
		func() -> int: return get_brush_shape_for_session(p_session),
		func(build_type: int) -> void: _dispatch_object_placement_for_session(p_session, build_type),
	)
	_group.drag_service.configure(
		p_session.get_states(),
		_get_actions_for_session(p_session),
		deps,
	)

func _rebind_drag_service(p_session: PlacementSession) -> void:
	if _group == null or _group.drag_service == null or p_session == null:
		return
	var deps := DragServiceDependencies.new(
		func() -> bool: return p_session.selected_entry != null,
		func() -> int: return get_brush_shape_for_session(p_session),
		func(build_type: int) -> void: _dispatch_object_placement_for_session(p_session, build_type),
	)
	_group.drag_service.set_states(
		p_session.get_states(),
		deps,
		_get_actions_for_session(p_session),
	)

func _dispatch_object_placement_for_session(
	p_session: PlacementSession,
	p_build_type: int = PlacementEnums.PlacementType.SINGLE,
) -> void:
	if not owns_session(p_session):
		return
	_activate_session(p_session)
	_dispatch_object_placement(p_build_type)

func _activate_session(p_session: PlacementSession) -> void:
	if p_session == null or not owns_session(p_session):
		return
	if p_session == _active_session:
		return
	_active_session = p_session
	_configure_input_handler_for_session(p_session)
	# Swap the shared 3D GRID service to this session's selection/preview
	# slot; committed occupancy stays one world for every session.
	if _object_placement_service_3d != null:
		_object_placement_service_3d.use_session(_session_id_for(p_session))
	_place_machine = _get_place_machine_for_session(p_session)
	var states := p_session.get_states() if p_session != null else null
	if states != null and states.mode != null:
		_place_machine.set_mode_state(states.mode)
	if _group != null and states != null:
		_group.swap_active_states(states)
		if _group.brush_coordinator != null:
			_group.brush_coordinator.brush_state = _ensure_brush_state_for_session(p_session)
		if _group.drag_service != null:
			_rebind_drag_service(p_session)
	# Rebind RefundService so this session owns demolish/refund resolution.
	if _group != null and _group.refund_service != null and p_session != null:
		_group.refund_service.bind_session(p_session)
	_sync_brush_terrain_context(p_session)

func _connect_session_terrain_signal(p_session: PlacementSession) -> void:
	_session_registry.ensure_signals(
		p_session,
		_on_session_terrain_selected,
		_on_session_entry_selected,
	)

func _connect_coordinate_mode_signal(p_session: PlacementSession) -> void:
	if p_session == null or _coordinate_mode_callbacks.has(p_session):
		return
	var callback := _on_session_coordinate_mode_changed.bind(p_session)
	p_session.coordinate_mode_changed.connect(callback)
	_coordinate_mode_callbacks[p_session] = callback

func _disconnect_coordinate_mode_signal(p_session: PlacementSession) -> void:
	if p_session == null or not _coordinate_mode_callbacks.has(p_session):
		return
	var callback: Callable = _coordinate_mode_callbacks[p_session]
	if is_instance_valid(p_session) and p_session.coordinate_mode_changed.is_connected(callback):
		p_session.coordinate_mode_changed.disconnect(callback)
	_coordinate_mode_callbacks.erase(p_session)

func _disconnect_all_coordinate_mode_signals() -> void:
	for session in _coordinate_mode_callbacks.keys():
		_disconnect_coordinate_mode_signal(session as PlacementSession)

## Switching modes cancels the abandoned action: leaving placement clears
## selection and live previews (otherwise ghosts freeze on screen and keep
## targeting locked), and leaving MOVE abandons a carried object instead of
## leaving the manipulation copy hanging mid-air.
func _connect_mode_cancel_signal(p_session: PlacementSession) -> void:
	if p_session == null or _mode_cancel_callbacks.has(p_session):
		return
	if p_session.states == null or p_session.states.mode == null:
		return
	var callback := _on_session_mode_changed.bind(p_session)
	p_session.states.mode.mode_changed.connect(callback)
	_mode_cancel_callbacks[p_session] = callback


func _disconnect_mode_cancel_signal(p_session: PlacementSession) -> void:
	if p_session == null or not _mode_cancel_callbacks.has(p_session):
		return
	var callback: Callable = _mode_cancel_callbacks[p_session]
	if is_instance_valid(p_session) and p_session.states != null \
		and p_session.states.mode != null \
		and p_session.states.mode.mode_changed.is_connected(callback):
		p_session.states.mode.mode_changed.disconnect(callback)
	_mode_cancel_callbacks.erase(p_session)


func _disconnect_all_mode_cancel_signals() -> void:
	for session in _mode_cancel_callbacks.keys():
		_disconnect_mode_cancel_signal(session as PlacementSession)


func _on_session_mode_changed(p_mode: PlacementEnums.Mode, p_session: PlacementSession) -> void:
	if p_session == null:
		return
	# A deferred intent belongs to the mode it was captured in. Every mode
	# change drops it, including DEMOLISH -> PLACE: a queued terrain erase
	# must not run once the session is placing (state-machine audit F2).
	_intent_scheduler.discard_session(p_session)
	if not PlacementEnums.is_placement_mode(p_mode):
		_retire().cancel_build_state(p_session)
		_refresh_hover_target_for_session(p_session)
	else:
		# Brush gestures are mode-scoped too: an erase drag or demolish box
		# held in DEMOLISH must not survive into PLACE, where the next press
		# would complete a paint from the erase anchor (audit F3). Scoped to
		# this session's brush state, like cancel_build_state.
		_ensure_brush_state_for_session(p_session).cancel_all()
		# Target lock: entering placement clears any hover target — the
		# placed subject is the target until placement ends.
		if p_session.states != null and p_session.states.targeting != null:
			p_session.states.targeting.target_3d = null
	if p_mode != PlacementEnums.Mode.MOVE:
		_retire().cancel_manipulation(p_session)


## Re-resolves the 3D hover target at the cursor's current cell. Toggling
## into demolish/move/info never moves the mouse, so without this the
## highlight stays stale (usually null, cleared when placement was entered)
## until the cursor crosses a cell boundary. Hover follows the single
## cursor, so only the active session refreshes; a dead pick ray (cursor
## over sky) resolves to null instead of the stale positioner cell. 2D
## sessions feed target via physics and skip this path.
func _refresh_hover_target_for_session(p_session: PlacementSession) -> void:
	if p_session == null or p_session.states == null or p_session.states.targeting == null:
		return
	if not _is_3d_session(p_session):
		return
	var active := _current_session()
	if p_session != active:
		return
	var targeting := p_session.states.targeting
	if targeting.target_map_3d == null or targeting.positioner_3d == null:
		return
	if not targeting.has_live_pick_ray_3d:
		targeting.target_3d = null
		return
	var map := targeting.target_map_3d
	var cell := map.local_to_map(map.to_local(targeting.positioner_3d.global_position))
	targeting.target_3d = _resolve_3d_root_at_cell(p_session, cell)


## Retires every live stroke: the 2D brush drag, the 2D object stroke, and
## the 3D terrain drag. Call after replacing the world under live play
## (save/load restore, level rebuild): anchors captured in the old world
## must not paint into the new one. Selections are kept.
func cancel_all_drags() -> void:
	_retire().cancel_all_drags()


## Switches the active session to terrain painting.
func enter_terrain_mode() -> void:
	_place_machine.enter_terrain()
	_sync_terrain_preview_state()

## Arms terrain painting when the UI selects a terrain and syncs the brush
## context. Empty names are handled by [method HostTerrainDispatch.dispatch].
func _on_session_terrain_selected(terrain_name: StringName, p_session: PlacementSession) -> void:
	if not terrain_name.is_empty():
		_get_place_machine_for_session(p_session).enter_terrain()
		_sync_terrain_preview_state()
		sync_brush_shape_to_terrain(p_session)
	_sync_brush_terrain_context(p_session)

## Placement-mode probe for the null-selection path. Unknown sessions keep
## the historical ROUTER behavior; only a proven non-placement mode IDLEs.
func _session_mode_is_placement(p_session: PlacementSession) -> bool:
	if p_session == null or p_session.states == null or p_session.states.mode == null:
		return true
	return PlacementEnums.is_placement_mode(p_session.states.mode.current)


## Creates the preview for a selected scene_entry and arms OBJECT mode; null
## clears the preview and returns the place machine to ROUTER/IDLE.
func _on_session_entry_selected(p_entry: ScenePlacementEntry, p_session: PlacementSession) -> void:
	_activate_session(p_session)
	var object_service := _object_placement_service_for_session(p_session)
	if p_entry != null and is_instance_valid(p_entry):
		# Object and terrain selection are mutually exclusive.
		if p_session != null:
			p_session.selected_terrain_name = &""
			p_session.selected_terrain_entry = null
			p_session.selected_terrain_palette = null
			_retire().restore_object_layer(p_session)
		if p_session != null and p_session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH:
			if object_service != null:
				object_service.clear_preview()
			# Retire the smooth ghost: the preview tick only moves an existing
			# preview, so it would linger for the previous model.
			_smooth_coordinator_or_create().clear_previews(p_session)
			_get_place_machine_for_session(p_session).enter_object()
			_sync_terrain_preview_state()
			return
		# Brush sync needs no 2D object service (3D GRID owns a scene-side
		# ObjectPlacementService3D), so it runs above the service gates.
		_brush_shape_policy.sync_to_entry(p_entry, p_session)
		var has_object_authority := false
		# The session was activated above, so the shared 3D GRID service has
		# this session's selection/preview slot bound.
		if _is_3d_session(p_session) and _object_placement_service_3d != null:
			_object_placement_service_3d.set_active_entry(p_entry)
			has_object_authority = true
		if object_service != null:
			object_service.create_preview(p_entry)
			has_object_authority = true
		if not has_object_authority:
			return
		_get_place_machine_for_session(p_session).enter_object()
		_sync_terrain_preview_state()
	else:
		# Retire this session's 3D GRID entry (its slot is bound by the
		# activation above) so a semantic deselect cannot leave a 3D
		# ghost/selection armed.
		if _object_placement_service_3d != null:
			_object_placement_service_3d.set_active_entry(null)
		if object_service != null:
			object_service.clear_preview()
		_smooth_coordinator_or_create().clear_previews(p_session)
		var machine := _get_place_machine_for_session(p_session)
		if machine.is_active():
			# A selection clear must never resurrect placement: mode-cancel
			# handlers clear the selection while leaving for MOVE/DEMOLISH/
			# INFO/OFF, and enter_router() would sync the mode back to
			# PLACE, clobbering the mode change that is still emitting.
			if _session_mode_is_placement(p_session):
				machine.enter_router()
			else:
				machine.enter_idle()
		_sync_terrain_preview_state()
		_brush_shape_policy.restore_after_entry(p_session)

## Coerces a stale brush shape when the selected terrain entry restricts
## tools. The brush bar calls this on every refresh so route switches cannot
## strand an unsupported shape behind hidden buttons. See
## [code]HostBrushShapePolicy.sync_to_terrain[/code] for the rule.
func sync_brush_shape_to_terrain(p_session: PlacementSession) -> void:
	_brush_shape_policy.sync_to_terrain(p_session)

## Clears per-session smooth services when leaving SMOOTH mode.
func _on_session_coordinate_mode_changed(p_mode: int, p_session: PlacementSession) -> void:
	if p_session == null:
		return
	if p_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH:
		var object_service := _object_placement_service_for_session(p_session)
		if object_service != null:
			object_service.clear_preview()
		return
	_clear_smooth_services_for_session(p_session)
	if p_session.selected_entry != null:
		_on_session_entry_selected(p_session.selected_entry, p_session)

## Keeps the host-global [TerrainBrushContext] aligned with the active session,
## so split-screen swaps do not reuse the last terrain signal's name.
func _sync_brush_terrain_context(p_session: PlacementSession) -> void:
	if _group == null or _group.brush_coordinator == null or p_session == null:
		return
	var ctx: TerrainBrushContext = _group.brush_coordinator._terrain_context
	if ctx == null:
		return
	ctx.terrain_name = p_session.selected_terrain_name
	ctx.terrain_entry = p_session.selected_terrain_entry
	ctx.terrain_palette = p_session.selected_terrain_palette

func _select_target_map_for_terrain(
	p_session: PlacementSession,
	p_terrain_name: StringName,
) -> void:
	if p_session == null or p_session.states == null or p_session.states.targeting == null:
		return
	var targeting := p_session.states.targeting
	# Stash the object layer when first leaving non-terrain for terrain so
	# object selection can restore it later (owned by the retire
	# collaborator with the rest of the session-retirement state).
	_retire().stash_object_layer(p_session, targeting.target_map)
	# Shared resolver with TerrainPlacementService2D: the preview layer and the
	# paint layer always agree on where this terrain goes.
	targeting.target_map = TerrainLayerRouting.resolve(
		targeting.maps,
		p_session.selected_terrain_entry,
		p_session.selected_terrain_palette,
		p_terrain_name,
		targeting.target_map,
		"GridPlacementHost")


## Returns true when the host owns [param p_session] through the registry.
func owns_session(p_session: PlacementSession) -> bool:
	if p_session == null:
		return false
	# The registry is the live-session authority; it invalidates a default whose
	# controller died. Bypassing it would resurrect stale deferred work.
	return _session_registry.owns_session(p_session)

## Selects an object through the explicit host/session UI contract.
func select_entry_for_session(
	p_session: PlacementSession,
	p_entry: ScenePlacementEntry,
) -> bool:
	if not owns_session(p_session) or not is_instance_valid(p_entry):
		return false
	if p_entry.get_script() == null:
		return false
	_activate_session(p_session)
	if p_session.selected_entry == p_entry:
		_on_session_entry_selected(p_entry, p_session)
	else:
		p_session.selected_entry = p_entry

	var machine := _get_place_machine_for_session(p_session)
	if not machine.is_placing_object():
		return false
	# SMOOTH creates/moves its ghost from the live pointer tick, so successful
	# selection cannot require an already-materialized preview.
	if p_session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH:
		return p_session.selected_entry == p_entry
	# 3D GRID uses the scene-owned projection service instead of the 2D
	# ObjectPlacementService; selection is accepted when this session's slot
	# on that service owns the same entry.
	if _is_3d_session(p_session):
		return (
			_object_placement_service_3d != null
			and _object_placement_service_3d.get_session_id() == _session_id_for(p_session)
			and _object_placement_service_3d.get_active_entry() == p_entry
		)
	var object_service := _object_placement_service_for_session(p_session)
	return object_service != null and is_instance_valid(object_service.get_preview())

## Clears the selected object through the host/session authority boundary.
## This is the semantic "finish placing this object" operation for consumers:
## the session signal drives preview cleanup, UI deselection, brush restoration,
## and the appropriate place-mode transition in one authoritative path.
func deselect_entry_for_session(p_session: PlacementSession) -> bool:
	if not owns_session(p_session):
		return false
	_activate_session(p_session)
	if p_session.selected_entry == null:
		# True no-op for session state: do not knock a terrain-only session out
		# of terrain mode. This session's 3D slot may still hold an
		# out-of-band stale entry, so retire only that mirror.
		if _object_placement_service_3d != null:
			_object_placement_service_3d.set_active_entry(null)
		return true
	p_session.selected_entry = null
	return true

## Single-session convenience wrapper for [method deselect_entry_for_session].
func deselect_entry() -> bool:
	return deselect_entry_for_session(get_session())

## Parks a session in OFF mode and clears its selection: the programmatic
## EXIT_TO_NONE. In-flight drags retire first (the same global abort the Esc
## path runs — a stroke abandoned by the exit must never commit afterwards);
## parking the mode then drives the mode-change cleanup, idles the place
## machine, and clearing the selection drives preview cleanup and brush-shape
## restoration through the deselect path. Unknown sessions are a no-op that
## returns false.
func exit_placement_for_session(p_session: PlacementSession) -> bool:
	return _retire().exit_placement(p_session)

## Selects terrain through the explicit host/session UI contract.
func select_terrain_for_session(
	p_session: PlacementSession,
	p_name: StringName,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
) -> bool:
	if not owns_session(p_session) or p_name.is_empty():
		return false
	_activate_session(p_session)
	p_session.selected_terrain_entry = p_entry
	p_session.selected_terrain_palette = p_palette
	if p_session.selected_entry != null:
		p_session.selected_entry = null
		_brush_shape_policy.restore_after_entry(p_session)
	if p_session.selected_terrain_name == p_name:
		_on_session_terrain_selected(p_name, p_session)
	else:
		p_session.selected_terrain_name = p_name
	_select_target_map_for_terrain(p_session, p_name)
	_refresh_terrain_previews()
	return _get_place_machine_for_session(p_session).is_painting_terrain()

## Opens the route/catalog state for one session and clears active selection.
func enter_place_router_for_session(p_session: PlacementSession) -> bool:
	if not owns_session(p_session):
		return false
	_activate_session(p_session)
	if _group != null and _group.brush_coordinator != null:
		_group.brush_coordinator.cancel_all()
	p_session.selected_entry = null
	_brush_shape_policy.restore_after_entry(p_session)
	p_session.selected_terrain_name = &""
	p_session.selected_terrain_entry = null
	p_session.selected_terrain_palette = null
	_get_place_machine_for_session(p_session).enter_router()
	return true

## Syncs the host-owned brush state after a terrain brush shape change.
## Records the shape as the user's explicit choice so scene_entry selection
## ([method HostBrushShapePolicy.sync_to_entry]) and deselection
## ([method HostBrushShapePolicy.restore_after_entry]) preserve it.
func set_brush_shape_for_session(p_session: PlacementSession, p_shape: int) -> bool:
	if not owns_session(p_session) or _group == null:
		return false
	if not _brush_shape_policy.allowed_for_session(p_session, p_shape):
		PlacementLogger.error(
			"[GridPlacementHost] Brush shape %d is not available for the current selection." % p_shape)
		return false
	_activate_session(p_session)
	_brush_shape_policy.apply(p_session, p_shape)
	p_session.set_meta(&"gp_brush_shape_user_choice", p_shape)
	_refresh_terrain_previews()
	return true


## [param p_session]'s current brush shape ([enum PlacementEnums.ObjectTool]);
## SINGLE when the host does not own the session.
func get_brush_shape_for_session(p_session: PlacementSession) -> int:
	if not owns_session(p_session):
		return PlacementEnums.ObjectTool.SINGLE
	return _ensure_brush_state_for_session(p_session).get_brush_shape()

## [param p_session]'s brush state, or null when the host does not own it.
func get_brush_state_for_session(p_session: PlacementSession) -> BrushState:
	return _ensure_brush_state_for_session(p_session) if owns_session(p_session) else null

## True while [param p_session] is in terrain painting.
func is_painting_terrain_for_session(p_session: PlacementSession) -> bool:
	return (
		owns_session(p_session)
		and _get_place_machine_for_session(p_session).is_painting_terrain()
	)

## Makes [param p_session] the input session and returns the terrain service
## bound to it, or null when the host does not own the session.
func get_terrain_service_for_session(p_session: PlacementSession) -> TerrainServiceContract:
	if not owns_session(p_session):
		return null
	_activate_session(p_session)
	return _group.terrain_service if _group != null else null

## Returns terrain ghost cells for one explicit session. [TerrainPreview] uses
## this rather than reading the brush coordinator or selection mirrors.
func get_terrain_preview_cells_for_session(
	p_session: PlacementSession,
	p_target_map: TileMapLayer,
	p_terrain_name: StringName,
) -> Array[Vector2i]:
	if (
		not owns_session(p_session)
		or p_target_map == null
		or p_terrain_name.is_empty()
		or p_session.states == null
		or p_session.states.targeting == null
	):
		return []
	var positioner: Node2D = p_session.states.targeting.positioner
	if positioner == null:
		return []
	var state := _ensure_brush_state_for_session(p_session)
	var current_cell := p_target_map.local_to_map(p_target_map.to_local(positioner.global_position))
	var max_cells := _max_brush_cells()
	if state.is_pending():
		return state.get_pending_cells()
	if state.is_terrain_dragging():
		# Over-budget drags show no preview, not a capped prefix the commit would refuse.
		var tile_shape: int = TileSet.TILE_SHAPE_SQUARE
		if p_target_map.tile_set != null:
			tile_shape = p_target_map.tile_set.tile_shape
		var estimate: int = BrushShapeGenerator.estimate_cell_count(
			state.get_brush_shape(), state.get_drag_start(), current_cell, tile_shape)
		if estimate > max_cells:
			return []
	if state.get_brush_shape() == PlacementEnums.ObjectTool.FLOOD_FILL:
		return BrushShapeGenerator.generate(
			PlacementEnums.ObjectTool.FLOOD_FILL,
			current_cell,
			current_cell,
			p_target_map,
			BrushShapeGenerator.FloodFillMode.SAME_TERRAIN,
			Rect2i(),
			-1,
			max_cells,
		)
	if not state.is_terrain_dragging():
		return [current_cell]
	return BrushShapeGenerator.generate(
		state.get_brush_shape(),
		state.get_drag_start(),
		current_cell,
		p_target_map,
		BrushShapeGenerator.FloodFillMode.SAME_TERRAIN,
		Rect2i(),
		-1,
		max_cells,
	)

## Single-session convenience wrapper.
func set_brush_shape(p_shape: int) -> void:
	set_brush_shape_for_session(get_session(), p_shape)

## Delegates to the service group.
func get_terrain_service() -> TerrainServiceContract:
	return _group.terrain_service if _group else null

## Delegates to the service group.
func get_manipulation_service() -> ManipulationServiceContract:
	return _group.manipulation_service if _group else null

## Delegates to the service group.
func get_grid_targeting_service() -> TargetingServiceContract:
	return _group.grid_targeting_service if _group else null

## Delegates to the service group.
func get_brush_coordinator() -> BrushCoordinator:
	return _group.brush_coordinator if _group else null

## Delegates to the service group.
func get_refund_service() -> RefundService:
	return _group.refund_service if _group else null

## Delegates to the service group.
func get_drag_service() -> DragService:
	return _group.drag_service if _group else null

## Delegates to the service group.
func get_object_placement_service() -> ObjectPlacementService:
	var session := get_session()
	return _object_placement_service_for_session(session)

func _object_placement_service_for_session(p_session: PlacementSession) -> ObjectPlacementService:
	if _group == null:
		return null
	var service := _group.get_object_placement_service_for_session(p_session)
	if service != null:
		service.set_world_registry(get_placement_world_registry())
		_surface_preview.bind_to_service(service)
		service.set_preview_diagnostic_sink(
			record_preview_diagnostic.bind(p_session))
	return service

## Owns the drag-build input tick; supersedes legacy demo wrapper nodes.
func _input(event: InputEvent) -> void:
	if not is_ready() or _group == null or _group.drag_service == null:
		return
	var event_session := _resolve_session_for_device(event.device)
	if event_session != null:
		_activate_session(event_session)
	_group.drag_service.tick_input(event)

## Owns the drag-build physics tick and drains deferred intents.
func _physics_process(delta: float) -> void:
	if not is_ready() or _group == null:
		return
	_flush_pending_physics_intent()
	if _group.drag_service != null:
		_group.drag_service.tick_physics(delta)
	_tick_demolish_box()
	_tick_smooth_preview()
	_tick_surface_preview()

func _process(_delta: float) -> void:
	if not is_ready() or _group == null:
		return
	_tick_grid_preview_3d()
	_tick_terrain_paint_drag_3d()
	_publish_3d_preview_ghost()

## Announces the 3D ghost as the session's building preview, so the consumers
## that watch [member PlacementState.preview] (the target informer, a consumer
## reading the piece being placed) see it in 3D too. `ObjectPlacementService`
## writes that state field itself; the 3D service keeps its ghost private, so
## without this the field stayed null for the whole 3D placement.
##
## A hidden ghost publishes null: [method clear_preview] hides rather than
## frees it, and a consumer must not describe a piece that is not on the grid.
## Span drags draw pooled ghosts instead of this one and stay unpublished.
func _publish_3d_preview_ghost() -> void:
	var session := get_session()
	if session == null or not _is_3d_session(session) or _object_placement_service_3d == null:
		return
	var building := session.get_states().building
	if building == null:
		return
	var ghost := _object_placement_service_3d.get_preview_ghost()
	building.preview = ghost if ghost != null and ghost.visible else null
	if building.preview != null:
		_last_preview_seat = {
			"preview_cell": get_positioner_cell_3d(),
			"preview_transform": ghost.global_transform,
		}

## 3D terrain paint stroke: held-drag painting and the 3D terrain intent
## dispatch. See host_terrain_paint_3d.gd for the stroke state they share.
const HostTerrainPaint3D = preload("res://addons/grid_placement/systems/host/host_terrain_paint_3d.gd")

var _terrain_paint_3d := HostTerrainPaint3D.new(self)

## Terrain intent routing (2D brush, single-cell place and demolish). The
## 3D drag intents reach [member _terrain_paint_3d]. See host_terrain_dispatch.gd.
const HostTerrainDispatch = preload("res://addons/grid_placement/systems/host/host_terrain_dispatch.gd")

var _terrain_dispatch := HostTerrainDispatch.new(self)

## Paints new cells while the 3D single-brush terrain stroke is held. Called
## every frame from [method _process]; the stroke logic lives in
## [method HostTerrainPaint3D.tick].
func _tick_terrain_paint_drag_3d() -> void:
	_terrain_paint_3d.tick()

## Keeps the 3D GRID preview on the pointer's cell. The service's ghost and
## preview cell otherwise update only at commit, so a zero-code scene has no
## live ghost and the indicator reads a stale cell. A cell a consumer cleared
## stays clear here: the tick must not re-pose it every frame. While an object
## span drag is open, ghosts every candidate cell instead.
func _tick_grid_preview_3d() -> void:
	var session := get_session()
	if session == null or not _is_3d_session(session):
		return
	if session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH:
		return
	var brush_state := _ensure_brush_state_for_session(session)
	if brush_state.is_object_line_dragging():
		if _object_placement_service_3d == null:
			return
		var fill := ObjectFillSpan3D.new(_object_placement_service_3d)
		fill.brush_shape = brush_state.get_brush_shape()
		fill.start_cell = brush_state.get_object_line_drag_start_3d()
		fill.end_cell = get_positioner_cell_3d()
		fill.max_cells = _max_object_drag_placements()
		var cells := fill.cells()
		if cells.is_empty():
			_object_placement_service_3d.clear_preview()
		else:
			fill.preview_cells(cells)
		return
	if session.selected_entry == null or _object_placement_service_3d == null:
		return
	var machine := _get_place_machine_for_session(session)
	if machine == null or not machine.is_placing_object():
		return
	# Socket picks belong to the scene integration; spans already have their
	# complete service projection. Neither is a CELL hover to overwrite.
	var entry := _object_placement_service_3d.get_active_entry()
	if entry == null or entry.is_grid_socket_mount() or _object_placement_service_3d.is_span_preview_active():
		return
	_object_placement_service_3d.tick_preview_cell(get_positioner_cell_3d())

## Moves the SMOOTH ghost preview with the positioner before commit; leaves it
## untouched in other modes (commit/cleanup own those transitions).
func _tick_smooth_preview() -> void:
	var session := get_session()
	_smooth_coordinator_or_create().tick_preview(session)

## Seats the 2D live preview on its SURFACE socket each physics frame
## (see [HostSurfacePreview2D]).
func _tick_surface_preview() -> void:
	_surface_preview.tick_preview()

## The host's single [code]_unhandled_input[/code] entry point: resolves the
## intent through [PlacementInputHandler] and dispatches it. A grep for
## `_unhandled_input` across the addon source must return exactly one hit.
func _unhandled_input(event: InputEvent) -> void:
	if not is_ready():
		return
	# Resolve the acting controller's session per device, falling back to the
	# first registered session or the default _session.
	var session := _resolve_session_for_device(event.device)
	if session == null:
		return
	_activate_session(session)
	var states := session.get_states()
	# The 3D positioner publishes a sky/void miss before this same mouse
	# press reaches the host. Do not reinterpret it as an action at the
	# positioner's still-cached cell.
	var targeting = states.targeting
	if _is_3d_session(session) and targeting != null \
			and targeting.last_click_missed_3d \
			and event is InputEventMouseButton \
			and _input_handler.is_confirm_pressed(event):
		# Preserve the exact pre-dispatch cause in the existing result surface;
		# this click must not inherit an older successful or rejected dispatch.
		_last_dispatch_result_value = HostDispatchResult.empty(
			HostDispatchResult.NoDispatchReason.TARGET_MISSED_3D
		)
		targeting.last_click_missed_3d = false
		return

	# Re-bind the positioner to the active session's targeting state. The
	# positioner is configured once at scene load with the fallback session, so
	# without this it writes cells against the stale map while the bounds rule
	# reads the active one (gbd-s-valid-map-area-regression).
	if _is_3d_session(session):
		var pos_3d := states.targeting.positioner_3d as GridPositioner3D
		if is_instance_valid(pos_3d):
			pos_3d.set_targeting_state(states.targeting)
	elif is_instance_valid(states.targeting.positioner):
		var pos: GridPositioner2D = states.targeting.positioner
		pos.set_targeting_state(states.targeting)

	var has_entry: bool = session != null and session.selected_entry != null
	var has_terrain: bool = session != null and not session.selected_terrain_name.is_empty()
	var mode: int = states.mode.current if states and states.mode else PlacementEnums.Mode.OFF
	# A demolish click goes to the object under the cursor first; a terrain
	# left selected in the palette only decides the click over bare ground.
	if has_terrain and mode == PlacementEnums.Mode.DEMOLISH \
			and _manipulation_dispatch_bridge().hovers_demolish_object(session):
		has_terrain = false

	var manip_settings := _get_manipulation_settings()
	var demolish_box_enabled := manip_settings != null and manip_settings.demolish_drag_box_enabled
	# Session brush state: the registry state exists for every session and
	# is the same object the (2D-only) coordinator shares, so 2D intent
	# mapping is unchanged while coordinator-less 3D sessions can drag.
	var intent: PlacementInputHandler.InputIntent = _input_handler.resolve(
		event,
		_ensure_brush_state_for_session(session),
		has_entry,
		has_terrain,
		mode,
		demolish_box_enabled,
	)
	if intent == PlacementInputHandler.InputIntent.NONE:
		# Only a confirm event is an attempted user action; unrelated input that
		# resolves to NONE must not erase the last dispatched result.
		if _input_handler.is_confirm_pressed(event):
			_last_dispatch_result_value = HostDispatchResult.empty(
				_confirm_no_dispatch_reason(session, has_entry, has_terrain)
			)
		# With nothing to place the handler returns NONE; the host owns the
		# recovery so confirm still leaves placement mode cleanly.
		if _place_machine.is_active() and _input_handler.is_confirm_pressed(event):
			_retire().cancel_all_drags()
			_place_machine.enter_idle()
		return

	_match_dispatch(intent, event, true, "unhandled_input")

## Names why a confirm that resolved no intent was dropped, so a swallowed
## click is not reported as one undifferentiated "input_resolved_none".
##
## Only the causes this seam can observe are named; anything else stays
## [constant HostDispatchResult.NoDispatchReason.INPUT_RESOLVED_NONE] rather
## than being guessed. A higher-detail cause is not reachable here: with a
## selection in an active mode the mapper returns a real intent, and whatever
## refuses it then is a genuine dispatch result. A UI-consumed gesture never
## reaches this seam; the positioner reports it through
## [method record_ui_consumed_gesture].
func _confirm_no_dispatch_reason(
	p_session: PlacementSession,
	p_has_entry: bool,
	p_has_terrain: bool,
) -> HostDispatchResult.NoDispatchReason:
	var states := p_session.get_states() if p_session != null else null
	var mode: int = states.mode.current if states != null and states.mode != null else PlacementEnums.Mode.OFF
	# A MOVE or DEMOLISH confirm resolves to a manipulation intent, so a drop
	# there came from something other than "no mode is active".
	if mode != PlacementEnums.Mode.MOVE and mode != PlacementEnums.Mode.DEMOLISH \
			and not PlacementEnums.is_placement_mode(mode):
		return HostDispatchResult.NoDispatchReason.WRONG_MODE
	if not p_has_entry and not p_has_terrain:
		return HostDispatchResult.NoDispatchReason.NO_SELECTION
	return HostDispatchResult.NoDispatchReason.INPUT_RESOLVED_NONE


## Routes a resolved intent to its service method. Terrain, brush, object, and
## manipulation intents all pass through the host.
## [param p_delivery_route] is the seam the gesture arrived on, recorded on the
## attempt so a script or test call is not mistaken for delivered input.
func _match_dispatch(
	intent: PlacementInputHandler.InputIntent,
	_event: InputEvent,
	p_defer_terrain_to_physics: bool = false,
	p_delivery_route: String = "direct_call",
) -> void:
	# Reset without emitting: the previous dispatch already terminalized on the
	# bus, and a reset is not itself a dispatch outcome.
	_last_dispatch_result_value = HostDispatchResult.empty()
	var session := _current_session()
	# The preview and the hover pick belong to this attempt and are gone once it
	# commits, so they are read before the dispatch, not reconstructed after.
	_attempt_origin = PlacementAttemptTrace.origin_before(self, session, p_delivery_route)
	_heal_missing_dep_flags(session)
	if intent == PlacementInputHandler.InputIntent.NONE:
		_last_dispatch_result_value = HostDispatchResult.empty(
			HostDispatchResult.NoDispatchReason.INPUT_RESOLVED_NONE
		)
		return

	if _PLACE_INTENT_PHYSICS.has(intent):
		if p_defer_terrain_to_physics:
			_intent_scheduler.enqueue(_capture_deferred_intent(intent, session))
		else:
			_dispatch_intent(intent)
		return

	if not _intent_router_or_create().route(intent, session, p_defer_terrain_to_physics):
		var message := "[GridPlacementHost] Unhandled intent: %d" % intent
		# An unmapped intent is a routing gap, not a silent no-op: the router
		# contract says it "cannot disappear". Report it at the default level
		# and record the outcome, so the dispatch result, the bus and the
		# structured event all show that the intent was dropped.
		PlacementLogger.warn(message)
		_last_dispatch_result = HostDispatchResult.from_report(
			_failure_report(
				message,
				PlacementEnums.Action.PLACE,
				{},
				PlacementLifecycleResult.REASON_UNSUPPORTED_OPERATION))
	_log_debug_dispatch(intent, session)

## Click telemetry controlled by the shared MOUSE_INPUT logging category. One
## line pairs the input cell, resolved terrain target, dispatch intent, and
## resulting dispatch report so a recorded click can be audited end to end.
func _log_debug_dispatch(p_intent: int, p_session: PlacementSession) -> void:
	if p_session == null or p_session.states == null or p_session.states.targeting == null:
		return
	var positioner_node: Node = p_session.states.targeting.positioner_3d
	if positioner_node is not GridPositioner3D:
		return
	var positioner := positioner_node as GridPositioner3D
	var debug_settings := p_session.get_debug_settings()
	if debug_settings == null or not debug_settings.is_grid_positioner_logging_enabled(
			PlacementDebugSettings.GridPositionerLogMode.MOUSE_INPUT):
		return
	var evidence := {
		"intent": p_intent,
		"positioner_cell": get_positioner_cell_3d(),
		"terrain_target": positioner.get_terrain_target_cell_3d(),
		"result": str(_last_dispatch_result_value),
	}
	PlacementLogger.verbose("[GridPlacementHost] dispatch %s" % str(evidence))


## Intent-to-handler routing (see host_intent_router.gd). Extracted to keep
## this hotspot under its line ceiling; the host stays the input facade and
## wires one closure per intent, so the router owns the mapping and nothing
## else. Exactly one _unhandled_input entry point stays here.
const HostIntentRouter = preload("res://addons/grid_placement/systems/host/host_intent_router.gd")

var _intent_router: HostIntentRouter

func _intent_router_or_create() -> HostIntentRouter:
	if _intent_router == null:
		_intent_router = HostIntentRouter.new(_routed_intent_handlers())
	return _intent_router

## One closure per routed intent. Every handler takes the same arguments so
## the router dispatches a uniform call; each closure binds the constants and
## the target method its own intent needs.
func _routed_intent_handlers() -> Dictionary:
	return {
		PlacementInputHandler.InputIntent.TOGGLE_BUILD_MODE:
			func(_session: PlacementSession, _defer: bool) -> void:
				if _place_machine.is_active():
					_place_machine.enter_idle()
				else:
					_place_machine.enter_router(),
		PlacementInputHandler.InputIntent.ENTER_PLACE_ROUTER:
			func(session: PlacementSession, _defer: bool) -> void:
				enter_place_router_for_session(session),
		PlacementInputHandler.InputIntent.EXIT_TO_NONE:
			func(session: PlacementSession, _defer: bool) -> void:
				_retire().exit_placement(session),
		PlacementInputHandler.InputIntent.START_OBJECT_LINE:
			func(session: PlacementSession, defer_to_physics: bool) -> void:
				_start_object_line(session, defer_to_physics),
		PlacementInputHandler.InputIntent.PLACE_SINGLE_OBJECT:
			func(_session: PlacementSession, _defer: bool) -> void:
				_dispatch_object_placement(),
		PlacementInputHandler.InputIntent.TOGGLE_DEMOLISH_MODE:
			func(_session: PlacementSession, _defer: bool) -> void:
				_toggle_mode(PlacementEnums.Mode.DEMOLISH),
		PlacementInputHandler.InputIntent.TOGGLE_MOVE_MODE:
			func(_session: PlacementSession, _defer: bool) -> void:
				_toggle_mode(PlacementEnums.Mode.MOVE),
		PlacementInputHandler.InputIntent.TOGGLE_INFO_MODE:
			func(_session: PlacementSession, _defer: bool) -> void:
				_toggle_mode(PlacementEnums.Mode.INFO),
		PlacementInputHandler.InputIntent.ROTATE_RIGHT:
			func(session: PlacementSession, _defer: bool) -> void:
				_dispatch_rotate(session, true),
		PlacementInputHandler.InputIntent.ROTATE_LEFT:
			func(session: PlacementSession, _defer: bool) -> void:
				_dispatch_rotate(session, false),
		PlacementInputHandler.InputIntent.FLIP_HORIZONTAL:
			func(session: PlacementSession, _defer: bool) -> void:
				_dispatch_flip(session, true),
		PlacementInputHandler.InputIntent.FLIP_VERTICAL:
			func(session: PlacementSession, _defer: bool) -> void:
				_dispatch_flip(session, false),
		PlacementInputHandler.InputIntent.CONFIRM_MANIPULATION:
			func(_session: PlacementSession, _defer: bool) -> void:
				_dispatch_manipulation_confirm(),
		PlacementInputHandler.InputIntent.START_DEMOLISH_BOX:
			func(_session: PlacementSession, _defer: bool) -> void:
				_manipulation_dispatch_bridge().start_demolish_box(),
		PlacementInputHandler.InputIntent.COMPLETE_DEMOLISH_BOX:
			func(_session: PlacementSession, _defer: bool) -> void:
				_manipulation_dispatch_bridge().complete_demolish_box(),
		PlacementInputHandler.InputIntent.CANCEL_ACTIVE_DRAG:
			func(_session: PlacementSession, _defer: bool) -> void:
				_manipulation_dispatch_bridge().cancel_active_drag(),
		PlacementInputHandler.InputIntent.EYEDROPPER:
			func(_session: PlacementSession, _defer: bool) -> void:
				_eyedropper_dispatch_bridge().eyedrop(),
	}


## Eyedropper collaborator. Created on first use so the host stays the
## single input facade and the pipette costs nothing until it is pressed.
const HostEyedropperDispatch = preload("res://addons/grid_placement/systems/host/host_eyedropper_dispatch.gd")

var _eyedropper_dispatch: HostEyedropperDispatch


func _eyedropper_dispatch_bridge() -> HostEyedropperDispatch:
	if _eyedropper_dispatch == null:
		_eyedropper_dispatch = HostEyedropperDispatch.new(self)
	return _eyedropper_dispatch


## START_OBJECT_LINE: anchors a line/rectangle drag when the scene_entry opts
## into the current brush shape, else falls back to a single place.
func _start_object_line(p_session: PlacementSession, p_defer_to_physics: bool) -> void:
	if _abort_if_targeting_precondition_failed(p_session, PlacementEnums.Action.PLACE):
		return
	var scene_entry: ScenePlacementEntry = p_session.selected_entry if p_session else null
	var brush_shape: int = _ensure_brush_state_for_session(p_session).get_brush_shape() \
		if p_session != null else PlacementEnums.ObjectTool.SINGLE
	if scene_entry == null or not scene_entry.resolve_object_tools().has(brush_shape):
		# An explicit multi-cell press that the entry does not offer is an
		# illegal selection: report it instead of silently placing one cell.
		if brush_shape != PlacementEnums.ObjectTool.SINGLE and _is_3d_session(p_session):
			_fail_dispatch(
				"Object brush shape %d is not available for %s." % [
					brush_shape,
					scene_entry.display_name if scene_entry != null else "the selection"],
				PlacementEnums.Action.PLACE, p_session)
			return
		# The selected scene entry does not offer this shape; place one object.
		# Defer it when needed so the collision cache is fresh.
		if p_defer_to_physics:
			_intent_scheduler.enqueue(_capture_deferred_intent(
				PlacementInputHandler.InputIntent.PLACE_SINGLE_OBJECT, p_session))
		else:
			_dispatch_object_placement()
	elif _is_3d_session(p_session):
		_ensure_brush_state_for_session(p_session).start_object_line_drag_3d(
			get_positioner_cell_3d())
		_retire_drag_stroke()
	elif _group and _group.brush_coordinator:
		_group.brush_coordinator.start_object_line_drag(get_positioner_cell())
		# The confirm press also started a DragService stroke
		# (host._input ticks before _unhandled_input dispatches);
		# retire it so per-tile DRAG immediates cannot race the
		# anchored line/rectangle, which commits on release.
		_retire_drag_stroke()
	else:
		_fail_developer(
			"Object line placement is unavailable: no brush coordinator for this session.",
			PlacementEnums.Action.PLACE)


## Rotates the smooth preview, the grid preview, or the manipulated object,
## in that order of precedence.
func _dispatch_rotate(p_session: PlacementSession, p_clockwise: bool) -> void:
	# Smooth previews go to their dimension service; grid previews use the
	# shared transform collaborator.
	if _smooth_coordinator_or_create().smooth_preview_applies(p_session):
		_smooth_coordinator_or_create().dispatch_preview_rotate(p_session, p_clockwise)
	elif PlacementPreviewTransform.applies(p_session, _is_3d_session(p_session)):
		PlacementPreviewTransform.apply_rotation(p_session, _get_manipulation_settings(), p_clockwise)
	else:
		_dispatch_manipulation_rotate(p_clockwise)


## Flips the grid preview, or the manipulated object.
func _dispatch_flip(p_session: PlacementSession, p_horizontal: bool) -> void:
	if PlacementPreviewTransform.applies(p_session, _is_3d_session(p_session)):
		PlacementPreviewTransform.apply_flip(p_session, _get_manipulation_settings(), p_horizontal)
	else:
		_dispatch_manipulation_flip(p_horizontal)

func _flush_pending_physics_intent() -> void:
	_intent_scheduler.flush(_dispatch_deferred_intent)


## Rejects work for an unregistered session before activating or restoring it.
func _dispatch_deferred_intent(p_deferred: PlacementIntentScheduler.DeferredIntent) -> void:
	var session: PlacementSession = p_deferred.session
	if not owns_session(session):
		return
	if _active_session != session:
		_activate_session(session)
	_restore_commit_cell(p_deferred)
	_dispatch_intent(p_deferred.intent)


## Captures session, intent, and dimensional destination at input time.
func _capture_deferred_intent(p_intent: int, p_session: PlacementSession) -> PlacementIntentScheduler.DeferredIntent:
	var deferred := PlacementIntentScheduler.DeferredIntent.new(p_intent, p_session)
	if p_session == null or p_session.states == null or p_session.states.targeting == null:
		return deferred
	deferred.has_cell = true
	if _is_3d_session(p_session):
		deferred.dimensions = Dimensions.DIMENSIONS_3D
		deferred.cell_3d = get_positioner_cell_3d()
	else:
		deferred.cell_2d = get_positioner_cell()
	return deferred


## Restores the input-time destination; uncaptured producers keep the live cell.
func _restore_commit_cell(p_deferred: PlacementIntentScheduler.DeferredIntent) -> void:
	var session: PlacementSession = p_deferred.session
	if not p_deferred.has_cell or session == null or session.states == null:
		return
	var targeting: GridTargetingState = session.states.targeting
	if targeting == null:
		return
	if p_deferred.dimensions == Dimensions.DIMENSIONS_3D:
		if targeting.positioner_3d is GridPositioner3D:
			(targeting.positioner_3d as GridPositioner3D).restore_cell(p_deferred.cell_3d)
		elif targeting.positioner_3d != null and targeting.target_map_3d != null:
			PlacementPositioning3DUtils.move_to_tile_center(
				targeting.positioner_3d, p_deferred.cell_3d, targeting.target_map_3d)
	elif targeting.positioner != null and targeting.target_map != null:
		targeting.positioner.global_position = targeting.target_map.to_global(
			targeting.target_map.map_to_local(p_deferred.cell_2d))


## Routes a deferred physics-frame intent to its service method; object and
## terrain intents drain from the same queue (gbd-542) for a fresh cache.
func _dispatch_intent(p_intent: int) -> void:
	_sync_brush_cell_cap()
	if p_intent == PlacementInputHandler.InputIntent.PLACE_SINGLE_OBJECT:
		_dispatch_object_placement()
	elif (
		p_intent == PlacementInputHandler.InputIntent.COMPLETE_OBJECT_LINE
		or p_intent == PlacementInputHandler.InputIntent.COMPLETE_OBJECT_LINE_PRESS
	):
		_dispatch_object_line_complete()
	else:
		_terrain_dispatch.dispatch(p_intent)

## Brush cell cap from [member PlacementSettings.max_terrain_brush_cells],
## clamped to the runtime ceiling.
func _max_brush_cells() -> int:
	var cap: int = DEFAULT_MAX_BRUSH_CELLS
	var settings := get_settings()
	if settings != null and settings.building != null:
		cap = settings.building.max_terrain_brush_cells
	return clampi(cap, 1, BrushShapeGenerator.MAX_BRUSH_CELLS)

## Object-drag placement budget from
## [member PlacementSettings.max_object_drag_placements], clamped to the
## runtime ceiling. The effective per-gesture cap divides this by the
## dragged entry's footprint tile count.
func _max_object_drag_placements() -> int:
	var cap: int = BrushShapeGenerator.DEFAULT_OBJECT_DRAG_PLACEMENTS
	var settings := get_settings()
	if settings != null and settings.building != null \
		and "max_object_drag_placements" in settings.building:
		cap = settings.building.max_object_drag_placements
	return clampi(cap, 1, BrushShapeGenerator.MAX_BRUSH_CELLS)

## Pushes the brush-cell cap onto the active coordinator and terrain service.
func _sync_brush_cell_cap() -> void:
	if _group == null:
		return
	if _group.brush_coordinator != null:
		_group.brush_coordinator.max_brush_cells = _max_brush_cells()
	if _group.terrain_service != null:
		_group.terrain_service.max_brush_cells = _max_brush_cells()
		# The 2D terrain rules ask the committed-world registry what occupies a
		# cell when the physics space cannot be read yet (#1886). The service is
		# scene-free, so it cannot find the registry itself.
		if _group.terrain_service is TerrainPlacementService2D:
			(_group.terrain_service as TerrainPlacementService2D).set_world_registry_2d(
				get_placement_world_registry())

## Stops any in-flight DragService stroke. The anchored object line/rectangle
## gesture owns its press-to-commit span, so the stroke the confirm press
## started must not emit per-tile DRAG immediates mid-gesture (nor a fresh
## stroke started by a second-press commit).
func _retire_drag_stroke() -> void:
	if _group != null and _group.drag_service != null:
		_group.drag_service.stop_drag()

## Commits an object LINE/rectangle drag (see host_object_shape_commit.gd).
const HostObjectShapeCommit = preload("res://addons/grid_placement/systems/host/host_object_shape_commit.gd")

var _object_shape_commit: HostObjectShapeCommit

## 3D object span commit (LINE / RECTANGLE drag released on the GRID). See
## host_object_span_commit_3d.gd.
const HostObjectSpanCommit3D = preload("res://addons/grid_placement/systems/host/host_object_span_commit_3d.gd")

var _object_span_commit_3d := HostObjectSpanCommit3D.new(self)

func _dispatch_object_line_complete() -> void:
	var session := _current_session()
	# A release commits objects too, so it runs the same placer precondition as
	# a press. Without this check the 3D span path committed a drag while an
	# enabled rule that needs a player was unanswered.
	if session != null and not _owner_is_present(session):
		_ensure_brush_state_for_session(session).complete_object_line_drag()
		_fail_missing_dep(
			session,
			HostDependencyHealth.MISSING_DEP_OWNER,
			HostDependencyHealth.missing_placer_message(session.placer_requirement()),
			PlacementEnums.Action.PLACE)
		return
	if session != null and _is_3d_session(session):
		_object_span_commit_3d.complete_line(session)
		return
	if _object_shape_commit == null:
		_object_shape_commit = HostObjectShapeCommit.new(self)
	_object_shape_commit.complete_line()


## Returns the host's manipulation settings.
func _get_manipulation_settings() -> ManipulationSettings:
	var settings := get_settings()
	return settings.manipulation if settings else null

## Short-circuits dispatch when targeting preconditions fail; sets
## [_last_dispatch_result] and returns true when the caller must abort.
func _abort_if_targeting_precondition_failed(
	p_session: PlacementSession,
	p_action: PlacementEnums.Action
) -> bool:
	var is_3d := _is_3d_session(p_session)
	var issue := _dependency_health.precondition_issue(p_session, is_3d)
	if issue.is_empty():
		return false
	_fail_missing_dep(p_session, _dependency_health.missing_dep_kind(p_session, is_3d), issue, p_action)
	return true

## Recomputes per-session dependency flags from a typed snapshot.
func _heal_missing_dep_flags(p_session: PlacementSession) -> void:
	if p_session == null or p_session.states == null:
		return
	var states := p_session.states
	var snap := HostDependencyHealth.HostDependencySnapshot.new()
	snap.is_3d = _is_3d_session(p_session)
	snap.has_targeting = states.targeting != null
	if states.targeting != null:
		var targeting := states.targeting
		if snap.is_3d:
			snap.has_target_map = targeting.target_map_3d != null
			snap.has_positioner = is_instance_valid(targeting.positioner_3d)
		else:
			snap.has_target_map = targeting.target_map != null
			snap.has_positioner = is_instance_valid(targeting.positioner)
	snap.has_selected_terrain = not p_session.selected_terrain_name.is_empty()
	snap.has_selected_entry = p_session.selected_entry != null
	snap.has_placement_state = states.building != null
	if states.building != null:
		snap.has_owner = _owner_is_present(p_session)
		snap.has_placed_parent = is_instance_valid(states.building.placed_parent)
	snap.has_manipulation = states.manipulation != null
	if states.manipulation != null:
		snap.has_manipulation_target = states.manipulation.data != null or states.manipulation.active_manipulatable != null
	if _group != null:
		snap.has_object_service = _object_placement_service_for_session(p_session) != null
		snap.has_manipulation_service = _group.manipulation_service != null
	_dependency_health.heal(p_session, snap)

func _current_session() -> PlacementSession:
	return get_session()


## Records a missing-dependency rejection. Only dependencies the player can act
## on (nothing selected, nothing under the box) are announced to the action log.
## Wiring and setup gaps stay out of it: the health service already writes them
## to the developer log, so the player-facing log never shows them.
## An unconfigured host has no health service to record through, so it fails
## closed with a plain report carrying the same message instead of crashing.
func _fail_missing_dep(
	p_session: PlacementSession,
	p_dep_kind: StringName,
	p_message: String,
	p_action: PlacementEnums.Action,
) -> void:
	var report: PlacementReport = _failure_report(p_message, p_action) if _dependency_health == null \
		else _dependency_health.report_missing_dep(p_session, p_dep_kind, p_message, p_action)
	_last_dispatch_result = HostDispatchResult.from_report(report)
	if not HostDependencyHealth.is_player_visible(p_dep_kind):
		return
	HostDispatchFailureAnnouncer.announce(p_session, report, p_message, p_action)

## Records a developer-only rejection: wiring that the host cannot run without.
## The detail goes to the developer log, and the action log gets nothing.
func _fail_developer(p_message: String, p_action: PlacementEnums.Action) -> void:
	PlacementLogger.error("[GridPlacementHost] " + p_message)
	_last_dispatch_result = HostDispatchResult.from_report(_failure_report(p_message, p_action))


## Records and announces a host rejection.
func _fail_dispatch(
	p_message: String,
	p_action: PlacementEnums.Action,
	p_session: PlacementSession = null,
) -> void:
	var report := _failure_report(p_message, p_action)
	_last_dispatch_result = HostDispatchResult.from_report(report)
	var session := p_session if p_session != null else _current_session()
	HostDispatchFailureAnnouncer.announce(session, report, p_message, p_action)


func _owner_is_present(p_session: PlacementSession) -> bool:
	if p_session == null:
		return false
	# 6.3: the placer is optional. The session binding wins; with none set,
	# placement stays actor-free unless an enabled rule needs a player.
	if p_session.get_placer_root() != null:
		return true
	return p_session.get_placer_requiring_rule() == null

func _failure_report(
	p_message: String,
	p_action: PlacementEnums.Action,
	p_correlation_context: Dictionary = {},
	p_reason: StringName = PlacementLifecycleResult.REASON_MISSING_DEPENDENCY,
	p_attempt_id: StringName = &"",
) -> PlacementReport:
	var report := PlacementReport.new(null, null, null, p_action)
	report.add_issue(p_message)
	var active_session := _current_session()
	if active_session != null:
		report.placer_root = active_session.get_placer_root()
	var attempt_id: StringName = p_attempt_id
	if attempt_id == &"":
		var allocator := get_lifecycle_allocator()
		if allocator != null:
			attempt_id = allocator.reserve_attempt_id()
	var lifecycle := PlacementLifecycleResult.new(
		PlacementLifecycleResult.OP_COMMIT, attempt_id, p_correlation_context.duplicate(true))
	lifecycle.world_id = get_placement_world_id()
	lifecycle.session_id = _session_id_for(active_session)
	lifecycle.reject(p_reason)
	report.set_lifecycle_result(lifecycle)
	return report

## Returns the positioner cell in the active target map, or Vector2i.ZERO.
func get_positioner_cell() -> Vector2i:
	var session := _current_session()
	if session == null or session.states == null:
		return Vector2i.ZERO
	var targeting := session.states.targeting
	if targeting == null:
		return Vector2i.ZERO
	var target_map := targeting.target_map
	var positioner := targeting.positioner
	if target_map == null or positioner == null:
		return Vector2i.ZERO
	return target_map.local_to_map(target_map.to_local(positioner.global_position))

## 3D mirror of [method get_positioner_cell].
func get_positioner_cell_3d() -> Vector3i:
	var session := _current_session()
	if session == null or session.states == null:
		return Vector3i.ZERO
	var targeting := session.states.targeting
	if targeting == null:
		return Vector3i.ZERO
	var target_map := targeting.target_map_3d
	var positioner := targeting.positioner_3d
	if target_map == null or positioner == null:
		return Vector3i.ZERO
	return target_map.local_to_map(target_map.to_local(positioner.global_position))


## Terrain paint cell. Same climb as [method GridPositioner3D.get_terrain_target_cell_3d]:
## full-height blocks only. This read has no stationary-pointer cache; the
## positioner owns that so a held cursor does not jump. A new click resolves again.
func get_terrain_target_cell_3d() -> Vector3i:
	return _terrain_paint_3d.target_for_surface(get_positioner_cell_3d())

## 3D hover targeting: only GridPositioner3D emits cell_changed, and 3D
## scene_entries carry no physics for area targeting, so the host resolves the
## hovered cell to a placed root here. 2D sessions already feed
## GridTargetingState.target via physics and never reach the handler.
func _connect_positioner_cell_changed(p_controller: Node, p_session: PlacementSession) -> void:
	if p_controller == null or not p_controller.has_signal("cell_changed"):
		return
	if _positioner_cell_sessions.get(p_controller) == p_session:
		return
	# Rebind, don't skip: is_connected ignores bind arguments, so a plain
	# connected-check would keep a re-registered controller bound to its
	# replaced session. Disconnect first (no-op when nothing is hooked).
	_disconnect_positioner_cell_changed(p_controller)
	p_controller.cell_changed.connect(
		_on_positioner_cell_changed.bind(p_session))
	_positioner_cell_sessions[p_controller] = p_session


func _disconnect_positioner_cell_changed(p_controller: Node) -> void:
	_positioner_cell_sessions.erase(p_controller)
	if p_controller == null or not p_controller.has_signal("cell_changed"):
		return
	var callback := _on_positioner_cell_changed
	if p_controller.cell_changed.is_connected(callback):
		p_controller.cell_changed.disconnect(callback)


func _disconnect_all_positioner_cell_signals() -> void:
	# Controllers are Nodes, so dict keys can dangle (unlike the
	# session-keyed sibling dicts, whose RefCounted keys stay alive).
	# Never `as`-cast without a validity check: it errors on freed keys.
	for controller in _positioner_cell_sessions.keys():
		if is_instance_valid(controller):
			_disconnect_positioner_cell_changed(controller)
		else:
			_positioner_cell_sessions.erase(controller)


func _on_positioner_cell_changed(p_cell: Vector3i, p_session: PlacementSession) -> void:
	if p_session == null or p_session.states == null or p_session.states.targeting == null:
		return
	if not _is_3d_session(p_session):
		return
	# Target lock: while placing an object or terrain, the placed subject is
	# the target — hover must not retarget (or highlight) other objects.
	if p_session.states.mode != null \
		and PlacementEnums.is_placement_mode(p_session.states.mode.current):
		p_session.states.targeting.target_3d = null
		return
	p_session.states.targeting.target_3d = null if p_cell == GridPositioner3D.MISS else _resolve_3d_root_at_cell(p_session, p_cell)

## The placed root the aimed cell resolves to right now: the pointer ray's hit
## when the ray is live, else the aimed column's own mount. Demolish/move
## acquisition and the attempt record both read this one answer, so the record
## names the root dispatch will act on instead of resolving it a second way.
func get_aimed_root_3d(p_session: PlacementSession = null) -> Node3D:
	var session := p_session if p_session != null else _current_session()
	if session == null or not _is_3d_session(session):
		return null
	return _resolve_3d_root_at_cell(session, get_positioner_cell_3d())


## Resolves the placed 3D root for a GridMap cell column: ray hit wins,
## else the aimed column's own GRID mount (topmost); foreign-column
## records never answer. Full-height column covers stacked objects.
func _resolve_3d_root_at_cell(p_session: PlacementSession, p_cell: Vector3i) -> Node3D:
	if p_session == null or p_session.states == null or p_session.states.targeting == null:
		return null
	var targeting := p_session.states.targeting
	if targeting.target_map_3d == null or _placement_world_registry_3d == null:
		return null
	var map := targeting.target_map_3d
	var cell_size := map.cell_size
	var center := map.to_global(map.map_to_local(p_cell))
	var column := AABB(
		center - Vector3(cell_size.x * 0.5, 100.0, cell_size.z * 0.5),
		Vector3(cell_size.x, 200.0, cell_size.z)
	)
	var record := _placement_world_registry_3d.resolve_aimed_record_3d(
		p_cell, column, targeting.pick_ray_origin_3d, targeting.pick_ray_dir_3d,
		targeting.has_live_pick_ray_3d)
	if record == null:
		return null
	var root := record.root() as Node3D
	return root if is_instance_valid(root) else null

func _is_3d_session(p_session: PlacementSession = null) -> bool:
	var session := p_session if p_session != null else (_current_session())
	var settings := get_settings()
	if settings == null:
		return false
	return settings.dimensions == Dimensions.DIMENSIONS_3D

## Toggles between [param p_mode] and OFF.
func _toggle_mode(p_mode: int) -> void:
	var session := _current_session()
	if session == null or session.states == null:
		return
	var mode_state := session.states.mode
	if mode_state == null:
		return
	mode_state.current = p_mode if mode_state.current != p_mode else PlacementEnums.Mode.OFF

## Object-placement dispatch (see host_object_placement_dispatch.gd):
## preconditions, coordinate-mode routing, and the attempt-id lifetime around
## the build. Extracted to keep this hotspot under its line ceiling. The
## collaborator holds no session state and reaches no host private: every
## dependency below is passed in as a closure.
const HostObjectPlacementDispatch = preload("res://addons/grid_placement/systems/host/host_object_placement_dispatch.gd")

var _object_placement_dispatch: HostObjectPlacementDispatch

func _object_placement_dispatch_bridge() -> HostObjectPlacementDispatch:
	if _object_placement_dispatch == null:
		_object_placement_dispatch = HostObjectPlacementDispatch.new(
			_fail_missing_dep,
			func(session: PlacementSession, attempt_id: StringName) -> PlacementReport:
				return _smooth_coordinator_or_create().dispatch_placement(session, {}, attempt_id),
			_object_placement_service_for_session,
			_allocate_attempt_id,
			_owner_is_present,
			get_object_placement_service_3d_for_session,
			_dispatch_target_cell_3d,
		)
	return _object_placement_dispatch

## The grid cell a 3D object click resolves to. This is the host's own
## [method get_positioner_cell_3d] — the same accessor shape the 2D ladder uses
## through `get_positioner_cell()` — so the dispatch reads one authority for the
## aimed cell rather than a second, cursor-only path.
func _dispatch_target_cell_3d(_p_session: PlacementSession) -> Vector3i:
	return get_positioner_cell_3d()


## Dispatches object placement via the host-owned [ObjectPlacementService];
## SMOOTH sessions route through the smooth service. A null return means a
## missing dependency already published its own failure result.
func _dispatch_object_placement(
	p_build_type: int = PlacementEnums.PlacementType.SINGLE,
) -> void:
	var result := _object_placement_dispatch_bridge().dispatch(
		_current_session(), p_build_type)
	if result != null:
		_last_dispatch_result = result

## Returns or lazily creates the [SmoothPlacementService] for [param p_session].
func _smooth_placement_service_for_session(p_session: PlacementSession) -> SmoothPlacementService:
	return _smooth_coordinator_or_create().placement_service_for_session(p_session)


## Returns or lazily creates the [SmoothPlacementService3D] for [param p_session].
func _smooth_placement_service_3d_for_session(p_session: PlacementSession) -> SmoothPlacementService3D:
	return _smooth_coordinator_or_create().placement_service_3d_for_session(p_session)

## Clears smooth services for [param p_session] and frees previews.
func _clear_smooth_services_for_session(p_session: PlacementSession) -> void:
	_smooth_coordinator_or_create().clear_for_session(p_session)

## Rebuilds 2D SMOOTH occupancy from world records. Save/load must use
## [PlacementWorldRestoreCoordinator2D] first: a scene node alone does not
## prove GRID or SMOOTH.
func rebuild_smooth_occupancy_from_scene() -> void:
	var coordinator := _smooth_coordinator_or_create()
	var session := get_session()
	if not is_instance_valid(session) or session.states == null or session.states.building == null:
		return
	var parent := session.states.building.placed_parent
	if not is_instance_valid(parent):
		return
	if parent is Node2D:
		coordinator.occupancy_registry_for_session(session).rebuild_from_scene(parent as Node2D)
	elif parent is Node3D:
		PlacementLogger.warn("GridPlacementHost: 3D smooth scene rebuild is disabled; use coordinated placement restore")


func _refresh_terrain_previews() -> void:
	if not is_inside_tree():
		return
	get_tree().call_group(TerrainPreview.PREVIEW_GROUP, "request_refresh")

## Re-syncs terrain ghosts after transitions that leave Mode unchanged.
func _sync_terrain_preview_state() -> void:
	if not is_inside_tree():
		return
	get_tree().call_group(TerrainPreview.PREVIEW_GROUP, "sync_active_state")

## True when another smooth-placed object occupies the move target.
func _smooth_move_blocked(p_move: ManipulationData) -> bool:
	return _smooth_coordinator_or_create().move_blocked(p_move)


## True when a 3D GRID move rides the ground (see HostMoveCarryPolicy).
func is_lenient_ground_move(p_move: ManipulationData) -> bool:
	return _move_carry_policy().is_lenient_move(p_move)


## Grid surface height under a world XZ for ground-follow carry.
func move_carry_ground_height(p_world_pos: Vector3) -> float:
	return _move_carry_policy().ground_height(p_world_pos)


## Arms ground-follow carry for a lenient GRID grab (no-op otherwise).
func begin_move_ground_carry(p_move: ManipulationData) -> void:
	_move_carry_policy().begin_carry(p_move)


## Live drop preview for the active 3D move carry (no mutation).
func move_drop_preview_valid() -> bool:
	return _move_carry_policy().drop_preview_valid()


## 3D move-drop grounding gate (see HostMoveCarryPolicy).
func _grid_move_grounded(p_move: ManipulationData) -> bool:
	return _move_carry_policy().grounded(p_move)


## 3D move ground-carry policy (leniency, carry height, drop preview, grounding).
const HostMoveCarryPolicy = preload("res://addons/grid_placement/systems/host/host_move_carry_policy.gd")

var _move_carry: HostMoveCarryPolicy


func _move_carry_policy() -> HostMoveCarryPolicy:
	if _move_carry == null:
		_move_carry = HostMoveCarryPolicy.new(self)
	return _move_carry

## Resolves the entry that created a committed node via its SceneEntryInstance;
## Manipulatable only owns transform settings.
func _smooth_entry_for_node(p_node: Node) -> ScenePlacementEntry:
	return _smooth_coordinator_or_create().entry_for_node(p_node)

const HostDispatchFailureAnnouncer = preload("res://addons/grid_placement/systems/host/host_dispatch_failure_announcer.gd")
const HostManipulationDispatch = preload("res://addons/grid_placement/systems/host/host_manipulation_dispatch.gd")

var _manipulation_dispatch: HostManipulationDispatch

func _dispatch_manipulation_confirm() -> void:
	_manipulation_dispatch_bridge().confirm()

func _dispatch_manipulation_rotate(clockwise: bool) -> void:
	_manipulation_dispatch_bridge().rotate(clockwise)

func _dispatch_manipulation_flip(horizontal: bool) -> void:
	_manipulation_dispatch_bridge().flip(horizontal)

func _manipulation_dispatch_bridge() -> HostManipulationDispatch:
	if _manipulation_dispatch == null:
		_manipulation_dispatch = HostManipulationDispatch.new(self)
	return _manipulation_dispatch

## True when the host will consume an off_mode (cancel) press: a drag/box
## is in progress, or the session sits in any live (non-OFF) mode. Demo
## camera rigs use this to arbitrate Esc between placement-cancel and
## mouse-capture toggle.
func wants_off_mode() -> bool:
	var session := _current_session()
	if session != null and _ensure_brush_state_for_session(session).is_any_drag_active():
		return true
	if session == null or session.states == null or session.states.mode == null:
		return false
	return session.states.mode.current != PlacementEnums.Mode.OFF


## Ticks the demolish-box marquee. The bridge owns the gesture; a null
## bridge means no box was ever started, so there is nothing to track.
func _tick_demolish_box() -> void:
	if _manipulation_dispatch == null:
		return
	_manipulation_dispatch.tick_demolish_box()

#region Placement-preview rotation/flip
