## Scene-free object placement service.
##
## Owns the object build/place flow without requiring a scene node.
## Wraps [PlacementBuildOrchestrator.run_build] directly so host-path
## object placement is scene-free.
##
## Lifecycle:
## [codeblock]
## var service := ObjectPlacementService.new()
## service.configure(states, settings, indicator_context)
## service.create_preview(scene_entry)
## var report := service.try_build(scene_entry, PlacementEnums.PlacementType.SINGLE)
## service.clear_preview()
## [/codeblock]
##
## Hosted by [GridPlacementHost] via [PlacementServiceGroup].
class_name ObjectPlacementService
extends RefCounted


## Result of [method simulate_ordered_cells]: the accepted cells in commit
## order and their world footprint rects (parallel arrays).
class OrderedSim:
	extends RefCounted
	var cells: Array[Vector2i] = []
	var rects: Array[Rect2] = []
	## True when the placement cap or a work budget stopped the scan with
	## input cells still unconsidered.
	var capped: bool = false
	## Cells iterated.
	var scanned: int = 0
	## Seats fully rule-validated.
	var validated: int = 0


## Seat-relative collision tiles plus the seat they were measured at.
class FootprintMeasure:
	extends RefCounted
	var tiles: Array[Vector2i] = []
	var seat: Vector2i = Vector2i.ZERO


## Result of [method resolve_surface_placement]: the surface mount to seat on,
## and the refusals a stackable needs to report instead of falling to the floor.
class SurfacePlacementResult:
	extends RefCounted
	## Surface mount to seat on. Null when there is no host, or when refused.
	var mount: PlacementMount2D = null
	## Refusal messages. Empty when the placement is allowed or no host is present.
	var issues: Array[String] = []


## Verdict on one ordered-sim candidate seat.
enum _SimVerdict { SKIP, RETRY, ACCEPT }


## Per-run invariants and state of [method simulate_ordered_cells].
class _SimRun:
	extends RefCounted
	var scene_entry: ScenePlacementEntry
	var map: TileMapLayer
	var preview: Node2D
	var manager: IndicatorManager
	var anchor_mode: ScenePlacementEntry.CellAnchorMode
	var footprint: Vector2
	var relative_tiles: Array[Vector2i] = []
	var measure_seat: Vector2i
	var tile_overlap: bool
	var committed_tiles: Dictionary[Vector2i, bool] = {}
	var can_validate: bool
	var entry_ignore: bool
	var profile_ignore: bool
	var live_rotation: float
	var anchor_offset: Vector2
	var setup_done := false
	## Tiles taken by accepted seats (tile-overlap maps only).
	var accepted_union: Dictionary[Vector2i, bool] = {}

## SSOT for this service's gameplay-facing issue messages. Both the service and
## its tests reference these constants so the player-facing text and the service
## tag never drift apart.
const SERVICE_NAME: StringName = &"ObjectPlacementService"
const MSG_INDICATOR_MANAGER_MISSING: String = "Placement isn't ready yet."

## Ordered-sim work budgets (see [method simulate_ordered_cells]). A run
## validates at most SIM_MAX_VALIDATIONS seats and iterates at most
## maxi(SIM_MIN_SCANNED, validations * SIM_SCANNED_PER_VALIDATION) cells,
## where validations = mini(SIM_MAX_VALIDATIONS, maxi(SIM_MIN_VALIDATIONS,
## cap * SIM_VALIDATIONS_PER_PLACEMENT)) and cap is the placement cap (or
## the default drag budget when uncapped). The floor covers dense legit
## gestures with margin (a 60x60 smithy drag needs ~276 validations for 7
## accepts); the ceiling bounds hostile fields. Deterministic counts, so
## preview and commit truncate identically.
const SIM_MIN_VALIDATIONS := 512
const SIM_VALIDATIONS_PER_PLACEMENT := 2
const SIM_MAX_VALIDATIONS := 4096
const SIM_MIN_SCANNED := 1024
const SIM_SCANNED_PER_VALIDATION := 4

## Injected: shared placement states (building + targeting).
var _states: PlacementStates
## Injected: building settings (for add_entry_instance, tile_size).
var _building_settings: PlacementSettings
## Injected: indicator context (for rule validation + indicator chain).
var _indicator_context: IndicatorContext
## Optional shared authority injected by the host. 2D services use it for
## committed GRID records; 3D has its own adapter service.
var _world_registry: PlacementWorldRegistry

## Owned lazily: which node holds each 2D stacking socket. [b]Bookkeeping
## only[/b] — [ObjectSurfaceValidation2D] decides legality, this answers
## "who is there". The host may inject the shared instance so the service, the
## restore coordinator, and a host-removal sweep all see one index.
var _surface_registry: ObjectSurfaceMountRegistry2D

## The SURFACE mount the current preview resolved, or null while the preview
## is a plain CELL seat. Consumed by [method _build_instance] so the commit
## stamps the SAME socket the ghost was drawn on. Read it with
## [method get_preview_surface_mount].
var _preview_surface_mount: PlacementMount2D

## The entry the live preview was built from. Remembered here because
## [PlacementState] does not carry the selection — the session does — and the
## per-frame preview tick needs it to decide whether a surface mount is even in
## play. Null whenever no preview is live.
var _preview_entry: ScenePlacementEntry

## Owned: preview builder (lazy, created on first use).
var _preview_builder: PreviewBuilder
## Owned: instantiator service (lazy, created on first use).
var _instantiator_service: PlacementInstantiatorService

## Cached last build report — used by the indicator chain on the next build.
var _report: PlacementReport
## Optional structured preview-evidence sink supplied by the host.
var _preview_diagnostic_sink: Callable
## Optional structured decision-evidence sink supplied by the host. The 3D
## service has one; the 2D path needs it too, or "which rule refused this
## cell" has no structured record outside the console.
var _decision_diagnostic_sink: Callable

## Binds the read-only preview evidence sink (host-supplied, optional).
func set_preview_diagnostic_sink(p_sink: Callable) -> void:
	_preview_diagnostic_sink = p_sink

## Binds the read-only decision evidence sink (host-supplied, optional).
func set_decision_diagnostic_sink(p_sink: Callable) -> void:
	_decision_diagnostic_sink = p_sink


## Injects state, settings, and indicator context.
## Call once after construction (or when the session changes).
func configure(
	p_states: PlacementStates,
	p_building_settings: PlacementSettings,
	p_indicator_context: IndicatorContext,
	p_world_registry: PlacementWorldRegistry = null,
) -> void:
	_states = p_states
	_building_settings = p_building_settings
	_indicator_context = p_indicator_context
	_world_registry = p_world_registry
	# Force re-creation of owned helpers so stale state references don't
	# leak across sessions.
	_preview_builder = null
	_instantiator_service = null


## Binds the shared committed-placement registry that commits register in.
func set_world_registry(p_world_registry: PlacementWorldRegistry) -> void:
	_world_registry = p_world_registry


## The 2D stacking-socket index this service reads and writes.
##
## Lazily created and owned when the host injects nothing, so a service used
## without a host still has one. Injecting the shared instance is what lets a
## host-installed sweep, a save/load, and this service agree on which node
## holds each socket; two private registries would each answer "free" for a
## socket the other had taken.
func get_surface_registry() -> ObjectSurfaceMountRegistry2D:
	if _surface_registry == null:
		_surface_registry = ObjectSurfaceMountRegistry2D.new()
	return _surface_registry


## Shares one socket index across the service, the host, and the restore
## coordinator. Call after [method configure]; a later [method configure] does
## not drop the injected instance.
func set_surface_registry(p_registry: ObjectSurfaceMountRegistry2D) -> void:
	_surface_registry = p_registry


## The SURFACE mount the live preview resolved, or null when the preview is a
## plain CELL seat (or no stackable host was under the cursor).
##
## The commit reads the same value, so a ghost drawn on a slot is the slot the
## object lands on. Read-only test and HUD surface.
func get_preview_surface_mount() -> PlacementMount2D:
	return _preview_surface_mount


## Rebinds state for split-screen / multi-session dispatch.
## Settings and indicator context stay session-scoped; only the placement
## states change per active session. Both the preview builder and the
## instantiator service cache state references at creation time, so both
## are dropped here to prevent mutations leaking into the previous
## session's PlacementState.
func set_states(p_states: PlacementStates) -> void:
	if _states == p_states:
		return
	_states = p_states
	# PreviewBuilder stores targeting/building state at construction.
	# Drop the cached reference so the next create_preview re-creates
	# with the new session's state.
	_preview_builder = null
	# PlacementInstantiatorService caches _placement_state at creation.
	# Drop it so instantiate_building uses the new session's placed_parent
	# and PlacementState, not the previously active session's.
	_instantiator_service = null


## Releases previews, cached helpers, and retained session state.
func dispose() -> void:
	# During host/tree teardown, the IndicatorManager may already be busy
	# removing its children. Defer its teardown so disposal never re-enters
	# scene-tree child mutation, while still clearing our own preview state.
	_clear_preview(true)
	_states = null
	_building_settings = null
	_indicator_context = null
	_preview_builder = null
	_instantiator_service = null
	_report = null


## Configuration problems that block placement (missing states, settings, or
## indicator manager); empty when ready.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if _states == null:
		issues.append("ObjectPlacementService: PlacementStates is not set")
		return issues
	if _states.building == null:
		issues.append("ObjectPlacementService: PlacementState (building) is not set")
	if _states.targeting == null:
		issues.append("ObjectPlacementService: GridTargetingState is not set")
	if _building_settings == null:
		issues.append("ObjectPlacementService: PlacementSettings is not set")
	if _indicator_context == null:
		issues.append("ObjectPlacementService: IndicatorContext is not set")
	elif not _indicator_context.has_manager():
		issues.append("ObjectPlacementService: IndicatorManager is not set in IndicatorContext")
	return issues


## Creates a preview instance for [param p_entry] and wires it into
## the targeting/building state. This is the host-path preview creation
## entry point.
func create_preview(p_entry: ScenePlacementEntry) -> Node2D:
	if _states == null or _states.targeting == null or _states.building == null:
		PlacementLogger.warn("[ObjectPlacementService] Cannot create preview: states not configured.")
		return null
	if p_entry == null or not is_instance_valid(p_entry):
		PlacementLogger.warn("[ObjectPlacementService] Cannot create preview: invalid scene_entry.")
		return null
	# set_states() intentionally drops the cached builder on a real session
	# switch. Clear through the service first so an existing preview recorded in
	# the active session state is freed and removed from collision exclusions
	# even when no builder currently owns it.
	clear_preview()
	# A newly selected scene_entry must not inherit rotation, scale, or flip from
	# the previous preview. The host path owns the same invariant that the 5.x
	# orchestrator enforced before preview creation.
	if _states.manipulation != null and _states.manipulation.parent != null:
		_states.manipulation.parent.reset()
	var builder := _get_preview_builder()
	# Missing building settings (or unset targeting state) make the builder
	# unavailable. Callers must configure settings before preview creation;
	# return null rather than dereferencing a missing builder.
	if builder == null:
		PlacementLogger.warn("[ObjectPlacementService] Cannot create preview: preview builder unavailable (check building settings).")
		return null
	var preview := builder.create_preview(p_entry)
	_preview_entry = p_entry
	# Selection must establish the same live preview contract as the legacy
	# entry path: lock targeting to the preview, preserve its self-collision
	# exclusion, and build indicators before the next targeting frame can
	# overwrite the target. try_build() refreshes this setup again at the final
	# cell before collision evaluation.
	if is_instance_valid(preview) and _indicator_context != null and _indicator_context.has_manager():
		var entry_ignore := p_entry.ignore_base_rules == true
		var profile_ignore := PlacementRuleResolver.any_profile_ignores_base(p_entry.profiles)
		_report = _try_setup(
			preview,
			p_entry,
			p_entry.placement_rules,
			entry_ignore,
			profile_ignore,
		)
	_emit_preview_diagnostic(p_entry, preview)
	return preview


## Returns the current preview instance, or null.
func get_preview() -> Node2D:
	if _preview_builder != null:
		var owned_preview: Node2D = _preview_builder.get_preview()
		if is_instance_valid(owned_preview):
			return owned_preview
	if _states != null and _states.building != null and is_instance_valid(_states.building.preview):
		return _states.building.preview
	return null


## Returns the most recent [PlacementReport] produced by [method try_build] /
## [method try_setup], or null if no build has run. Read-only test/diagnostics
## surface so callers can inspect the last build's outcome (success, issues,
## placed node, snapped cell) without capturing the return value of every call.
func get_last_report() -> PlacementReport:
	return _report


## Frees the active preview and clears targeting/building references.
func clear_preview() -> void:
	_clear_preview(false)


func _clear_preview(p_defer_indicator_teardown: bool) -> void:
	# A retired preview leaves no pending socket: a stale SURFACE mount would
	# otherwise be stamped onto the NEXT entry's commit, putting an object on a
	# slot the player never aimed at.
	_preview_surface_mount = null
	_preview_entry = null
	if _preview_builder != null:
		_preview_builder.clear_preview()
	elif _states != null and _states.building != null and is_instance_valid(_states.building.preview):
		var preview: Node = _states.building.preview
		if _states.targeting != null:
			_states.targeting.collision_exclusions.erase(preview)
			if _states.targeting.target == preview:
				_states.targeting.target = null
		var parent := preview.get_parent()
		if parent != null:
			parent.remove_child(preview)
		preview.free()
		_states.building.preview = null
	if _states != null and _states.targeting != null:
		_states.targeting.clear_manual_target()
	# Tear down the RuleCheckIndicator2D nodes parented to IndicatorManager
	# so they do not linger when the preview is cleared (e.g. switching to terrain).
	if _indicator_context != null and _indicator_context.has_manager():
		var manager := _indicator_context.get_manager()
		if manager != null:
			if p_defer_indicator_teardown:
				manager.tear_down.call_deferred()
			else:
				manager.tear_down()


## Runs the full build validation + instantiation pipeline for
## [param p_entry] at the current preview location.
##
## Delegates to [PlacementBuildOrchestrator.run_build] — the scene-free
## orchestrator — so placement behavior is consistent.
##
## [param p_entry] The selected scene_entry to build.
## [param p_build_type] Build type (SINGLE, DRAG, AREA).
## [param p_attempt_id] Plugin-minted attempt id from the dispatching host.
## [param p_correlation_context] Opaque consumer correlation, carried verbatim.
## [param p_pose] Optional authoritative command rotation in radians about +Z,
## used by the headless [PlacementRuntime] path. A float poses and validates
## this build at that rotation; [code]null[/code] (the interactive default)
## inherits the live manipulation rig rotation exactly as before.
##
## The pose is applied HERE, after the preview is resolved, and never by the
## caller: [method create_preview] resets the [ManipulationParent] (a newly
## selected scene_entry must not inherit rotation, scale, or flip), so a
## rotation applied before this call would be silently discarded. The
## manipulation rig's transform and logical facing are restored on every exit
## path — commit and rejection alike — so the call leaves the UI as found.
## [returns] The [PlacementReport] from the orchestrator.
func try_build(
	p_entry: ScenePlacementEntry,
	p_build_type: PlacementEnums.PlacementType = PlacementEnums.PlacementType.SINGLE,
	p_attempt_id: StringName = &"",
	p_correlation_context: Dictionary = {},
	p_pose: Variant = null,
) -> PlacementReport:
	if not get_runtime_issues().is_empty():
		PlacementLogger.warn("[ObjectPlacementService] Runtime issues prevent build: %s" % str(get_runtime_issues()))

	var manager: IndicatorManager = _indicator_context.get_manager() if _indicator_context else null
	if manager == null:
		# Safe-failure path: never hand a null report to the host's
		# HostDispatchResult.from_report(). Return a real failure report so
		# the host emits a build-failed signal instead of null-dereferencing.
		PlacementLogger.error("[ObjectPlacementService] IndicatorManager has not been set in IndicatorContext.")
		var missing_report := PlacementReport.new(null, null, null, PlacementEnums.Action.PLACE)
		missing_report.add_issue_tagged(SERVICE_NAME, MSG_INDICATOR_MANAGER_MISSING)
		_reject_report(missing_report, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY, p_attempt_id, p_correlation_context)
		return missing_report

	# Selection and preview lifetime are intentionally separate. A scene reset,
	# compatibility UI, or external cleanup can remove the preview while the
	# active session keeps the same selected resource (and therefore emits no
	# new entry_selected signal). Reconcile that invariant at the service
	# boundary so host dispatch never depends on a scene node to
	# recreate the ghost.
	var active_preview := get_preview()
	if not is_instance_valid(active_preview):
		active_preview = create_preview(p_entry)
	var missing := PlacementReport.new(null, null, null, PlacementEnums.Action.PLACE)
	if not is_instance_valid(active_preview):
		missing.add_issue_tagged(SERVICE_NAME, MSG_INDICATOR_MANAGER_MISSING)
	else:
		# The seat below reads map conversions and map.tile_set.tile_size: a
		# missing map or TileSet fails closed here, never as a seating
		# null-dereference that still reports success.
		var seat_map: TileMapLayer = null
		if _states != null and _states.targeting != null:
			seat_map = _states.targeting.target_map
		if seat_map == null or not is_instance_valid(seat_map):
			PlacementLogger.error("[ObjectPlacementService] No target TileMapLayer available for object placement.")
			missing.add_issue_tagged(SERVICE_NAME, MSG_INDICATOR_MANAGER_MISSING)
		elif seat_map.tile_set == null:
			PlacementLogger.error("[ObjectPlacementService] Target TileMapLayer has no TileSet assigned.")
			missing.add_issue_tagged(SERVICE_NAME, MSG_INDICATOR_MANAGER_MISSING)
	if not missing.get_issues().is_empty():
		return _reject_build(missing, PlacementLifecycleResult.REASON_MISSING_DEPENDENCY,
			p_build_type, p_entry, p_attempt_id, p_correlation_context)
	# The preview now exists (or legitimately was created just above), so the
	# ManipulationParent reset inside create_preview() has already run. Only
	# NOW is it safe to pose: applying the command rotation any earlier would
	# be silently discarded by that reset.
	#
	# Two pose carriers, because a session need not wire a ManipulationParent:
	# the rig when present (the interactive authority, which every child
	# inherits through the tree and which carries the logical facing for
	# logical-only sprite previews), and otherwise the preview node itself.
	# A scene-free or unrigged session must not silently drop the command pose
	# — the whole point of this parameter is that it is authoritative.
	#
	# Both carriers SET the pose, never add to it. The command carries an
	# absolute rotation, so there is nothing in it to be relative to; adding it
	# to whatever the parked preview already carried made one explicit command
	# commit a different transform per UI state (gbd-1486: command +90
	# committed 90/180/-90/0 across parked previews at 0/90/180/270).
	var has_pose := p_pose is float and p_pose != null
	var pose_degrees := rad_to_deg(p_pose) if has_pose else 0.0
	var rig: ManipulationParent = null
	if _states != null and _states.manipulation != null and is_instance_valid(_states.manipulation.parent):
		rig = _states.manipulation.parent
	var rig_transform: Transform2D = rig.transform if rig != null else Transform2D.IDENTITY
	var rig_logical_degrees: float = rig.get_logical_rotation_degrees() if rig != null else 0.0
	var preview_rotation: float = active_preview.rotation if has_pose and rig == null else 0.0
	if has_pose:
		if rig != null:
			rig.apply_rotation(pose_degrees)
		else:
			active_preview.rotation = deg_to_rad(pose_degrees)
	var built := _try_build_seated(
		p_entry, p_build_type, p_attempt_id, p_correlation_context, active_preview)
	# Unconditional restore, in reverse order, on commit and rejection alike.
	if has_pose:
		if rig != null:
			rig.transform = rig_transform
			rig.restore_logical_rotation_degrees(rig_logical_degrees)
		elif is_instance_valid(active_preview):
			active_preview.rotation = preview_rotation
	_emit_decision_diagnostic(p_entry, built)
	return built


## The commit body of [method try_build], entered with the preview already
## resolved, seated, and (for a command pose) the manipulation rig rotated.
func _try_build_seated(
	p_entry: ScenePlacementEntry,
	p_build_type: PlacementEnums.PlacementType,
	p_attempt_id: StringName,
	p_correlation_context: Dictionary,
	active_preview: Node2D,
) -> PlacementReport:
	var manager: IndicatorManager = _indicator_context.get_manager() if _indicator_context else null
	# The seat below writes the preview's global position, but the preview is
	# a child of the manipulation rig that follows the positioner. Remember
	# its rig-local seat and put it back once this attempt resolves: a
	# positioner off the tile center (an off-map confirm, a teleport) would
	# otherwise bake the difference into the preview's local offset, and the
	# ghost would ride that offset away from the cursor and its indicators
	# on every later hover.
	var preview_local := active_preview.position
	# Surface stacking is resolved BEFORE the ordinary cell seat is applied,
	# because the answer decides where the ghost goes: a stackable over a host
	# sits on a surface socket, not on the floor cell. A full surface is
	# refused here, naming the cell and slot, rather than falling through to a
	# floor commit the player never aimed at.
	var surface_resolved := resolve_surface_placement(p_entry)
	if not surface_resolved.issues.is_empty():
		var surface_report := PlacementReport.new(null, active_preview, null, PlacementEnums.Action.PLACE)
		for issue: String in surface_resolved.issues:
			surface_report.add_issue(issue)
		_reject_build(surface_report, PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			p_build_type, p_entry, p_attempt_id, p_correlation_context)
		active_preview.position = preview_local
		return surface_report
	var surface_mount := surface_resolved.mount
	# Sync preview position to positioner before rule evaluation. The seat
	# honors the entry's resolved cell anchor so CELL_TOP_LEFT entries keep
	# the corner seat through validation and the committed copy inherits it.
	if active_preview != null and _states != null and _states.targeting != null and _states.targeting.positioner != null:
		var anchor_mode := _resolve_anchor_mode(p_entry)
		PlacementPositioning2DUtils.seat_object_on_cell(
			active_preview,
			_targeting_tile(),
			_states.targeting.target_map,
			anchor_mode)
		if surface_mount != null:
			_seat_preview_on_surface(active_preview, surface_mount)
		var entry_ignore := p_entry != null and p_entry.ignore_base_rules == true
		var profile_ignore := p_entry != null \
			and PlacementRuleResolver.any_profile_ignores_base(p_entry.profiles)
		# Rebuild indicators for the FINAL target cell before refreshing the
		# collision cache. gbd-542: refreshing earlier evaluated the previous
		# cell's ShapeCast snapshot, so the final build could bypass
		# CollisionsCheckRule and accept an overlapping placement. This mirrors
		# the corrected ordering in the build pipeline.
		_report = _try_setup(active_preview, p_entry, p_entry.placement_rules, entry_ignore, profile_ignore)
	# A stacked object's rect necessarily overlaps the host it is stacked on, so
	# the cell-occupancy check would refuse every legal surface commit. The
	# socket table is its occupancy authority instead; skipping here is what
	# keeps the surface check from vetoing the very placement it authorizes.
	var blocking: PlacementWorldRecord = (
		_conflicting_committed_record(p_entry, active_preview) if surface_mount == null else null)
	if blocking != null:
		var authority_report := PlacementReport.new(null, active_preview, null, PlacementEnums.Action.PLACE)
		authority_report.add_issue_tagged(SERVICE_NAME, PlacementCommitAttempt.MSG_TAKEN)
		_reject_build(authority_report, PlacementLifecycleResult.REASON_OCCUPANCY_CONFLICT,
			p_build_type, p_entry, p_attempt_id, p_correlation_context)
		# Name the piece that holds the space. In a shared world the player who
		# lost the race needs to know what blocked them, not only that the commit
		# refused.
		PlacementExplain.stamp_occupancy_conflict(authority_report.get_lifecycle_result(), blocking)
		active_preview.position = preview_local
		return authority_report

	_emit_preview_diagnostic(p_entry, active_preview)
	# Refresh the indicator collision cache now that the preview sits on the
	# final target cell and _try_setup has rebuilt the indicators for it.
	# MUST run after _try_setup (gbd-542). Warn when the manager is gone
	# so missing-wiring bugs surface immediately.
	manager.ensure_fresh_collision_state()

	_report = _run_build_orchestrator(p_entry, active_preview, p_build_type, p_attempt_id, p_correlation_context)
	_stamp_committed_geometry(_report, p_entry)
	if is_instance_valid(active_preview):
		active_preview.position = preview_local
	return _report


## Stamps the committed node's real geometry onto the lifecycle result of a
## successful [method _run_build_orchestrator] run.
##
## The orchestrator terminalizes the lifecycle but never calls
## [method PlacementLifecycleResult.set_geometry], so every 2D GRID commit
## used to report [code]orientation == null[/code] with empty
## [code]dimension[/code] and [code]coordinate_mode[/code] — a consumer could
## not tell where or how the piece landed. The world rect comes from the same
## [method SmoothPlacementService._world_rect_for] authority the occupancy
## registry uses, and the argument order mirrors 2D SMOOTH, so all three lanes
## stamp an identical geometry shape. A no-op when the build did not commit.
func _stamp_committed_geometry(p_report: PlacementReport, p_entry: ScenePlacementEntry) -> void:
	if p_report == null or not p_report.is_successful():
		return
	var placed := p_report.placed as Node2D
	if placed == null or not is_instance_valid(placed) or p_entry == null:
		return
	var lifecycle := p_report.get_lifecycle_result()
	if lifecycle == null:
		return
	var footprint: Vector2 = p_entry.footprint_2d
	var world_rect := SmoothPlacementService._world_rect_for(
		placed.global_position, footprint, placed.global_rotation)
	lifecycle.set_geometry(
		PlacementCommitAttempt.definition_key(p_entry), &"2d", &"grid", &"",
		world_rect, footprint, placed.global_transform, placed.global_rotation_degrees)


## Rejects a build attempt before the orchestrator: reports the lifecycle
## rejection and emits the failed build signal.
func _reject_build(
	p_report: PlacementReport,
	p_reason: StringName,
	p_build_type: PlacementEnums.PlacementType,
	p_entry: ScenePlacementEntry,
	p_attempt_id: StringName,
	p_correlation_context: Dictionary,
) -> PlacementReport:
	_reject_report(p_report, p_reason, p_attempt_id, p_correlation_context)
	_emit_build_signal(p_report, p_build_type, false, p_entry)
	return p_report


## True when the preview's commit seat overlaps a committed record. Tile
## grids compare collision-measured tile sets; other maps compare world rects.
## The committed record that holds the space [param p_preview] would take, or
## null when the commit is free. The record (not a boolean) lets the refusal
## name the blocking instance.
func _conflicting_committed_record(p_entry: ScenePlacementEntry, p_preview: Node2D) -> PlacementWorldRecord:
	if _world_registry == null or p_entry == null:
		return null
	var map := _states.targeting.target_map
	var commit_measure := _measure_collision_footprint(p_preview, map)
	var commit_relative := commit_measure.tiles
	if _use_tile_overlap(map, not commit_relative.is_empty(), _resolve_anchor_mode(p_entry)):
		var candidate := _shifted_tiles(map, commit_measure.seat, _targeting_tile(), commit_relative)
		for root in _world_registry.get_roots_2d():
			if root == null or not is_instance_valid(root):
				continue
			var record := _world_registry.get_record_for_root(root)
			if record == null or record.dimension != PlacementWorldRecord.Dimension.TWO_D \
					or record.coordinate_mode != PlacementWorldRecord.CoordinateMode.GRID:
				continue
			var single: Array[Node2D] = [root]
			if _tiles_intersect_any(candidate, _committed_tile_union(map, single)):
				return record
		return null
	return _world_registry.find_conflict_2d(SmoothPlacementService._world_rect_for(
		p_preview.global_position, p_entry.footprint_2d, p_preview.global_rotation))


func _run_build_orchestrator(
	p_entry: ScenePlacementEntry,
	p_preview: Node2D,
	p_build_type: PlacementEnums.PlacementType,
	p_attempt_id: StringName,
	p_correlation_context: Dictionary,
) -> PlacementReport:
	var ctx := PlacementBuildOrchestrator.PlacementBuildContext.new()
	ctx.states = _states
	ctx.settings = _building_settings
	ctx.indicator_context = _indicator_context
	ctx.selected_entry = p_entry
	ctx.preview = p_preview
	ctx.previous_report = _report
	ctx.build_instance = _build_instance
	ctx.build_issues = _last_build_apply_issues
	ctx.emit_signal = _emit_build_signal.bind(p_entry)
	ctx.attempt_id = p_attempt_id
	ctx.correlation_context = p_correlation_context.duplicate(true)
	return PlacementBuildOrchestrator.run_build(ctx, p_build_type)


# -- Private helpers -------------------------------------------------

## The tile cell the active positioner is targeting, derived from the
## positioner's world position. The positioner always sits at the cell CENTER
## (indicator mapper and grid positioner depend on that), so this stays
## correct even when the preview itself is seated at the cell corner.
func _targeting_tile() -> Vector2i:
	var map := _states.targeting.target_map
	var positioner := _states.targeting.positioner
	if map == null or positioner == null:
		return Vector2i.ZERO
	return map.local_to_map(map.to_local(positioner.global_position))

## Resolves an entry's effective 2D cell anchor: an explicit entry mode wins;
## INHERIT (the entry default) falls back to the building settings' game-wide
## [member PlacementSettings.default_cell_anchor_mode], and to CELL_CENTER
## when no settings are available.
## Simulates an ordered multi-cell commit WITHOUT placing: filters
## [param p_cells], in order, to those the commit would actually place.
## Each candidate runs the same per-cell sequence as [method try_build]
## (seat the live preview, rebuild indicators, registry check, fresh
## collision state, rule validation), so the drag ghost and the commit loop
## — which share this — agree cell-for-cell instead of the ghost marking
## cells the collision/bounds rules will reject. Validation is
## side-effect-free (costs apply at instantiate time); the one residual
## gap is costed scene_entries whose funds cover only part of the set, where
## later commits can still fail after earlier ones spend.
## The live preview is re-seated and its indicators rebuilt afterwards, so
## cursor state is untouched. There is deliberately no tile-data pre-filter:
## valid anchors include empty cells (a box resting on support below carries
## no tile data of its own), so the bounds/collision rules decide every
## candidate exactly as the commit would. When the preview or indicator
## manager is unavailable (degraded/headless composition), degrades to the
## cheap geometric checks (committed records, self-overlap).
## Returns an [ObjectPlacementService.OrderedSim] (see its fields). Negative [param
## p_max_placements] (the default) accepts without a placement cap.
## Two deterministic budgets (see the SIM_* consts) bound every run, so a
## giant drag over a hostile field cannot grind through thousands of
## multi-millisecond rule validations per cursor step. Preview and commit
## share this sim, so both truncate identically and the ghost never promises
## cells the commit would stamp past the budget. Budget truncation also
## reports [member OrderedSim.capped].
func simulate_ordered_cells(
	p_cells: Array[Vector2i],
	p_entry: ScenePlacementEntry,
	p_map: TileMapLayer,
	p_max_placements: int = -1,
) -> OrderedSim:
	var sim := OrderedSim.new()
	# Anchor math reads map.tile_set.tile_size: a live map with no TileSet
	# yields an empty sim (callers fail closed on it), never a
	# null-dereference script error.
	if p_entry == null or p_map == null or not is_instance_valid(p_map) or p_map.tile_set == null:
		return sim
	var run := _begin_sim_run(p_entry, p_map)
	var effective_cap := p_max_placements if p_max_placements >= 0 \
		else BrushShapeGenerator.DEFAULT_OBJECT_DRAG_PLACEMENTS
	var validation_budget := mini(SIM_MAX_VALIDATIONS,
		maxi(SIM_MIN_VALIDATIONS, effective_cap * SIM_VALIDATIONS_PER_PLACEMENT))
	var scan_budget := maxi(SIM_MIN_SCANNED, validation_budget * SIM_SCANNED_PER_VALIDATION)
	# Rig-local, not global: the rig can re-seat on the tile center while
	# candidates validate, and restoring a stale global would bake that snap
	# into the preview's offset from the cursor (see try_build).
	var saved_local := run.preview.position if run.can_validate else Vector2.ZERO
	# Validate dependent seats again after their supports have been accepted.
	# Shape projections expose accepted collision to the existing rules;
	# no scene scripts, costs, signals, or committed world records are created.
	var saved_projection: Array[GridTargetingState.ProjectedBodyShape] = []
	if run.can_validate:
		saved_projection.assign(_states.targeting.projected_body_shapes)
	var capped := false
	var candidates := p_cells
	# ponytail: dependency retries and shape scans are quadratic, bounded by
	# SIM_MAX_VALIDATIONS; spatial indexing only if this budget becomes slow.
	while not candidates.is_empty():
		var retry_cells: Array[Vector2i] = []
		var accepted_before := sim.cells.size()
		for cell_index in candidates.size():
			# Both budgets gate at the top: once validation is exhausted the
			# remaining cells (even cheap skips) cannot change the accepted
			# set, so the scan ends instead of iterating them for nothing.
			if sim.scanned >= scan_budget \
				or (run.can_validate and sim.validated >= validation_budget):
				capped = true
				break
			var cell := candidates[cell_index]
			sim.scanned += 1
			match _sim_candidate(run, sim, cell):
				_SimVerdict.RETRY:
					retry_cells.append(cell)
					continue
				_SimVerdict.SKIP:
					continue
			if p_max_placements >= 0 and sim.cells.size() >= p_max_placements:
				capped = cell_index < candidates.size() - 1 or not retry_cells.is_empty()
				break
		if capped or (p_max_placements >= 0 and sim.cells.size() >= p_max_placements):
			break
		if sim.cells.size() == accepted_before:
			break
		candidates = retry_cells
	if run.can_validate:
		_states.targeting.projected_body_shapes.assign(saved_projection)
		# Restore the live cursor seat and its indicators; without this the
		# cursor ghost would show the last candidate's validity.
		run.preview.position = saved_local
		_try_setup(run.preview, p_entry, p_entry.placement_rules, run.entry_ignore, run.profile_ignore)
		run.manager.ensure_fresh_collision_state()
	sim.capped = capped
	return sim


## Collects the per-run invariants of [method simulate_ordered_cells] once.
func _begin_sim_run(p_entry: ScenePlacementEntry, p_map: TileMapLayer) -> _SimRun:
	var run := _SimRun.new()
	run.scene_entry = p_entry
	run.map = p_map
	run.anchor_mode = _resolve_anchor_mode(p_entry)
	run.footprint = p_entry.footprint_2d
	run.preview = get_preview()
	if not is_instance_valid(run.preview):
		run.preview = create_preview(p_entry)
	# Collision-measured footprint, once per run: seat-relative tile offsets
	# from the preview (rotation baked, CENTER phase locked) plus the seat
	# they were measured at (hex translation needs its row parity). Empty
	# for shapeless entries — the tile guards stay inactive for those.
	var footprint_measure := _measure_collision_footprint(run.preview, p_map)
	run.relative_tiles = footprint_measure.tiles
	run.measure_seat = footprint_measure.seat
	run.tile_overlap = _use_tile_overlap(p_map, not run.relative_tiles.is_empty(), run.anchor_mode)
	# One registry sweep per run; the candidate queries are sweep-free.
	if _world_registry != null:
		if run.tile_overlap:
			run.committed_tiles = _committed_tile_union(p_map, _world_registry.get_roots_2d())
		else:
			_world_registry.prune_dead_records()
	run.manager = _indicator_context.get_manager() if _indicator_context != null else null
	run.can_validate = is_instance_valid(run.preview) and run.manager != null \
		and _states != null and _states.targeting != null
	run.entry_ignore = p_entry.ignore_base_rules == true
	run.profile_ignore = PlacementRuleResolver.any_profile_ignores_base(p_entry.profiles)
	# Cheap geometric filters run first (pure math, no scene mutation), so
	# the expensive indicator rebuild + rule validation runs only for
	# survivors. Rotation stays live throughout, exactly as the commit sees it.
	run.live_rotation = run.preview.global_rotation if run.can_validate else 0.0
	run.anchor_offset = ScenePlacementEntry.cell_anchor_offset(run.anchor_mode, p_map.tile_set.tile_size)
	return run


## Decides one candidate seat of an ordered sim and, on acceptance, records
## it in [param p_sim].
func _sim_candidate(p_run: _SimRun, p_sim: OrderedSim, p_cell: Vector2i) -> _SimVerdict:
	var map := p_run.map
	# No tile-data pre-filter here: valid anchors include empty cells (a box
	# resting on support below has no tile data of its own). The
	# bounds/collision rules below mirror the commit verdict.
	var seated_pos: Vector2 = map.to_global(map.map_to_local(p_cell)) + p_run.anchor_offset
	var rect := SmoothPlacementService._world_rect_for(seated_pos, p_run.footprint, p_run.live_rotation)
	# Marker geometry is what the drag ghost draws, so a zero-area rect is
	# invisible feedback even though the sim accepted the cell. A GRID entry
	# that never authors `footprint_2d` (the smooth-placement footprint)
	# would otherwise get no per-object marker at all. Fall back to one cell:
	# validation is untouched because `_rect_overlaps_any` and
	# `find_conflict_2d` already ignore zero-area rects, so this only changes
	# what gets drawn.
	var marker_rect := rect
	if not (marker_rect.size.x > 0.0 and marker_rect.size.y > 0.0):
		marker_rect = _cell_rect_for(seated_pos, map.tile_set.tile_size, p_run.live_rotation)
	# Tile grids compare collision-measured tile sets instead of world AABBs:
	# on isometric maps diamond-adjacent blocks share AABB area while only
	# sharing an edge, and on square/hex maps GRID entries never author
	# footprint_2d so their world rects are zero-area and the AABB guard is a
	# no-op — same rule, exact topology.
	var shifted: Array[Vector2i] = []
	if p_run.tile_overlap:
		shifted = _shifted_tiles(map, p_run.measure_seat, p_cell, p_run.relative_tiles)
	if _world_registry != null:
		var committed_hit := false
		if p_run.tile_overlap:
			committed_hit = _tiles_intersect_any(shifted, p_run.committed_tiles)
		else:
			committed_hit = _world_registry.find_conflict_2d(rect, null, false) != null
		if committed_hit:
			return _SimVerdict.SKIP
	if p_run.tile_overlap:
		if _tiles_intersect_any(shifted, p_run.accepted_union):
			return _SimVerdict.SKIP
	elif _rect_overlaps_any(rect, p_sim.rects):
		return _SimVerdict.SKIP
	if p_run.can_validate:
		p_sim.validated += 1
		if not _sim_validate_seat(p_run, p_cell):
			return _SimVerdict.RETRY
		append_batch_collision(p_run.preview)
	p_sim.cells.append(p_cell)
	p_sim.rects.append(marker_rect)
	for tile: Vector2i in shifted:
		p_run.accepted_union[tile] = true
	return _SimVerdict.ACCEPT


## Mirrors try_build's per-cell order: seat, indicators, rule validation —
## via the fail-fast boolean verdict (same accept/reject, no per-seat logging
## or issue assembly). Full indicator setup runs once per sim run, on the
## first validated cell; later cells re-seat the same preview and rigidly
## shift the same indicator set (translation-invariant: same preview,
## rotation, rules), so a big rect drag validates N seats with one setup
## instead of N tear-down/rebuild cycles. Verdicts are identical: rules read
## live indicator positions plus live ShapeCast queries per seat.
func _sim_validate_seat(p_run: _SimRun, p_cell: Vector2i) -> bool:
	var preview := p_run.preview
	var seat_before: Vector2 = preview.global_position
	PlacementPositioning2DUtils.seat_object_on_cell(preview, p_cell, p_run.map, p_run.anchor_mode)
	if not p_run.setup_done:
		_try_setup(preview, p_run.scene_entry, p_run.scene_entry.placement_rules,
			p_run.entry_ignore, p_run.profile_ignore)
		p_run.setup_done = true
	else:
		p_run.manager.translate_indicators(preview.global_position - seat_before)
	# No ensure_fresh_collision_state() here: the validator re-queries live
	# ShapeCast state per seat itself, and the run's restore refreshes the
	# cursor indicators once. A per-cell refresh would re-validate the same
	# seats twice.
	return p_run.manager.validate_placement_fast()


## Exposes earlier batch seats to the same collision rules before Godot's
## broadphase registers newly committed bodies. The caller clears the scope.
func append_batch_collision(p_node: Node2D) -> void:
	for source: CollisionObject2D in PlacementSearchUtils.get_collision_object_2ds(p_node):
		if not source is PhysicsBody2D:
			continue
		for owner_id: int in source.get_shape_owners():
			if source.is_shape_owner_disabled(owner_id):
				continue
			var transform := source.global_transform * source.shape_owner_get_transform(owner_id)
			for shape_index: int in source.shape_owner_get_shape_count(owner_id):
				_states.targeting.projected_body_shapes.append(GridTargetingState.ProjectedBodyShape.new(
					source.shape_owner_get_shape(owner_id, shape_index), transform, source.collision_layer))


## Footprint-aware placement budget for one object-drag gesture: the raw
## placement budget divided by the entry's footprint in whole tiles (at
## least 1), so a gesture's total instantiated volume stays bounded whether
## the entry is a 1x1 fence or a 7x5 smithy. Always returns at least 1.
static func effective_drag_cap(
	p_entry: ScenePlacementEntry,
	p_tile_size: Vector2i,
	p_max_placements: int,
) -> int:
	var budget := maxi(1, p_max_placements)
	if p_entry == null or p_tile_size.x <= 0 or p_tile_size.y <= 0:
		return budget
	var footprint: Vector2 = p_entry.footprint_2d if "footprint_2d" in p_entry else Vector2.ZERO
	if footprint.x <= 0.0 or footprint.y <= 0.0:
		return budget
	var tiles := maxi(1, int(ceil(footprint.x / float(p_tile_size.x)))) \
		* maxi(1, int(ceil(footprint.y / float(p_tile_size.y))))
	return maxi(1, budget / tiles)


## One-cell world rect centred on [param p_position], rotated with the live
## preview. Marker-only fallback for entries that author no
## [member ScenePlacementEntry.footprint_2d]: their smooth-footprint AABB is
## zero-area, which draws as nothing, so a GRID drag would show no per-object
## marker even though the simulation accepted the cell. Sized from the map's
## real tile size rather than a constant, so it matches the grid the player
## sees. Never used for validation.
static func _cell_rect_for(p_position: Vector2, p_tile_size: Vector2i, p_rotation: float) -> Rect2:
	var size := Vector2(p_tile_size)
	if not (size.x > 0.0 and size.y > 0.0):
		return Rect2(p_position, Vector2.ZERO)
	return Transform2D(p_rotation, p_position) * Rect2(-size * 0.5, size)


## Local positive-area overlap, mirroring the PlacementWorldRegistry
## policy (boundary-only contact is valid): accepted-earlier cells are not
## committed records yet, so the gesture's own footprint set is checked here.
static func _rect_overlaps_any(p_rect: Rect2, p_rects: Array[Rect2]) -> bool:
	if not (p_rect.size.x > 0.0 and p_rect.size.y > 0.0):
		return false
	for other in p_rects:
		if not (other.size.x > 0.0 and other.size.y > 0.0):
			continue
		var a_end := p_rect.position + p_rect.size
		var b_end := other.position + other.size
		if p_rect.position.x < b_end.x and a_end.x > other.position.x \
			and p_rect.position.y < b_end.y and a_end.y > other.position.y:
			return true
	return false


## Tile-set overlap applies on square/isometric/hex grids with a CENTER
## seat and measurable collision. On isometric maps diamond-adjacent blocks
## share AABB area while only sharing an edge, and on square/hex maps GRID
## entries never author footprint_2d so their world rects are zero-area and
## the AABB guard can never fire — the collision-measured tile sets (see
## PlacementGeometryUtils.collision_covered_tiles) are the exact comparator
## in both cases. Other layouts/anchors keep the world-AABB path,
## and shapeless entries keep the fail-open path (status quo both).
static func _use_tile_overlap(p_map: TileMapLayer, p_has_tiles: bool,
	p_anchor_mode: ScenePlacementEntry.CellAnchorMode) -> bool:
	if p_map == null or not is_instance_valid(p_map) or p_map.tile_set == null:
		return false
	match p_map.tile_set.tile_shape:
		TileSet.TILE_SHAPE_SQUARE, TileSet.TILE_SHAPE_ISOMETRIC, TileSet.TILE_SHAPE_HEXAGON:
			pass
		_:
			return false
	if p_anchor_mode != ScenePlacementEntry.CellAnchorMode.CELL_CENTER:
		return false
	return p_has_tiles


## Seat-relative footprint: the preview's measured tiles minus its seat
## cell, plus the seat itself (hex translation needs its row parity).
## Coverage is translation-invariant for CENTER seats (every seat is
## a cell center, so the phase locks), and live rotation is already baked
## into the global measurement — one computation per sim/commit run, then
## per-candidate anchors shift by their cell.
static func _measure_collision_footprint(p_preview: Node2D, p_map: TileMapLayer) -> FootprintMeasure:
	var measure := FootprintMeasure.new()
	if p_preview == null or not is_instance_valid(p_preview):
		return measure
	var covered := PlacementGeometryUtils.collision_covered_tiles(p_preview, p_map)
	if covered.is_empty():
		return measure
	measure.seat = p_map.local_to_map(p_map.to_local(p_preview.global_position))
	for tile: Vector2i in covered:
		measure.tiles.append(tile - measure.seat)
	return measure


static func _tiles_intersect_any(p_tiles: Array[Vector2i], p_union: Dictionary) -> bool:
	for tile: Vector2i in p_tiles:
		if p_union.has(tile):
			return true
	return false


## Seat-relative footprint tiles as absolute cells at [param p_cell]. Square
## and isometric offset deltas are translation-invariant, so plain addition
## is exact there; hex deltas are row-parity dependent and translate through
## cube space instead.
static func _shifted_tiles(p_map: TileMapLayer, p_measure_seat: Vector2i,
	p_cell: Vector2i, p_relative: Array[Vector2i]) -> Array[Vector2i]:
	if p_map != null and is_instance_valid(p_map) and p_map.tile_set != null \
		and p_map.tile_set.tile_shape == TileSet.TILE_SHAPE_HEXAGON:
		return BrushShapeGenerator.hex_translate_tiles(p_measure_seat, p_cell, p_relative)
	var absolute: Array[Vector2i] = []
	for offset: Vector2i in p_relative:
		absolute.append(p_cell + offset)
	return absolute


## Tile-set conflict at a single commit seat. Ordered simulations reuse the
## same live committed union for their whole synchronous run.
func _find_tile_conflict(p_map: TileMapLayer, p_measure_seat: Vector2i, p_cell: Vector2i,
	p_relative: Array[Vector2i], p_roots: Array[Node2D]) -> bool:
	return _tiles_intersect_any(_shifted_tiles(p_map, p_measure_seat, p_cell, p_relative),
		_committed_tile_union(p_map, p_roots))


## Read-only projection of live registered GRID body footprints on this map.
## Measure each root once per run instead of once per candidate seat; moves
## and changes between runs are observed without a persistent footprint copy.
func _committed_tile_union(p_map: TileMapLayer, p_roots: Array[Node2D]) -> Dictionary[Vector2i, bool]:
	var occupied: Dictionary[Vector2i, bool] = {}
	if _world_registry == null:
		return occupied
	for root in p_roots:
		if root == null or not is_instance_valid(root):
			continue
		var record := _world_registry.get_record_for_root(root)
		if record == null or record.dimension != PlacementWorldRecord.Dimension.TWO_D \
			or record.coordinate_mode != PlacementWorldRecord.CoordinateMode.GRID:
			continue
		for tile: Vector2i in PlacementGeometryUtils.collision_covered_tiles(root, p_map):
			occupied[tile] = true
	return occupied

func _resolve_anchor_mode(p_entry: ScenePlacementEntry) -> ScenePlacementEntry.CellAnchorMode:
	return PlacementSettings.resolve_cell_anchor(p_entry, _building_settings)

func _emit_preview_diagnostic(p_entry: ScenePlacementEntry, p_preview: Node2D) -> void:
	if not _preview_diagnostic_sink.is_valid() or p_preview == null:
		return
	# The ternary form (`_report.get_issues() if _report != null else [] as
	# Array[String]`) evaluates the empty literal as an UNTYPED Array and then
	# fails to assign it to the inferred Array[String], which aborts this
	# function on the first preview of a session -- before the sink is called,
	# so the first preview produced no diagnostic at all (#1481). Build the
	# typed value first and keep both branches Array[String].
	var issues: Array[String] = []
	if _report != null:
		issues = _report.get_issues()
	var evidence := PlacementPreviewEvidence.new()
	evidence.dimension = &"2d"
	evidence.coordinate_mode = &"GRID"
	evidence.mount_mode = &"CELL"
	evidence.definition_key = p_entry.resource_path if p_entry != null else ""
	evidence.target = p_preview.global_position
	evidence.resolved = p_preview.global_transform
	evidence.valid = issues.is_empty()
	evidence.reason = &"none" if issues.is_empty() else StringName(issues[0])
	_preview_diagnostic_sink.call(evidence.to_dictionary())


## Emits the decision evidence for a refused 2D build attempt.
##
## The 3D service emits this for every attempt; the 2D path needs it too, or
## "which rule refused this cell" exists only as a console line. A committed
## attempt is not a decision worth recording: the preview evidence already
## covers the valid case.
func _emit_decision_diagnostic(p_entry: ScenePlacementEntry, p_report: PlacementReport) -> void:
	if not _decision_diagnostic_sink.is_valid() or p_report == null:
		return
	if p_report.is_successful():
		return
	var issues := p_report.get_issues()
	var failed_rules: Array[String] = []
	var results := p_report.get_validation_results()
	if results != null:
		for rule: PlacementRule in results.rule_results.keys():
			var rule_result: RuleResult = results.rule_results[rule]
			if rule_result == null:
				continue
			for issue: String in rule_result.get_issues():
				failed_rules.append("%s: %s" % [String(rule_result.rule_id), issue])
	_decision_diagnostic_sink.call({
		"dimension": "2d",
		"coordinate_mode": "GRID",
		"mount_mode": "CELL",
		"entry": p_entry.resource_path if p_entry != null else "",
		"cell": _targeting_tile(),
		"valid": p_report.is_successful(),
		"reason": "none" if issues.is_empty() else issues[0],
		"issues": issues,
		"failed_rules": failed_rules,
	})


## Committed node + entry that OCCUPIES [param p_cell] with a CELL mount, or
## an empty pair. A surface stack is addressed by the cell the HOST occupies,
## so a stackable is never its own host: only the object that took the cell
## answers, which is what keeps a stack from growing on itself.
##
## Reads the committed world rather than the socket index, so a host whose
## record predates surface stacking (or was restored without a mount) is still
## discoverable — the fallback derives the cell from the node's own seat.
func _surface_host_at(p_cell: Vector2i) -> Dictionary:
	var empty := {"node": null, "entry": null}
	if _world_registry == null:
		return empty
	_world_registry.prune_dead_records()
	for root: Node2D in _world_registry.get_roots_2d():
		var record := _world_registry.get_record_for_root(root)
		if record == null or record.scene_entry == null:
			continue
		# A stacked object is addressed through its host's cell, so it must
		# not answer as the occupant of that cell.
		if PlacementMount2D.from_dict(record.mount_data) != null \
				and PlacementMount2D.from_dict(record.mount_data).is_surface():
			continue
		if _record_seat_cell(record) == p_cell:
			return {"node": root, "entry": record.scene_entry}
	return empty


## The grid cell a committed 2D record occupies: its mount's host cell when it
## carries one, otherwise the cell its placed node actually sits on. The
## fallback is what makes a plain CELL record (which historically saved an
## empty mount dict) answerable at all.
func _record_seat_cell(p_record: PlacementWorldRecord) -> Vector2i:
	var mount := PlacementMount2D.from_dict(p_record.mount_data) if p_record != null else null
	if mount != null and not mount.is_surface():
		return mount.host_cell
	var root := p_record.root() as Node2D if p_record != null else null
	var map := _target_map()
	if root == null or map == null:
		return Vector2i.ZERO
	return map.local_to_map(map.to_local(root.global_position))


func _target_map() -> TileMapLayer:
	if _states == null or _states.targeting == null:
		return null
	var map := _states.targeting.target_map
	return map if map != null and is_instance_valid(map) else null


func _target_tile_size() -> Vector2i:
	var map := _target_map()
	if map == null or map.tile_set == null:
		return Vector2i.ONE
	var size: Vector2i = map.tile_set.tile_size
	return size if size.x > 0 and size.y > 0 else Vector2i.ONE


## Resolves where [param p_entry] would go if committed right now on the
## cell under the cursor, and reports whether that placement is legal.
##
## Returns [code]{"mount": PlacementMount2D, "issues": Array[String]}[/code].
## [code]mount[/code] is null only when the entry is not a stackable or no
## committed host offers a surface at the targeted cell — a stackable then
## falls back to a CELL mount, which keeps it scene_entry on bare ground instead
## of making it unplaceable.
##
## A stackable whose host is present but whose surface is FULL returns a null
## mount AND a non-empty [code]issues[/code] naming the cell and slot, so the
## caller can refuse with coordinates rather than silently dropping to the
## floor and placing it somewhere the player did not aim.
func resolve_surface_placement(p_entry: ScenePlacementEntry) -> SurfacePlacementResult:
	var result := SurfacePlacementResult.new()
	if p_entry == null or not p_entry.stacks_on_surface:
		return result
	var cell := _targeting_tile()
	var host := _surface_host_at(cell)
	var host_node := host.get("node", null) as Node2D
	var host_entry := host.get("entry", null) as ScenePlacementEntry
	if host_node == null or not is_instance_valid(host_node):
		return result
	if not ObjectSurfaceValidation2D.offers_surface(host_entry):
		return result
	var mount := ObjectSurfaceValidation2D.first_free_mount(
		cell, host_entry, get_surface_registry())
	if mount == null:
		# The host is there and offers a surface, but every socket is taken.
		# Refuse with coordinates; do not fall back to the floor.
		var width := ObjectSurfaceValidation2D.host_slot_count(host_entry)
		result.issues = ["%s at cell %s has no free surface slot (all %d are taken)." % [
			str(host_entry.display_name), str(cell), width]]
		return result
	# Passed as a Callable rather than read directly, so validation stays
	# independent of how this service happens to index committed nodes.
	var verdict := ObjectSurfaceValidation2D.can_place_on_surface(
		mount, get_surface_registry(), _surface_host_at, null)
	if not verdict.ok():
		result.issues = [verdict.message]
		return result
	mount.entry = host_entry
	result.mount = mount
	return result



## Seats [param p_preview] on the surface socket [param p_mount] names and
## records it for the commit. Returns false when the mount is null or no host
## is available, leaving the preview on its ordinary cell seat.
##
## The offset is converted from the host's grid-local surface with the LIVE
## tile size (see [method PlacementMount2D.seat_offset_pixels]); no pixel
## geometry is cached, so one catalog works at any zoom. The band is applied
## as a vertical rise, which is what "stacked height in cells" means in 2D:
## band 1 sits one cell above the host's own top surface.
func _seat_preview_on_surface(p_preview: Node2D, p_mount: PlacementMount2D) -> bool:
	if p_preview == null or p_mount == null:
		return false
	var host := _surface_host_at(p_mount.host_cell)
	var host_node := host.get("node", null) as Node2D
	var host_entry := host.get("entry", null) as ScenePlacementEntry
	if host_node == null or not is_instance_valid(host_node):
		return false
	var offset := PlacementMount2D.seat_offset_pixels(
		host_entry.surface_size_2d_cells, p_mount.slot_index, _target_tile_size())
	# One cell of rise per band above the host's own surface.
	offset.y -= float(p_mount.host_slot) * float(_target_tile_size().y)
	p_preview.global_position = host_node.global_position + offset
	_preview_surface_mount = p_mount
	return true


## Points the live preview at the surface socket under the cursor, or clears
## the pending mount when the entry is a plain CELL placement.
##
## Public so [method GridPlacementHost._tick_surface_preview] resolves the
## socket exactly once per cursor move instead of only at commit, and so a test
## can assert where the ghost would land without committing. A refusal leaves
## the preview on its cell seat and reports the reason — it never shows a
## legal-looking ghost for a placement the commit will reject.
func update_surface_preview() -> Array[String]:
	_preview_surface_mount = null
	var scene_entry := _preview_entry
	if scene_entry == null or not scene_entry.stacks_on_surface:
		return [] as Array[String]
	var resolved := resolve_surface_placement(scene_entry)
	# Returned as a copy so a caller can append its own finding to the list.
	if not resolved.issues.is_empty():
		return resolved.issues.duplicate()
	var mount := resolved.mount
	if mount == null:
		return [] as Array[String]
	_seat_preview_on_surface(get_preview(), mount)
	return [] as Array[String]


func _get_preview_builder() -> PreviewBuilder:
	if _preview_builder == null:
		_preview_builder = _make_preview_builder()
	return _preview_builder


func _make_preview_builder() -> PreviewBuilder:
	if _building_settings == null or _states == null:
		return null
	return PreviewBuilder.new(_building_settings, _states.targeting, _states.building)


func _get_instantiator_service() -> PlacementInstantiatorService:
	if _instantiator_service == null:
		_instantiator_service = PlacementInstantiatorService.new()
		if _indicator_context != null:
			_instantiator_service._indicator_context = _indicator_context
		if _states != null and _states.building != null:
			_instantiator_service._placement_state = _states.building
		if _building_settings != null:
			_instantiator_service._placement_settings = _building_settings
	return _instantiator_service


## Sets up manual targeting + indicator rules for the preview instance.
## Sets up manual targeting + indicator rules for the preview instance so
## the host path produces correct indicator/rule state.
func _try_setup(
	p_preview_instance: Node,
	p_entry: ScenePlacementEntry,
	p_entry_rules: Array[PlacementRule],
	p_ignore_base_rules: bool = false,
	p_profile_ignore: bool = false,
) -> PlacementReport:
	assert(p_preview_instance != null, "[ObjectPlacementService] _try_setup requires a valid preview instance")
	var manager := _indicator_context.get_manager()
	var targeting_state := _states.targeting

	# Set manual targeting mode — prevents TargetingShapeCast2D from overwriting target.
	targeting_state.set_manual_target(p_preview_instance)

	# Collect category rules from the scene_entry's tags for three-tier resolution.
	var category_rules: Array[PlacementRule] = []
	if p_entry != null and p_entry.profiles.size() > 0:
		category_rules = PlacementProfile.resolve_category_rules(p_entry.profiles)

	return manager.try_setup(p_entry_rules, targeting_state, p_ignore_base_rules, category_rules, p_profile_ignore)


## Terminalizes a rejection on the report's canonical lifecycle with the
## dispatch's plugin attempt id and opaque consumer correlation, so direct
## service callers and host dispatch observe the same correlated result.
func _reject_report(
	p_report: PlacementReport,
	p_reason: StringName,
	p_attempt_id: StringName,
	p_correlation_context: Dictionary,
) -> void:
	var lifecycle := p_report.get_lifecycle_result()
	if lifecycle == null:
		lifecycle = PlacementLifecycleResult.new(PlacementLifecycleResult.OP_COMMIT,
			p_attempt_id, p_correlation_context.duplicate(true))
	else:
		if p_attempt_id != &"":
			lifecycle.attempt_id = p_attempt_id
		if lifecycle.correlation_context.is_empty():
			lifecycle.correlation_context = p_correlation_context.duplicate(true)
	p_report.set_lifecycle_result(lifecycle)
	lifecycle.reject(p_reason)


## Why the last [method _build_instance] returned null because a rule failed
## to apply (see [member PlacementInstantiatorService.last_apply_issues]).
func _last_build_apply_issues() -> Array[String]:
	return _instantiator_service.last_apply_issues if _instantiator_service != null else [] as Array[String]


## Callback for PlacementBuildOrchestrator.run_build: instantiates the
## scene into the world.
func _build_instance(p_entry: ScenePlacementEntry) -> Node2D:
	if _world_registry == null:
		PlacementLogger.error("[ObjectPlacementService] _build_instance: world registry unavailable.")
		return null
	var service := _get_instantiator_service()
	if service == null:
		PlacementLogger.error("[ObjectPlacementService] _build_instance: instantiator service unavailable.")
		return null
	var preview := get_preview()
	if preview == null:
		PlacementLogger.warn("[ObjectPlacementService] _build_instance: no preview instance to instantiate from.")
		return null
	var instance := service.instantiate_building(p_entry, preview)
	if instance == null:
		return instance
	var scene_entry_instance := PlacementSearchUtils.find_first(instance, SceneEntryInstance) as SceneEntryInstance
	if scene_entry_instance == null \
		or not SceneEntryInstance.is_valid_placement_instance_id(scene_entry_instance.placement_instance_id):
		instance.free()
		return null
	var footprint := p_entry.footprint_2d
	var world_rect := SmoothPlacementService._world_rect_for(
		instance.global_position, footprint, instance.global_rotation)
	# The mount this commit actually claims. A stackable over a host takes the
	# SURFACE socket the preview resolved; everything else keeps a CELL mount,
	# which the registry still reads the same as the legacy empty marker. Every
	# caller below dereferences this, so it is never null by construction —
	# returning a CELL mount rather than null is what keeps a missing or
	# refused surface from becoming a null-dereference mid-commit.
	var mount := _commit_mount_for(p_entry)
	var projections := PlacementWorldProjections.new()
	projections.identity_lookup = scene_entry_instance.placement_instance_id
	# A stacked object deliberately sits ON its host, so its rect always
	# overlaps the host's. Presenting that rect as cell occupancy would make
	# the registry refuse every surface commit (and would evict the host), and
	# it would also let a second stackable claim the cell the host holds. The
	# host keeps the cell; the stacked object lives in the socket table, the
	# same split the 3D TOP mount makes with null socket evidence.
	var occupancy_evidence: Variant = world_rect
	if mount.is_surface():
		occupancy_evidence = null
		projections.surface_socket = mount.slot_key()
		projections.has_surface_socket = true
	else:
		projections.grid_occupancy = SmoothOccupancyRegistry2D.Entry2D.new(instance, footprint, instance.global_position, instance.global_rotation)
	var record := _world_registry.register(
		scene_entry_instance.placement_instance_id,
		instance,
		p_entry,
		PlacementWorldRecord.Dimension.TWO_D,
		PlacementWorldRecord.CoordinateMode.GRID,
		mount.to_dict(),
		occupancy_evidence,
		instance.global_transform,
		projections,
		_on_world_record_exiting,
	)
	if record == null:
		instance.free()
		return null
	# Only a SURFACE mount holds a socket. A CELL mount claims no surface slot,
	# so registering it would put a key in the band ledger nothing can ever
	# free — the "surface fills up permanently" leak the registry warns about.
	if mount.is_surface() and not mount.apply_to(get_surface_registry(), instance, p_entry):
		# The socket was refused after the record landed. Roll the record back
		# rather than leave a placed object the world cannot account for.
		_world_registry.remove_root(instance)
		instance.free()
		return null
	return instance


## The mount this commit claims, re-resolved from the LIVE world rather than
## read off the preview. Never null: a CELL mount is the floor fallback.
##
## Re-resolving matters: between the preview tick and the confirm, another
## object can take the socket the ghost was drawn on. Trusting the preview's
## mount here would hand two objects the same slot and let the second evict the
## first. A mount that is no longer legal falls back to the CELL seat — and a
## stackable over a full surface is refused by [method try_build] before it
## ever reaches this point, so the fallback here is a defence in depth rather
## than the refusal's home.
func _commit_mount_for(p_entry: ScenePlacementEntry) -> PlacementMount2D:
	if p_entry == null or not p_entry.stacks_on_surface:
		return PlacementMount2D.for_cell(_targeting_tile(), p_entry)
	var resolved := resolve_surface_placement(p_entry)
	# A null mount with no issues means "no host here" — the floor fallback,
	# not a refusal. Falling through to the null return here would leave the
	# commit dereferencing nothing.
	var mount := resolved.mount
	if mount != null:
		return mount
	if not resolved.issues.is_empty():
		PlacementLogger.warn("[ObjectPlacementService] surface commit refused: %s" % str(resolved.issues))
	return PlacementMount2D.for_cell(_targeting_tile(), p_entry)


## Removes [param p_node]'s record from the world registry without freeing it.
## Returns false when no registry is bound or the removal is refused.
##
## The surface socket is released as part of the same transaction, not after
## it: a node removed without releasing keeps its slot forever, so the host's
## surface silently fills up and every later stackable is refused with no
## object there to explain why.
func unregister_placed_node(p_node: Node2D) -> bool:
	if _world_registry == null:
		return false
	var record := _world_registry.get_record_for_root(p_node)
	if record == null:
		return false
	return _remove_record_releasing_surface(record, p_node)


## Authoritative save metadata for a placed root, the 2D counterpart of
## [method ObjectPlacementService3D.get_save_metadata].
##
## Returns a "mount" dict, the entry, and the world record's save
## representation, so a 2D save/load path can persist a SURFACE mount exactly
## as the 3D demo persists a TOP mount. Empty when [param p_node] is not a
## committed placement: a scene-only SceneEntryInstance has no authoritative
## record, and inventing one here would write a mount nothing validates.
##
## The "mount" value is the mount dict VERBATIM, including the empty dict that
## means "derive CELL from transform". Substituting a synthesized CELL mount
## for it would turn every legacy 2D save into an explicit one and change what
## a restored record reports.
func get_save_metadata(p_node: Node2D) -> Dictionary:
	if p_node == null or _world_registry == null:
		return {}
	var record := _world_registry.get_record_for_root(p_node)
	if record == null:
		return {}
	return {
		"mount": record.mount_data.duplicate(true),
		"entry": record.scene_entry,
		"record": record.to_save_data(),
	}


## Updates [param p_node]'s world record after a move or rotate, re-reading its
## occupancy for [param p_entry]. Returns false when no registry is bound or
## the node is not registered.
func update_placed_node(p_node: Node2D, p_entry: ScenePlacementEntry) -> bool:
	if _world_registry == null or p_node == null or p_entry == null:
		return false
	var moved := PlacementWorldProjections.new()
	moved.grid_occupancy = SmoothOccupancyRegistry2D.Entry2D.new(p_node, p_entry.footprint_2d, p_node.global_position, p_node.global_rotation)
	return _world_registry.update_root(p_node, p_node.global_transform, SmoothPlacementService._world_rect_for(p_node.global_position, p_entry.footprint_2d, p_node.global_rotation), moved)


func _on_world_record_exiting(p_record: PlacementWorldRecord, p_force: bool = false) -> bool:
	if p_record == null or _world_registry == null:
		return false
	# GRID has no second 2D adapter registry, but it still owns the surface
	# socket projection. Route removal through the same compensating
	# transaction so a failure cannot drop the world record or identity
	# first, and so the socket comes back if the removal is rolled back.
	# The force flag forwards so tree-exit skips the hook and never rolls back.
	var node := p_record.root() as Node2D
	return _remove_record_releasing_surface(p_record, node, p_force)


## Removes [param p_record] through the compensating transaction, releasing
## [param p_node]'s surface socket in the same step.
##
## One helper for both the explicit [method unregister_placed_node] path and
## the tree-exit path, so a demolish and a scene teardown cannot diverge in
## whether the socket comes back.
func _remove_record_releasing_surface(
	p_record: PlacementWorldRecord,
	p_node: Node2D,
	p_force: bool = false,
) -> bool:
	if p_record == null or _world_registry == null:
		return false
	# Capture BEFORE the removal: release() erases the node's record, so a
	# restore hook that read it afterwards would find nothing and could not put
	# the socket back on a rollback. The 3D service captures its mount the same
	# way, for the same reason.
	var snapshot := _surface_registry.mount_of(p_node) if _surface_registry != null else null
	# ONE bind, carrying both values in an array. Chaining .bind().bind()
	# PREPENDS in this engine — bind(node).bind(mount) delivers
	# (record, mount, node), swapping the two arguments and raising a type
	# error at the hook. A single array bind keeps the order the signature
	# declares and cannot be transposed by a later edit.
	return _world_registry.remove_transaction(
		p_record.placement_instance_id,
		_remove_grid_projection.bind(p_node),
		_restore_grid_projection.bind([p_node, snapshot] as Array),
		p_record.generation,
		p_force,
	)


## Releases [param p_node]'s surface socket inside the removal transaction.
##
## Returns true when there was nothing to release, so a plain CELL removal
## (the overwhelmingly common case) is not reported as a failed projection.
func _remove_grid_projection(_p_record: PlacementWorldRecord, p_node: Node2D) -> bool:
	if _surface_registry == null or p_node == null:
		return true
	_surface_registry.release(p_node)
	return true


## Puts a released socket back when the removal transaction rolls back, from
## the mount captured before the release. A slot another node took in the
## meantime is not stolen: the restore reports false so the transaction
## surfaces the conflict instead of double-booking it.
##
## [param p_captured] is the [code][node, mount][/code] pair bound by
## [method _remove_record_releasing_surface], as ONE array because a chained
## bind transposes its arguments in this engine.
func _restore_grid_projection(
	_p_record: PlacementWorldRecord,
	p_captured: Array,
) -> bool:
	if _surface_registry == null or p_captured.size() < 2:
		return true
	var node := p_captured[0] as Node2D
	var mount := p_captured[1] as PlacementMount2D
	if node == null or mount == null:
		return true
	return _surface_registry.restore(node, mount)


## Callback for PlacementBuildOrchestrator.run_build: emits the build
## result on the session's PlacementState. Success/failure is read from
## [member PlacementActionData.report] by consumers.
func _emit_build_signal(
	p_report: PlacementReport,
	p_build_type: PlacementEnums.PlacementType,
	_p_success: bool,
	p_entry: ScenePlacementEntry,
) -> void:
	if _states == null or _states.building == null:
		return
	var action_data := PlacementActionData.build_object_action(
		p_entry,
		p_report,
		p_build_type,
		p_entry,
		&"",
		PlacementActionData.INVALID_CELL,
		0,
	)
	_states.building.action_performed.emit(action_data)
