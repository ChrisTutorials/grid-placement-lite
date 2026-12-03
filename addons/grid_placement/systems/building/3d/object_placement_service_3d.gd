## Scene-free 3D object placement service.
##
## Owns preview/commit orchestration for 3D sessions. CELL validity is delegated
## to [PlacementValidation3D], including optional physics-backed surface support;
## EDGE/FACE/TOP/socket policy remains on the same shared validation seam.
class_name ObjectPlacementService3D
extends RefCounted

const _PreviewDiagnostics3D = preload("res://addons/grid_placement/systems/building/3d/object_placement_preview_diagnostics_3d.gd")

signal object_placed(p_cell: Vector3i, p_node: Node3D, p_entry: ScenePlacementEntry)
signal preview_validity_changed(p_valid: bool)
signal active_entry_changed(p_entry: ScenePlacementEntry)

const MISS := GridCellRaycaster3D.MISS

## Refusal text for a provider that cannot move because other pieces are
## mounted on it. Same wording contract as the host move/rotate gate
## ([code]ManipulationSettings.failed_object_has_dependents[/code]) so the
## player reads one message for one rule, whichever layer refuses.
const move_refusal_has_dependents := "%s has attached items; remove them first."

var _grid: GridMap
var _objects_parent: Node3D
var _settings: ObjectPlacementSettings3D
var _world_registry: PlacementWorldRegistry
var _lifecycle_allocator: PlacementLifecycleAllocator
var _world_id: StringName = &""
var _session_id: StringName = &""

var _active_entry: ScenePlacementEntry
var _ghost: Node3D
var _ghost_valid: bool = false
## Placed node currently hidden because a valid same-type replacement
## previews over its mount. Restored on the next preview update, clear,
## entry switch, or replace commit — never left invisible.
var _preview_hidden_replaced: Node3D = null
## Session-cached ghost tint. Owned here, fed the authoritative ghost
## transform and validity per call — presentation only, never authority.
var _ghost_tint := ObjectPlacementGhostTint3D.new()
## Opt-in presentation for the preview: ground contact ring. Owned here,
## updated from the authoritative ghost transform and validity only.
var _contact_ring := PlacementContactRing3D.new()
var _preview_cell: Vector3i = MISS
## Cursor cell whose preview a consumer cleared. The per-frame hover tick
## ([method tick_preview_cell]) stays clear there until the cursor resolves a
## different cell, because a clear means "draw nothing here", not "draw nothing
## for one frame". Explicit preview calls still pose the ghost, and selecting
## an entry drops the hold so the new entry previews at once.
var _preview_cleared_cell: Vector3i = MISS
var _preview_yaw_steps: int = 0

enum PreviewMount { NONE, CELL, EDGE, FACE, CORNER, TOP }
var _preview_mount: int = PreviewMount.NONE
## Edge the EDGE preview is posed on, or [constant Vector3i.ZERO] for any other mount.
var _preview_edge: Vector3i = Vector3i.ZERO

## Local index of every committed GRID mount (columns, edges, corners,
## faces, tops) and the mount each node sits on.
var _mounts := ObjectMountRegistry3D.new()
## Invalidates the stale tree-exit callbacks of placed nodes on each reset.
var _generation: int = 0
## Why the last [method update_placed_node] refused, or empty when it did not
## refuse for this reason. Read through [method get_last_move_refusal] so a
## caller can report the real reason instead of a generic failure.
var _last_move_refusal: String = ""

## Same-frame CELL validation cache (see object_placement_validation_cache_3d.gd).
## Preview, commit, and diagnostics reuse one evaluation per frame through it.
const ObjectPlacementValidationCache3D = preload("res://addons/grid_placement/systems/building/3d/object_placement_validation_cache_3d.gd")

var _validation_cache := ObjectPlacementValidationCache3D.new()

## Move-preview verdict cache. would_projection_apply_for_move runs every
## frame during a carry (TargetHighlight3D._process), but the translated
## mount only changes on discrete cell/socket steps, so the snapshot
## dry-run re-executes only when the source, translated mount, grid,
## settings, or mount revision changed since the last evaluation.
var _move_preview_cache_source: Node3D = null
var _move_preview_cache_mount: Dictionary = {}
var _move_preview_cache_grid: GridMap = null
var _move_preview_cache_settings: ObjectPlacementSettings3D = null
var _move_preview_cache_revision: int = -1
var _move_preview_cache_result: bool = true

## Drop verdict of the most recent [method update_placed_node] call: the full
## [PlacementValidation3D.Result] (valid on success), so the dispatch can
## report WHY a drop failed instead of a bare pass/fail. Written on every
## return path — never stale.
var _last_move_drop_result: PlacementValidation3D.Result


## Drop verdict of the most recent [method update_placed_node] call, or null
## before the first move commit. Valid on success; on failure the blocking
## reasons render through [method PlacementValidation3D.player_move_failure].
func get_last_move_drop_result() -> PlacementValidation3D.Result:
	return _last_move_drop_result

var _preview_diagnostic_sink: Callable
var _decision_diagnostic_sink: Callable

## Parked selection/preview state of every session other than the bound one,
## keyed by session id. Committed occupancy (the maps above and the shared
## [PlacementWorldRegistry]) is one world for all sessions; the selected
## entry, ghost, yaw, mount, and replace-hide are per player.
var _preview_slots := ObjectPlacementPreviewSlots3D.new()

## Binds the read-only preview evidence sink for host-observed spatial state.
func set_preview_diagnostic_sink(p_sink: Callable) -> void:
	_preview_diagnostic_sink = p_sink

## Binds validation decision evidence separately from spatial preview evidence.
func set_decision_diagnostic_sink(p_sink: Callable) -> void:
	_decision_diagnostic_sink = p_sink

## Binds the service to its scene: [param p_grid] is the GridMap that defines
## cells, [param p_objects_parent] receives placed nodes and the preview ghost,
## and [param p_world_registry] is the shared committed-occupancy authority
## (required for commits). The allocator, world id, and session id stamp each
## commit's [PlacementLifecycleResult]. [GridPlacementHost] fills the lifecycle
## fields when you pass the service to [method
## GridPlacementHost.set_object_placement_service_3d].
func configure(
	p_grid: GridMap,
	p_objects_parent: Node3D,
	p_settings: ObjectPlacementSettings3D = null,
	p_logger: PlacementLogger = null,
	p_world_registry: PlacementWorldRegistry = null,
	p_lifecycle_allocator: PlacementLifecycleAllocator = null,
	p_world_id: StringName = &"",
	p_session_id: StringName = &"",
) -> void:
	# Rebinding the coordinates or shared registry with live projections would
	# leave those roots indexed in the old world while commits target the new
	# one. Explicitly clear/dispose placements before switching scene contexts.
	var switching_world := _grid != null and (
		p_grid != _grid or p_objects_parent != _objects_parent
		or p_world_registry != _world_registry
	)
	if switching_world:
		if not _mounts.placed_nodes.is_empty():
			PlacementLogger.error("ObjectPlacementService3D: cannot reconfigure a different world while committed objects remain; clear or dispose the service first.")
			return
		# Reuse selections and yaw across an empty-world transition, but never
		# retain previews parented in the previous scene or hidden replacements
		# belonging to that scene. Parked sessions keep their selection/yaw.
		_set_preview_hidden_replaced(null)
		_contact_ring.dispose()
		_free_ghost()
		_preview_slots.free_ghosts()
	_grid = p_grid
	_objects_parent = p_objects_parent
	_settings = p_settings if p_settings != null else ObjectPlacementSettings3D.new()
	_world_registry = p_world_registry
	_lifecycle_allocator = p_lifecycle_allocator
	_world_id = p_world_id
	_session_id = p_session_id
	_invalidate_cell_validation_cache()

## Sets the allocator and identity stamped on commit lifecycle results without
## rebinding the scene. [param p_session_id] names the bound session's slot
## (see [method use_session]).
func configure_lifecycle(
	p_allocator: PlacementLifecycleAllocator = null,
	p_world_id: StringName = &"",
	p_session_id: StringName = &"",
) -> void:
	_lifecycle_allocator = p_allocator
	_world_id = p_world_id
	_session_id = p_session_id

## The placement settings in use (defaults when none were configured).
func get_settings() -> ObjectPlacementSettings3D:
	return _settings


## The GridMap that defines cells, or null before [method configure].
func get_grid() -> GridMap:
	return _grid
## True when the grid, objects parent, settings, and world registry are all set.
func is_configured() -> bool:
	# is_instance_valid (not != null): a level rebuild may free the grid
	# or parent under a live service; every try_place entry funnels here.
	return is_instance_valid(_grid) and is_instance_valid(_objects_parent) \
		and _settings != null and _world_registry != null
## True only when this service is already configured for the caller's exact
## scene context. A demo/controller adopting the host-owned service must not
## silently reuse another grid, placed-parent or committed-world registry.
## Null [param p_settings] means the caller did not author a settings resource;
## otherwise the authored resource must be the one already in use.
func is_bound_to_context(
	p_grid: GridMap,
	p_objects_parent: Node3D,
	p_world_registry: PlacementWorldRegistry,
	p_settings: ObjectPlacementSettings3D = null,
) -> bool:
	return is_configured() and _grid == p_grid \
		and _objects_parent == p_objects_parent \
		and _world_registry == p_world_registry \
		and (p_settings == null or _settings == p_settings)

## Selects [param p_entry] for the bound session's preview and commits (null
## clears it). Resets the preview yaw, frees the old ghost, and emits [signal
## active_entry_changed]. Prefer [method
## GridPlacementHost.select_entry_for_session] from game code so the
## session, UI, and place mode stay in step.
# @leaky-allowlist: state service whose setter is the public mutation API; active_entry_changed is that contract
func set_active_entry(p_entry: ScenePlacementEntry) -> void:
	if _active_entry == p_entry:
		return
	_set_preview_hidden_replaced(null)
	_active_entry = p_entry
	_preview_yaw_steps = 0
	# A new entry previews the cell it is aimed at, even when the previous
	# entry's clear held that same cell clear.
	_preview_cleared_cell = MISS
	_invalidate_cell_validation_cache()
	_free_ghost()
	_warm_entry_span(p_entry)
	active_entry_changed.emit(p_entry)

## The bound session's selected entry, or null.
func get_active_entry() -> ScenePlacementEntry:
	return _active_entry


## Binds [param p_session_id]'s selection and preview slot. The previous
## session's entry, ghost, yaw, mount, and hidden replace target are parked
## as they are (its ghost stays in the world where that player left it), and
## the bound session's are restored, or start empty on first use. Commits
## record the bound session id. Occupancy is shared, so every session
## validates against every other session's commits.
## [signal active_entry_changed] is not emitted: switching players is not a
## selection change.
func use_session(p_session_id: StringName) -> void:
	if p_session_id == _session_id:
		return
	_preview_slots.park(_session_id, capture_preview_slot())
	restore_preview_slot(_preview_slots.take(p_session_id))
	_session_id = p_session_id
	_invalidate_cell_validation_cache()


## Session id whose selection and preview slot is bound.
func get_session_id() -> StringName:
	return _session_id


## Drops [param p_session_id]'s selection and preview (a player left). Frees
## its ghost and restores anything its preview hid. The bound session keeps
## its slot identity but loses its entry.
func forget_session(p_session_id: StringName) -> void:
	if p_session_id == _session_id:
		set_active_entry(null)
		return
	_preview_slots.forget(p_session_id)


## Hides [param p_session_id]'s preview without touching its selection or the
## bound slot of any other session (a build-mode exit for one player).
func clear_session_preview(p_session_id: StringName) -> void:
	if p_session_id == _session_id:
		clear_preview()
		return
	_preview_slots.hide_preview(p_session_id)


## Snapshots the bound session's ENTIRE preview slot (entry, ghost, validity,
## replace-hidden node, tint, ring, cell, [b]yaw steps[/b], mount, drag pool).
## Pair with [method restore_preview_slot] around any temporary borrow of the
## session; an entry-only save drops a parked rotated preview.
func capture_preview_slot() -> ObjectPlacementPreviewSlots3D.Slot:
	return ObjectPlacementPreviewSlots3D.capture_from(self)


## Restores a [method capture_preview_slot] snapshot verbatim.
func restore_preview_slot(p_slot: ObjectPlacementPreviewSlots3D.Slot) -> void:
	ObjectPlacementPreviewSlots3D.restore_into(self, p_slot)


## Shared head of every update_preview_* mount: drops the replace-hide and
## seats a visible ghost on [param p_cell] as [param p_mount]. False (with
## the preview cleared) when there is no entry, service, cell, or ghost.
func _begin_preview(p_cell: Vector3i, p_mount: int) -> bool:
	return _preview_core.begin(p_cell, p_mount)

## Shared tail of every update_preview_* mount: tints the ghost for
## [param p_valid] and emits [signal preview_validity_changed] on a flip.
func _apply_preview_validity(p_valid: bool) -> void:
	_preview_core.apply_validity(p_valid)

## Moves the ghost onto CELL mount [param p_cell], validates it, and tints it.
## Returns true when a commit there would succeed. Clears the preview and
## returns false with no entry, an unconfigured service, or [constant MISS].
func update_preview_cell(p_cell: Vector3i) -> bool:
	return _preview_core.update_cell(p_cell)

## Per-frame hover tick for a consumer's live cursor: [method
## update_preview_cell], except that it does not re-pose a preview a consumer
## cleared at [param p_cell]. A clear means "draw nothing here", so the tick
## keeps the cell clear until the cursor resolves a different cell; explicit
## preview calls and an entry selection still pose the ghost.
## Returns true when a commit there would succeed.
func tick_preview_cell(p_cell: Vector3i) -> bool:
	return _preview_core.tick_cell(p_cell)

## Cursor cell whose preview a consumer cleared and the hover tick is holding
## clear, or [constant MISS] when no hold is active.
func get_preview_cleared_cell() -> Vector3i:
	return _preview_cleared_cell

## Validity of the last preview update (the ghost's tint).
func is_preview_valid() -> bool:
	return _ghost_valid

## The bound session's preview ghost, or null when none is built.
func get_preview_ghost() -> Node3D:
	return _ghost if is_instance_valid(_ghost) else null

## The placed piece the current replace preview hides, or null. A replace
## preview must pose its ghost exactly where this piece stands; the preview
## diagnostic reports that as [code]replace_alignment[/code].
func get_preview_replaced_node() -> Node3D:
	if _preview_hidden_replaced != null and is_instance_valid(_preview_hidden_replaced):
		return _preview_hidden_replaced
	return null

## Whether pooled ghosts currently project a drag span.
func is_span_preview_active() -> bool:
	return not _preview_slots.bound_pool.cells.is_empty()


## Ordered candidates and verdicts already applied to the span ghosts.
func get_span_preview_cell_map() -> Dictionary[Vector3i, bool]:
	var result: Dictionary[Vector3i, bool] = {}
	var pool := _preview_slots.bound_pool
	for i: int in pool.cells.size():
		result[pool.cells[i]] = pool.valids[i]
	return result


## Cell the ghost currently previews, or [constant MISS].
func get_preview_cell() -> Vector3i:
	return _preview_cell

## Points the replace-preview concealment at a new target (null clears):
## restores the previous target first, so at most one placed node is ever
## hidden and freed targets are never touched.
func _set_preview_hidden_replaced(p_node: Node3D) -> void:
	_preview_core.set_hidden_replaced(p_node)

## Hides the bound session's ghost and forgets its preview cell and mount. The
## selection and yaw are kept.
func clear_preview() -> void:
	_preview_core.clear()

## Rotates a CELL preview by [param p_steps] quarter turns and re-validates it;
## returns the new yaw step (0..3). EDGE, FACE, TOP, and CORNER previews take
## their orientation from the mount, so they ignore this and return the current
## yaw.
func rotate_preview(p_steps: int = 1) -> int:
	return _preview_core.rotate(p_steps)

## Current preview yaw in quarter turns (0..3).
func get_preview_yaw_steps() -> int:
	return _preview_yaw_steps

## Current preview yaw in degrees (each step is -90).
func preview_yaw_degrees() -> float:
	return -90.0 * _preview_yaw_steps


## Issues for placing [param p_entry] on CELL [param p_cell], keyed by each
## footprint cell that raised them; empty means valid. Always re-validates
## against the current world (no frame cache).
func validate_cell_map(p_cell: Vector3i, p_entry: ScenePlacementEntry) -> Dictionary[Vector3i, Array]:
	# Public query API: always re-validate against the current world/settings state.
	# The internal same-frame cache is only for preview/commit/diagnostics reuse; a
	# consumer mutating settings (or the scene) must observe the freshest verdict.
	_validation_cache.record_execution()
	return _typed_cell_map(PlacementValidation3D.validate_cell(p_cell, p_entry, _validation_context()).cell_issue_map())

## Returns the per-cell issue map, reusing the same-frame validation cache when
## it still matches [param p_cell]/[param p_entry]/yaw/frame. Consumers that run
## immediately after [method update_preview_cell] (e.g. the indicator layer) hit
## the cache and avoid a redundant full validation. Falls back to a fresh
## [method validate_cell_map] when the cache does not match.
func cached_cell_map(p_cell: Vector3i, p_entry: ScenePlacementEntry) -> Dictionary[Vector3i, Array]:
	var cached := _validation_cache.lookup(p_cell, p_entry, _preview_yaw_steps, _mounts.revision)
	if cached != null:
		return _typed_cell_map(cached.cell_issue_map())
	return validate_cell_map(p_cell, p_entry)

## Copies an untyped cell issue map into the typed form published by
## [method validate_cell_map]. Keys are footprint cells; values are issue messages.
static func _typed_cell_map(p_map: Dictionary) -> Dictionary[Vector3i, Array]:
	var out: Dictionary[Vector3i, Array] = {}
	for cell: Vector3i in p_map:
		out[cell] = (p_map[cell] as Array[String]).duplicate()
	return out

## Blocking issues for placing [param p_entry] on CELL [param p_cell]; empty
## means valid. Always re-validates against the current world (no frame cache).
## Returns true when every column in [param p_entry]'s footprint at
## [param p_cell] resolves to [constant ObjectPlacementGeometry3D.NO_GROUND]
## within the current scan range. Callers use this to differentiate a
## partial gap (some columns grounded) from a total void, which usually
## indicates the scan range does not cover the terrain's Y band.
func footprint_is_entirely_void(p_cell: Vector3i, p_entry: ScenePlacementEntry) -> bool:
	if p_entry == null or p_entry.packed_scene == null:
		return false
	var cells: Array[Vector3i] = ObjectPlacementGeometry3D.footprint_cells(p_cell, p_entry, _preview_yaw_steps)
	if cells.is_empty():
		return false
	for cell: Vector3i in cells:
		if ObjectPlacementGeometry3D.resolve_surface_height(cell, _grid, _settings) != ObjectPlacementGeometry3D.NO_GROUND:
			return false
	return true


## Returns the blocking issues for placing [param p_entry] on CELL [param p_cell].
## Empty means valid; this always checks the current world. Use
## [method validate_cell_result] when the support evidence is also needed.
func validate_cell(p_cell: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return validate_cell_result(p_cell, p_entry).issues


## The full [PlacementValidation3D.Result] for placing [param p_entry] on CELL
## [param p_cell], for consumers that need the evidence rather than only the
## issues — the ghost transform reads the support anchor and seam shift out of
## it. Like [method validate_cell] this always re-validates against the current
## world and forwards a null [param p_entry] to the validator, which names the
## missing entry. Use [method resolve_cell_span] for a whole span's evidence.
func validate_cell_result(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
) -> PlacementValidation3D.Result:
	_validation_cache.record_execution()
	return PlacementValidation3D.validate_cell(p_cell, p_entry, _validation_context())


## Overlay columns carrying at least one mount of [param p_family]
## (column keys, ascending). Lets consumers sense nearby family mass —
## the demo's gable auto-flip reads which side the roof span stands on.
func find_overlay_columns_for_family(p_family: StringName) -> Array[Vector3i]:
	if not is_configured():
		return [] as Array[Vector3i]
	return PlacementValidation3D.overlay_columns_for_family(p_family, _validation_context())


## Grounding-only companion to [method validate_cell] for move drops: the
## containing grid row must sit at or below the terrain top row. Columns
## with no terrain fail open (legacy off-grid behavior is preserved for
## exotic roots); only on-grid floats are rejected.
func is_position_grounded(p_world_pos: Vector3) -> bool:
	if not is_instance_valid(_grid) or _settings == null:
		return true
	var cell := _grid.local_to_map(_grid.to_local(p_world_pos))
	var top_row := ObjectPlacementGeometry3D.resolve_surface_row(cell, _grid, _settings)
	if top_row == GridMap.INVALID_CELL_ITEM:
		return true
	return cell.y <= top_row

func _cell_validation_result(p_cell: Vector3i, p_entry: ScenePlacementEntry) -> PlacementValidation3D.Result:
	var cached := _validation_cache.lookup(p_cell, p_entry, _preview_yaw_steps, _mounts.revision)
	if cached != null:
		return cached
	var result := PlacementValidation3D.validate_cell(p_cell, p_entry, _validation_context())
	_validation_cache.store(p_cell, p_entry, _preview_yaw_steps, _mounts.revision, result)
	return result


## Returns the count of full validations actually executed (cache misses) since
## the last [method reset_validation_counter] call. Diagnostic for asserting the
## indicator layer reuses the preview cache instead of re-validating per frame.
func get_validation_executions() -> int:
	return _validation_cache.executions()

## Resets the diagnostic count returned by [method get_validation_executions].
func reset_validation_counter() -> void:
	_validation_cache.reset_executions()

func _invalidate_cell_validation_cache() -> void:
	_validation_cache.invalidate()

func _validation_context() -> PlacementValidation3D.PlacementValidationContext3D:
	var ctx := PlacementValidation3D.PlacementValidationContext3D.new()
	ctx.grid = _grid
	ctx.settings = _settings
	if _objects_parent != null and is_instance_valid(_objects_parent) \
		and _objects_parent.is_inside_tree():
		ctx.world_3d = _objects_parent.get_world_3d()
	ctx.world_registry = _world_registry
	ctx.preview_yaw_steps = _preview_yaw_steps
	ctx.mounts = _mounts
	return ctx

func _resolved_cell_transform(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_validation: PlacementValidation3D.Result,
) -> Transform3D:
	var position := ObjectPlacementGeometry3D.placement_position(
		p_cell, p_entry, _grid, _settings, _preview_yaw_steps)
	position += _seam_closure_shift(p_cell, p_entry, p_validation)
	if p_validation.has_physics_anchor():
		position.y = p_validation.support.support_anchor_y + _settings.surface_offset

	var basis := Basis(Vector3.UP, deg_to_rad(preview_yaw_degrees()))
	if _settings.align_to_support_plane and p_validation.support_authority == &"physics" \
		and p_validation.support != null and p_validation.is_valid():
		basis = ObjectPlacementGeometry3D.basis_for_support_normal(
			p_validation.support.average_support_normal, preview_yaw_degrees())
	return Transform3D(basis, position)


## Seam-closure shift. Applies only when the entry opts in via
## snap profile (seam_close_to_partner) AND carries authored mesh bounds AND
## validation found a compatible snap partner. All three gates default to
## off/empty, so existing assets behave bit-for-bit as before. Runs inside
## _resolved_cell_transform, so ghost preview, commit, and saved mounts share
## the identical shifted transform by construction.
func _seam_closure_shift(
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_validation: PlacementValidation3D.Result,
) -> Vector3:
	if p_entry == null or p_validation == null or _grid == null:
		return Vector3.ZERO
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d
	if profile == null or not profile.seam_close_to_partner:
		return Vector3.ZERO
	if p_entry.seam_bounds_3d.size.length_squared() <= 0.0:
		return Vector3.ZERO
	if p_validation.snap_partner_dirs.is_empty():
		return Vector3.ZERO
	var footprint := p_entry.footprint_3d
	return ObjectPlacementGeometry3D.seam_shift_3d(
		p_validation.snap_partner_dirs, p_entry.seam_bounds_3d, _preview_yaw_steps, _grid.cell_size, footprint)

## Commits the active entry on CELL [param p_cell] and returns the full
## [PlacementReport], including its [PlacementLifecycleResult] (attempt, world,
## and session ids; rejection reason on failure). [param p_correlation_context]
## is copied into the lifecycle result. The placed node is [member
## PlacementReport.placed], or null when rejected.
##
## [param p_pose] Optional authoritative command yaw in radians about +Y (the
## headless [PlacementRuntime] path): a float poses and validates this commit
## at that yaw, [code]null[/code] inherits the live preview yaw as before.
## Applied through [member _preview_yaw_steps] for the call so every geometry
## consumer reads one authority; restored on every exit path.
func try_place_report(p_cell: Vector3i, p_correlation_context: Dictionary = {}, p_pose: Variant = null, p_attempt_id: StringName = &"") -> PlacementReport:
	var inherited_yaw := _preview_yaw_steps
	if p_pose is float and p_pose != null:
		_preview_yaw_steps = ObjectPlacementGeometry3D.yaw_steps_from_rotation(p_pose)
		_invalidate_cell_validation_cache()
	var report := _try_place_report(p_cell, p_correlation_context, p_attempt_id)
	if _preview_yaw_steps != inherited_yaw:
		_preview_yaw_steps = inherited_yaw
		_invalidate_cell_validation_cache()
	return report


func _try_place_report(p_cell: Vector3i, p_correlation_context: Dictionary, p_attempt_id: StringName = &"") -> PlacementReport:
	var attempt := PlacementCommitAttempt.new(
		PlacementReport.new(null, _ghost, null, PlacementEnums.Action.PLACE),
		_lifecycle_allocator, _world_id, _session_id, p_correlation_context, p_attempt_id)
	if not is_configured():
		return attempt.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY,
			"ObjectPlacementService3D is not configured (call configure() first)")
	if p_cell == MISS:
		return attempt.reject(PlacementLifecycleResult.REASON_BOUNDS,
			"Point at a grid cell to place.")
	if _active_entry == null:
		return attempt.reject(PlacementLifecycleResult.REASON_MISSING_DEPENDENCY,
			"Select an object to place first.")
	var validation := _cell_validation_result(p_cell, _active_entry)
	var issues: Array[String] = validation.issues
	if not issues.is_empty():
		attempt.reject(PlacementValidation3D.lifecycle_reason_for(validation), issues[0])
		# Name the piece that holds the space, so a player who lost a same-cell
		# race sees the winner instead of only the reason. Both 2D lanes stamp
		# this; the 3D GRID lane dropped it, leaving conflict telemetry empty.
		if not validation.conflict_id.is_empty() and _world_registry != null:
			PlacementExplain.stamp_occupancy_conflict(attempt.report.get_lifecycle_result(),
				_world_registry.get_record(validation.conflict_id))
		for index: int in range(1, issues.size()):
			attempt.report.add_issue(issues[index])
		# Diagnostic hint: when the ENTIRE footprint is void (no ground in any
		# column) it usually indicates a scan-range mismatch — terrain lives
		# outside surface_scan_min_y/surface_scan_max_y. Surface this as a
		# report note (not a blocking issue) so UI can offer a targeted tip
		# even when require_ground_cell is false.
		if footprint_is_entirely_void(p_cell, _active_entry):
			var hint := (
				"Entire footprint at %s resolved NO_GROUND across y=%d..%d; " % [
					str(p_cell), _settings.surface_scan_min_y, _settings.surface_scan_max_y]
			)
			if not _settings.require_ground_cell:
				hint += "Placement would rest at cell center Y — widen surface_scan_min_y/"
				hint += "surface_scan_max_y if your terrain lives outside this range."
			else:
				hint += "Widening surface_scan_min_y/surface_scan_max_y likely fixes placement."
			attempt.report.add_note(hint)
		return attempt.report
	var node: Node3D = _commit(p_cell)
	if node == null:
		return attempt.reject(PlacementLifecycleResult.REASON_ROLLBACK_FAILURE,
			"Failed to instantiate '%s' as Node3D" % _active_entry.display_name)
	attempt.report.placed = node
	_populate_surface_metadata_from_validation(attempt.report, p_cell, validation)
	var cells := ObjectPlacementGeometry3D.footprint_cells(p_cell, _active_entry, _preview_yaw_steps)
	var mount := _mounts.placement_records.get(node)
	var lifecycle := attempt.begin_commit(_node_instance_id(node))
	lifecycle.set_geometry(
		PlacementCommitAttempt.definition_key(_active_entry), &"3d", &"grid", _mount_mode(mount),
		_cell_world_aabb(p_cell, _active_entry, _preview_yaw_steps), cells,
		node.global_transform.basis, node.rotation_degrees.y)
	lifecycle.add_transition(&"committed_cell", str(p_cell))
	lifecycle.add_transition(&"committed_mount", str(mount) if mount != null else &"")
	return attempt.commit(lifecycle)

func _populate_surface_metadata_from_validation(
	p_report: PlacementReport,
	p_cell: Vector3i,
	p_validation: PlacementValidation3D.Result,
) -> void:
	if p_validation.has_physics_anchor():
		p_report.surface_of = p_validation.support.support_surface_name
		p_report.snapped_y = p_validation.support.support_anchor_y
		p_report.snapped_cell = p_cell
		return
	var cells: Array[Vector3i] = ObjectPlacementGeometry3D.footprint_cells(
		p_cell, _active_entry, _preview_yaw_steps)
	var max_surface: float = ObjectPlacementGeometry3D.NO_GROUND
	var surface_name: StringName = &""
	for cell: Vector3i in cells:
		var surface: float = ObjectPlacementGeometry3D.resolve_surface_height(
			cell, _grid, _settings)
		if surface != ObjectPlacementGeometry3D.NO_GROUND and surface > max_surface:
			max_surface = surface
			surface_name = ObjectPlacementGeometry3D.resolve_surface_item_name(
				cell, _grid, _settings)
	if max_surface == ObjectPlacementGeometry3D.NO_GROUND:
		return
	p_report.surface_of = surface_name
	p_report.snapped_y = max_surface
	p_report.snapped_cell = p_cell

## Commits the active entry on CELL [param p_cell] and returns the placed node,
## or null. Use [method try_place_report] when you need the
## reason or lifecycle ids.
func try_place_at(p_cell: Vector3i) -> Node3D:
	if not is_configured() or p_cell == MISS:
		return null
	var validation := _cell_validation_result(p_cell, _active_entry)
	if not validation.is_valid():
		return null
	return _commit(p_cell)

func _commit(p_cell: Vector3i) -> Node3D:
	var validation := _cell_validation_result(p_cell, _active_entry)
	if not validation.is_valid():
		return null
	if _world_registry == null:
		return null
	var node: Node3D = _active_entry.packed_scene.instantiate() as Node3D
	if node == null:
		return null
	_objects_parent.add_child(node, true)
	node.global_transform = _resolved_cell_transform(p_cell, _active_entry, validation)
	var instance_id := SceneEntryInstance.ensure_on(node, _active_entry).placement_instance_id
	var mount := PlacementMount.for_cell(p_cell, _active_entry, _preview_yaw_steps)
	var cells := ObjectPlacementGeometry3D.footprint_cells(p_cell, _active_entry, _preview_yaw_steps)
	var decor_snapshot: ObjectMountRegistry3D = (
		snapshot_placement_state() if not validation.cleared_decor.is_empty() else null)
	var world_snapshot: PlacementWorldRegistry.Snapshot = (
		_world_registry.snapshot_state() if decor_snapshot != null else null)
	if not _clear_decor_for_commit(p_cell, validation) \
		or not _occupancy_gate_or_create().can_apply_cell(p_cell, cells, _active_entry):
		_abort_cell_commit(node, decor_snapshot, world_snapshot)
		return null
	var profile: PlacementSnapProfile3D = _active_entry.snap_profile_3d
	var occupy_columns := profile == null or profile.occupy_columns
	var occupancy_evidence: Variant = (
		_cell_world_aabb(p_cell, _active_entry, _preview_yaw_steps) if occupy_columns else null)
	var world_record := _world_registry.register(
		instance_id, node, _active_entry, PlacementWorldRecord.Dimension.THREE_D,
		PlacementWorldRecord.CoordinateMode.GRID, mount.to_dict(),
		occupancy_evidence,
		node.global_transform,
		_grid_projection_data(instance_id, cells, mount, _active_entry),
		_on_world_record_exiting)
	if world_record == null:
		_abort_cell_commit(node, decor_snapshot, world_snapshot)
		return null
	_record_projection(node, _active_entry, mount)
	for old: Node3D in validation.cleared_decor:
		if is_instance_valid(old):
			if _preview_hidden_replaced == old:
				_preview_hidden_replaced = null
			old.free()
	object_placed.emit(p_cell, node, _active_entry)
	PlacementLogger.info("[ObjectPlacementService3D] placed '%s' at %s" % [
		_active_entry.display_name, str(p_cell)])
	return node

func _abort_cell_commit(
	p_node: Node3D, p_local_snapshot: ObjectMountRegistry3D, p_world_snapshot: PlacementWorldRegistry.Snapshot
) -> void:
	p_node.free()
	if p_local_snapshot != null:
		restore_placement_state(p_local_snapshot)
		if not _world_registry.restore_state(p_world_snapshot):
			PlacementLogger.error("ObjectPlacementService3D: decor commit rollback failed")


## True when a committed CELL object occupies [param p_cell]'s column, on any
## storey. Occupancy is booked per storey (so one column can hold a room on the
## ground and another above it), but this question is about the column.
func is_cell_occupied(p_cell: Vector3i) -> bool:
	return _mounts.occupant_in_column(p_cell) != null

## True when a live non-occupying CELL overlay covers the column.
func is_cell_overlay(p_cell: Vector3i) -> bool:
	return not get_overlay_families(p_cell).is_empty()

## The committed CELL object occupying [param p_cell]'s column, or null.
func get_placed_node(p_cell: Vector3i) -> Node3D:
	return _mounts.occupant_in_column(p_cell)

## Snap family of the CELL object occupying [param p_cell]'s column, or empty.
func get_family_at(p_cell: Vector3i) -> StringName:
	return _mounts.family_in_column(p_cell)

## Most recent live overlay's family on the column, or "" when bare.
func get_overlay_family(p_cell: Vector3i) -> StringName:
	var fams := get_overlay_families(p_cell)
	return fams[fams.size() - 1] if not fams.is_empty() else &""


## Union of snap families from every live overlay stacked on the column.
func get_overlay_families(p_cell: Vector3i) -> Array[StringName]:
	var out: Array[StringName] = []
	for node: Variant in _mounts.overlay_nodes.get(ObjectPlacementGeometry3D.column_key(p_cell), []) as Array:
		if not is_instance_valid(node):
			continue
		var mount := _mounts.placement_records.get(node) as PlacementMount
		if mount == null or mount.entry == null or mount.entry.snap_profile_3d == null:
			continue
		if mount.entry.snap_profile_3d.family != &"" and not out.has(mount.entry.snap_profile_3d.family):
			out.append(mount.entry.snap_profile_3d.family)
	return out


## Number of distinct placed objects (a multi-cell footprint counts once).
func get_placed_count() -> int:
	return _mounts.placed_nodes.size()

## True when a committed piece (wall, fence, door) is mounted on the [param
## p_edge] edge of [param p_cell].
func is_edge_occupied(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	return _mounts.edges.has(ObjectPlacementGeometry3D.edge_key(p_cell, p_edge))

## Snap family recorded on an occupied edge; empty when the edge is free.
func get_edge_family(p_cell: Vector3i, p_edge: Vector3i) -> StringName:
	return _mounts.edge_families.get(ObjectPlacementGeometry3D.edge_key(p_cell, p_edge), &"")

## Placed root on an occupied edge; null when the edge is free.
func get_edge_node(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	var node := _mounts.edges.get(ObjectPlacementGeometry3D.edge_key(p_cell, p_edge)) as Node3D
	return node if is_instance_valid(node) else null

## Keeps a wall run facing: resolves a cursor-picked edge to the edge that
## continues an adjacent same-family run instead of inverting inside/outside.
## When [param p_edge] already continues a run (a run-axis neighbor carries
## the same edge side for [param p_family]) it is returned unchanged; when
## only the exact opposite edge continues a run and that edge is free, the
## opposite is returned so the new piece faces with its neighbors. Corner
## turns (perpendicular runs), occupied picks (validation/replace owns
## those), and empty families resolve to [param p_edge] unchanged.
func snap_edge_to_run(p_cell: Vector3i, p_edge: Vector3i, p_family: StringName) -> Vector3i:
	if p_family == &"" or absi(p_edge.x) + absi(p_edge.z) != 1 or p_edge.y != 0:
		return p_edge
	if is_edge_occupied(p_cell, p_edge):
		return p_edge
	var run_axis := Vector3i(0, 0, 1) if p_edge.x != 0 else Vector3i(1, 0, 0)
	var neighbors: Array[Vector3i] = [
		Vector3i(p_cell.x + run_axis.x, p_cell.y, p_cell.z + run_axis.z),
		Vector3i(p_cell.x - run_axis.x, p_cell.y, p_cell.z - run_axis.z),
	]
	for neighbor in neighbors:
		if is_edge_occupied(neighbor, p_edge) and get_edge_family(neighbor, p_edge) == p_family:
			return p_edge
	var opposite := Vector3i(-p_edge.x, 0, -p_edge.z)
	if is_edge_occupied(p_cell, opposite):
		return p_edge
	for neighbor in neighbors:
		if is_edge_occupied(neighbor, opposite) and get_edge_family(neighbor, opposite) == p_family:
			return opposite
	return p_edge

## True when a committed piece (post, corner) is mounted on the [param
## p_corner] corner of [param p_cell].
func is_corner_occupied(p_cell: Vector3i, p_corner: Vector3i) -> bool:
	return _mounts.corners.has(ObjectPlacementGeometry3D.corner_key(p_cell, p_corner))

## True when a committed piece provides a mountable face on the [param
## p_face_normal] side of [param p_cell] (for example a wall that shelves or
## windows can hang on).
func is_face_registered(p_cell: Vector3i, p_face_normal: Vector3i) -> bool:
	return _mounts.faces.has(ObjectPlacementGeometry3D.face_key(p_cell, p_face_normal))

## True when something is already mounted on that face in height band [param
## p_height_band].
func is_face_occupied(p_cell: Vector3i, p_face_normal: Vector3i, p_height_band: int) -> bool:
	return _mounts.face_occupancy.has(ObjectPlacementGeometry3D.face_occupancy_key(p_cell, p_face_normal, p_height_band))

## Ensures the entry's measured span bounds exist (idempotent, off-tree).
## Warmed on selection, direct validation, and restore so every entry the
## validator can meet arrives pre-measured; the validator itself never
## measures (it stays side-effect free).
func _warm_entry_span(p_entry: ScenePlacementEntry) -> void:
	if p_entry == null:
		return
	p_entry._ensure_span_bounds()


## Mount-family CELL placement (edge, top, corner, face): validation, preview
## and commit. See object_placement_mount_family_3d.gd. The public surface
## below stays on this service; each method forwards to the collaborator.
const ObjectPlacementMountFamily3D = preload("res://addons/grid_placement/systems/building/3d/object_placement_mount_family_3d.gd")

var _mount_family := ObjectPlacementMountFamily3D.new(self)

const ObjectPlacementPreviewCore3D = preload("res://addons/grid_placement/systems/building/3d/object_placement_preview_core_3d.gd")

var _preview_core := ObjectPlacementPreviewCore3D.new(self)

## Seats an EDGE piece on Grid EDGE geometry (cell + edge + support height).
func _pose_edge_node(p_node: Node3D, p_cell: Vector3i, p_edge: Vector3i) -> bool:
	return _mount_family._pose_edge_node(p_node, p_cell, p_edge)

## Removes an old EDGE node only when its registry removal succeeds.
func _remove_superseded_node(p_old: Node3D) -> bool:
	return _mount_family._remove_superseded_node(p_old)

## Ghosts an EDGE drag span: one pooled ghost per authored mount. See
## [method ObjectPlacementSpanGhosts3D.preview_edge_span].
func _update_preview_edge_span(p_cells: Array[Vector3i], p_edges: Array[Vector3i]) -> Array[bool]:
	return _mount_family._update_preview_edge_span(p_cells, p_edges)

## Blocking issues for mounting [param p_entry] on the [param p_edge] edge of
## host cell [param p_cell]; empty means valid. Replacing a wall that still
## carries mounted pieces is refused.
func validate_edge(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return _mount_family.validate_edge(p_cell, p_edge, p_entry)

## True when mounting [param p_entry] on [param p_edge] of [param p_cell]
## replaces the current occupant. Delegates to the validator's replace gate
## (same-type family, different entry, allowed) so preview, validation, and
## commit cannot disagree.
func can_replace_edge(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> bool:
	return _mount_family.can_replace_edge(p_cell, p_edge, p_entry)

## Mount of the committed EDGE piece whose span covers the [param p_edge]
## slot of [param p_cell], as [code][anchor_cell, anchor_edge][/code];
## [code][MISS, ZERO][/code] when no piece covers it. A piece wider than one
## cell (a 2 m house wall) registers only its anchor slot, so a cursor aimed
## at its second tile names a slot the piece covers but does not own. Only
## pieces on the same line and level (parallel edges) count; a
## perpendicular piece merely touching the slot is not covering it.
func get_edge_occupant_mount(p_cell: Vector3i, p_edge: Vector3i) -> Array[Vector3i]:
	return _mount_family.get_edge_occupant_mount(p_cell, p_edge)

## Validates every candidate cell of a CELL drag span once, in commit order,
## and returns the per-cell evidence parallel to [param p_cells]. See
## [method ObjectPlacementSpanGhosts3D.resolve_cell_span].
func resolve_cell_span(p_cells: Array[Vector3i]) -> Array[PlacementValidation3D.Result]:
	return _mount_family.resolve_cell_span(p_cells)

## Ghosts a CELL drag span: one pooled ghost per candidate cell, tinted from
## [param p_valids] — the caller's ordered verdicts, in commit order. See
## [method ObjectPlacementSpanGhosts3D.preview_cell_span].
func update_preview_cell_span(
	p_cells: Array[Vector3i],
	p_valids: Array[bool],
	p_validations: Array[PlacementValidation3D.Result] = [],
) -> Array[bool]:
	return _mount_family.update_preview_cell_span(p_cells, p_valids, p_validations)

## Edge of the EDGE mount the preview is posed on, or [constant Vector3i.ZERO]
## when the preview is not an EDGE mount.
func get_preview_edge() -> Vector3i:
	return _mount_family.get_preview_edge()

## Grid cells an EDGE mount's span covers on [param p_edge] of [param p_cell],
## rotated with the mount. Empty when the entry authors no span. Indicators draw
## these tiles so they match the footprint the wall stands on.
func edge_span_cells(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> Array[Vector3i]:
	return _mount_family.edge_span_cells(p_cell, p_edge, p_entry)

## Moves/tints the ghost for an EDGE placement. Returns validity.
func update_preview_edge(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	return _mount_family.update_preview_edge(p_cell, p_edge)

## Returns the placed root node, or null when invalid (issues to the logger).
func try_place_at_edge(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	return _mount_family.try_place_at_edge(p_cell, p_edge)

## Structured report for an EDGE mount. On success [member PlacementReport.placed]
## holds the mounted root node; when blocked, [method PlacementReport.get_issues]
## carries every failed [method validate_edge] rule so consumers can surface the
## exact rejection reason (occupied socket, incompatible snap-family, missing
## adjacent mount) instead of only observing a null node. Mirrors
## [method try_place_report] for grid-cell commits.
func try_place_report_edge(p_cell: Vector3i, p_edge: Vector3i) -> PlacementReport:
	return _mount_family.try_place_report_edge(p_cell, p_edge)

## Temporarily unregisters decor; the caller restores it on failed commit.
func _clear_decor_for_commit(p_cell: Vector3i, p_validation: PlacementValidation3D.Result) -> bool:
	return _mount_family._clear_decor_for_commit(p_cell, p_validation)

## Blocking issues for mounting [param p_entry] on a registered vertical face;
## empty means valid.
func validate_face(p_cell: Vector3i, p_face_normal: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return _mount_family.validate_face(p_cell, p_face_normal, p_entry)

## Moves/tints the ghost for a FACE placement. Returns validity.
func update_preview_face(p_cell: Vector3i, p_face_normal: Vector3i) -> bool:
	return _mount_family.update_preview_face(p_cell, p_face_normal)

## Commits the active FACE entry on a registered wall face. Returns the placed
## root node, or null when invalid (issues to the logger).
func try_place_at_face(p_cell: Vector3i, p_face_normal: Vector3i) -> Node3D:
	return _mount_family.try_place_at_face(p_cell, p_face_normal)

## Structured report for a FACE mount. On success [member PlacementReport.placed]
## holds the mounted root node; when blocked, [method PlacementReport.get_issues]
## carries every failed [method validate_face] rule so consumers can surface the
## exact rejection reason (unregistered face, occupied height band, incompatible
## snap-family) instead of only observing a null node. Mirrors
## [method try_place_report] for grid-cell commits.
func try_place_report_face(p_cell: Vector3i, p_face_normal: Vector3i) -> PlacementReport:
	return _mount_family.try_place_report_face(p_cell, p_face_normal)

## Seats a FACE node through the mount resolver (declared-socket mate or
## cell-derived fallback). Shared by commits and move drops so a moved
## window lands exactly where a fresh placement would. Returns whether the
## declared-socket path served the pose.
func _pose_face_node(
	p_node: Node3D, p_cell: Vector3i, p_face_normal: Vector3i, p_entry: ScenePlacementEntry
) -> bool:
	return _mount_family._pose_face_node(p_node, p_cell, p_face_normal, p_entry)

## True when a committed piece (roof, gable) is mounted on the TOP mount above
## the [param p_edge] edge of [param p_cell].
func is_top_occupied(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	return _mount_family.is_top_occupied(p_cell, p_edge)

## Blocking issues for mounting [param p_entry] on the TOP mount above the
## [param p_edge] edge of [param p_cell]; empty means valid.
func validate_top(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return _mount_family.validate_top(p_cell, p_edge, p_entry)

## Blocking issues for mounting [param p_entry] on the [param p_corner] corner
## of [param p_cell]; empty means valid.
func validate_corner(p_cell: Vector3i, p_corner: Vector3i, p_entry: ScenePlacementEntry) -> Array[String]:
	return _mount_family.validate_corner(p_cell, p_corner, p_entry)

## Moves the ghost onto the TOP mount above the [param p_edge] edge of [param
## p_cell] and validates it. Returns true when a commit there would succeed.
func update_preview_top(p_cell: Vector3i, p_edge: Vector3i) -> bool:
	return _mount_family.update_preview_top(p_cell, p_edge)

## Moves the ghost onto the [param p_corner] corner of [param p_cell] and
## validates it. Returns true when a commit there would succeed.
func update_preview_corner(p_cell: Vector3i, p_corner: Vector3i) -> bool:
	return _mount_family.update_preview_corner(p_cell, p_corner)

## Commits the active entry on a TOP mount and returns the placed node, or
## null. See [method try_place_report_top].
func try_place_at_top(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	return _mount_family.try_place_at_top(p_cell, p_edge)

## Commits the active entry on a CORNER mount and returns the placed node, or
## null. See [method try_place_report_corner].
func try_place_at_corner(p_cell: Vector3i, p_corner: Vector3i) -> Node3D:
	return _mount_family.try_place_at_corner(p_cell, p_corner)

## Commits the active entry on the TOP mount above the [param p_edge] edge of
## [param p_cell] and returns the report; issues explain a rejection.
func try_place_report_top(p_cell: Vector3i, p_edge: Vector3i) -> PlacementReport:
	return _mount_family.try_place_report_top(p_cell, p_edge)

## Commits the active entry on the [param p_corner] corner of [param p_cell]
## and returns the report; issues explain a rejection.
func try_place_report_corner(p_cell: Vector3i, p_corner: Vector3i) -> PlacementReport:
	return _mount_family.try_place_report_corner(p_cell, p_corner)

func _top_host_for(p_cell: Vector3i, p_edge: Vector3i) -> Node3D:
	return _mount_family._top_host_for(p_cell, p_edge)

func _apply_grid_edge_pose(
	p_node: Node3D, p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry = null
) -> void:
	return _mount_family._apply_grid_edge_pose(p_node, p_cell, p_edge, p_entry)

func _apply_grid_top_pose(
		p_node: Node3D,
		p_cell: Vector3i,
		p_edge: Vector3i,
		p_host: Node3D,
		p_entry: ScenePlacementEntry = null,
) -> void:
	return _mount_family._apply_grid_top_pose(p_node, p_cell, p_edge, p_host, p_entry)

func _resolved_corner_transform(p_cell: Vector3i, p_corner: Vector3i) -> Transform3D:
	return _mount_family._resolved_corner_transform(p_cell, p_corner)

func _track_placed_node(p_node: Node3D) -> void:
	if p_node == null:
		return
	if _world_registry != null:
		return
	p_node.tree_exiting.connect(
		_on_placed_node_exiting.bind(p_node, _generation), CONNECT_ONE_SHOT)


func _node_instance_id(p_node: Node) -> StringName:
	var pi := SceneEntryInstance.find_in(p_node)
	return pi.placement_instance_id if pi != null else &""


func _mount_mode(p_mount: PlacementMount) -> StringName:
	if p_mount == null:
		return &""
	return StringName(str(p_mount.type))


func _register_world_record(
	p_node: Node3D,
	p_entry: ScenePlacementEntry,
	p_mount: PlacementMount,
	p_occupancy_evidence: Variant,
	p_projection_data: Variant = null,
) -> bool:
	var instance_id := SceneEntryInstance.ensure_on(p_node, p_entry).placement_instance_id
	if _world_registry == null:
		return false
	var projections := PlacementWorldProjections.from_variant(p_projection_data)
	if not projections.has_projection(&"identity_lookup"):
		projections.set_projection(&"identity_lookup", instance_id)
	if not projections.has_projection(&"mount_socket"):
		projections.set_projection(&"mount_socket", p_mount.to_dict())
	var provider_faces := FaceMountResolver3D.provider_face_keys_for_mount(p_mount, p_entry)
	if not provider_faces.is_empty() and not projections.has_projection(&"mount_provider_faces"):
		projections.set_projection(&"mount_provider_faces", provider_faces)
	return _world_registry.register(
		instance_id, p_node, p_entry, PlacementWorldRecord.Dimension.THREE_D,
		PlacementWorldRecord.CoordinateMode.GRID, p_mount.to_dict(), p_occupancy_evidence,
		p_node.global_transform, projections, _on_world_record_exiting) != null


func _grid_projection_data(
	p_instance_id: StringName,
	p_cells: Array[Vector3i],
	p_mount: PlacementMount,
	p_entry: ScenePlacementEntry = null,
) -> PlacementWorldProjections:
	var projections := PlacementWorldProjections.new()
	projections.identity_lookup = p_instance_id
	projections.grid_occupancy = p_cells.duplicate()
	projections.mount_socket = p_mount.to_dict()
	var provider_faces := FaceMountResolver3D.provider_face_keys_for_mount(p_mount, p_entry)
	if not provider_faces.is_empty():
		projections.mount_provider_faces.assign(provider_faces)
	return projections


## Occupancy admission — can this entry claim this socket? See
## object_placement_occupancy_gate_3d.gd. Extracted from this file (#1472):
## the five predicates were one policy already shared by the CELL and socket
## commit paths, the live move preview, and save rehydration. The gate reads
## occupancy only and never mutates it, so this service stays the sole writer.
const ObjectPlacementOccupancyGate3D = preload("res://addons/grid_placement/systems/building/3d/object_placement_occupancy_gate_3d.gd")

## Shares the service's own registry by reference, so the gate and the writer
## can never drift onto different occupancy maps.
var _occupancy_gate: ObjectPlacementOccupancyGate3D

func _occupancy_gate_or_create() -> ObjectPlacementOccupancyGate3D:
	if _occupancy_gate == null:
		_occupancy_gate = ObjectPlacementOccupancyGate3D.new(_mounts)
	return _occupancy_gate

func _set_saved_mount_data(p_node: Node3D, p_mount: PlacementMount) -> void:
	var instance := SceneEntryInstance.find_in(p_node)
	if instance != null:
		instance.saved_mount_data = p_mount.to_dict()


func _cell_world_aabb(p_cell: Vector3i, p_entry: ScenePlacementEntry, p_yaw_steps: int) -> AABB:
	return ObjectPlacementGeometry3D.cell_world_aabb(p_cell, p_entry, p_yaw_steps, _grid)


## World-space occupancy box that [param p_entry] would claim on CELL mount
## [param p_mount]; zero-size for non-CELL mounts.
func world_aabb_for_mount(p_mount: PlacementMount, p_entry: ScenePlacementEntry) -> AABB:
	if p_mount == null or p_mount.type != PlacementMount.Type.CELL:
		return AABB(Vector3.ZERO, Vector3.ZERO)
	return _cell_world_aabb(p_mount.cell, p_entry, p_mount.yaw_steps)

func _on_placed_node_exiting(p_node: Node3D, p_generation: int) -> void:
	if p_generation != _generation:
		return
	_unregister_placed_node(p_node)

func _on_world_record_exiting(p_record: PlacementWorldRecord, p_force: bool = false) -> bool:
	var root := p_record.root() as Node3D if p_record != null else null
	if p_force:
		# Tree-exit bookkeeping for an already-dead root: the dependent veto
		# must not run here. It would refuse against freed objects (and, at
		# scale, against dying neighbours that still look live), leaking the
		# record. The veto already had its chance at demolish time, while the
		# node was alive. Death cannot be detected from node state (a free()d
		# node still looks live during its own tree_exiting), so the registry
		# passes the context explicitly.
		_mounts.prune_invalid()
		if root == null or not is_instance_valid(root):
			return true
		return _unregister_placed_node(root, p_record, true)
	return _unregister_placed_node(root, p_record)


## Removes [param p_node]'s placement from this service and the world registry,
## without freeing the node. Returns false (and changes nothing) when other
## pieces are still mounted on it or the registry refuses.
func unregister_placed_node(p_node: Node3D) -> bool:
	return _unregister_placed_node(p_node)


## Drops [param p_node]'s local occupancy only, leaving the world registry
## record alone. For callers that already removed the record through the
## registry. Returns true when the node had local occupancy.
func unregister_placed_node_local(p_node: Node3D) -> bool:
	if p_node == null:
		return false
	var snapshot := _mounts.capture(p_node)
	_mounts.remove(p_node)
	return snapshot.had_projection


func _unregister_placed_node(
	p_node: Node3D,
	p_world_record: PlacementWorldRecord = null,
	p_force: bool = false,
) -> bool:
	if p_node == null:
		return false
	var local_snapshot := _mounts.capture(p_node)
	var world_record := p_world_record
	if world_record == null and _world_registry != null:
		world_record = _world_registry.get_record_for_root(p_node)
	if _world_registry == null or world_record == null:
		return false
	return _world_registry.remove_transaction(
		world_record.placement_instance_id,
		_remove_local_projection_for_record.bind(p_node, p_force),
		_restore_local_projection_for_record.bind(local_snapshot),
		world_record.generation,
		p_force)


func _remove_local_projection_for_record(
	p_record: PlacementWorldRecord,
	p_node: Node3D,
	p_force: bool = false,
) -> bool:
	if p_force:
		# Tree-exit cleanup for an already-dead node: drop the projection
		# unconditionally. Vetoing here would leak the entry (and the record,
		# since the transaction only unregisters on success).
		_mounts.remove(p_node)
		return true
	var snapshot := _mounts.capture(p_node)
	if not snapshot.had_projection:
		return false
	if _mounts.has_face_dependents(snapshot, p_node) \
			or _mounts.has_top_dependents(snapshot, p_node):
		return false
	# CORNER dependents are not socket-owned, so the snapshot cannot answer for
	# them; ask the record-based check before the local projection is dropped
	# (#1529). Demolishing a lone corner host strands the piece exactly as
	# moving it would, so the demolish veto must cover it too.
	if _mounts.has_live_dependents(p_record, _corner_validation_context()):
		return false
	_mounts.remove(p_node)
	return true


## Validation context for the CORNER host counterfactual. Fresh per call because
## the registry sets and clears its excluded node on it, and it must carry the
## live [member _mounts] so the counterfactual sees committed geometry. No frame
## cache: this is a removal verdict, not a per-frame preview.
func _corner_validation_context() -> PlacementValidation3D.PlacementValidationContext3D:
	var ctx := PlacementValidation3D.PlacementValidationContext3D.new()
	# after_test frees the GridMap before the service is disposed, so a
	# dependent check can run against an already-freed grid. Assigning a freed
	# object to the typed property is a runtime error, not a null, so guard it
	# and let the corner host check fail closed on a missing grid.
	if _grid != null and is_instance_valid(_grid):
		ctx.grid = _grid
	ctx.settings = _settings
	ctx.world_registry = _world_registry
	ctx.preview_yaw_steps = _preview_yaw_steps
	ctx.mounts = _mounts
	return ctx


## Returns true when the world record for [param p_root] hosts live socket
## dependents (face art, top mounts). The host-installed dependent gate
## queries this so MOVE and ROTATE refuse to orphan dependents, mirroring
## the demolish veto. Unknown or unregistered roots report false.
func has_live_mount_dependents(p_root: Node3D) -> bool:
	if p_root == null or _world_registry == null:
		return false
	var record := _world_registry.get_record_for_root(p_root) as PlacementWorldRecord
	if record == null:
		return false
	return _mounts.has_live_dependents(record, _corner_validation_context())


## Why the most recent [method update_placed_node] call refused, or empty
## when it did not refuse because of mounted dependents. Lets a caller
## surface the real reason instead of a generic "projection update failed".
func get_last_move_refusal() -> String:
	return _last_move_refusal


func _restore_local_projection_for_record(
	_p_record: PlacementWorldRecord,
	p_snapshot: ObjectMountRegistry3D.NodeProjection,
) -> bool:
	_mounts.restore(p_snapshot)
	return true


## Dry-run of [method update_placed_node]'s drop legality for a live carried
## ghost: same translated mount, same [method PlacementValidation3D.validate_move_drop]
## authority the commit runs (ground, occupancy, support, snap — never just
## socket occupancy), evaluated against a snapshot copy of the mounts with
## the moved node lifted out so it cannot collide with itself. Live mount
## state is never touched (no revision churn, no stack-order disturbance —
## see #1527) and the dry-run re-executes only when the source, translated
## mount, grid, settings, or mount revision changed. Permissive
## ([code]true[/code]) when the move cannot be evaluated (unknown provenance,
## missing records): only a provable drop illegality red-lights the carry.
## The commit path stays authoritative (it additionally fails closed when the
## world-registry write is rejected).
func would_projection_apply_for_move(p_source: Node3D, p_ghost: Node3D) -> bool:
	if p_source == null or not is_instance_valid(p_source):
		return true
	if p_ghost == null or not is_instance_valid(p_ghost):
		return true
	if _world_registry == null or _grid == null:
		return true
	var old_mount := _mounts.placement_records.get(p_source) as PlacementMount
	if old_mount == null:
		return true
	var world_record := _world_registry.get_record_for_root(p_source)
	if world_record == null \
		or world_record.coordinate_mode != PlacementWorldRecord.CoordinateMode.GRID:
		return true
	var entry: ScenePlacementEntry = world_record.scene_entry
	if entry == null:
		return true
	# A provider hosting live socket dependents never moves (#1529), so the
	# carry must read invalid here too — the ghost must not promise a drop
	# the commit path will refuse.
	if _mounts.has_live_dependents(world_record, _corner_validation_context()):
		return false
	if not p_ghost.global_position.is_finite():
		return false
	var target_cell := _translated_mount_cell(
		old_mount.cell, world_record.transform.origin, p_ghost.global_position)
	var new_mount := _translated_mount_for_move(
		old_mount, target_cell, entry, p_ghost.global_rotation.y)
	var mount_key := new_mount.to_dict()
	if _move_preview_cache_matches(p_source, mount_key):
		return _move_preview_cache_result
	var dry_mounts := _mounts.snapshot()
	dry_mounts.remove(p_source)
	var move_ctx := _validation_context()
	move_ctx.mounts = dry_mounts
	move_ctx.preview_yaw_steps = new_mount.yaw_steps
	var drop_legal := PlacementValidation3D.validate_move_drop(
		new_mount, entry, move_ctx).is_valid()
	_move_preview_cache_store(p_source, mount_key, drop_legal)
	return drop_legal


## True when the cached move-preview verdict is still valid for [param p_source]
## at translated mount [param p_mount_key]: same live source, same mount,
## same grid/settings, and no committed mount change since the evaluation.
func _move_preview_cache_matches(p_source: Node3D, p_mount_key: Dictionary) -> bool:
	return is_instance_valid(_move_preview_cache_source) \
		and _move_preview_cache_source == p_source \
		and _move_preview_cache_mount == p_mount_key \
		and _move_preview_cache_grid == _grid \
		and _move_preview_cache_settings == _settings \
		and _move_preview_cache_revision == _mounts.revision


## Stores a move-preview verdict for [param p_source] at translated mount
## [param p_mount_key] against the current grid/settings/mount revision.
func _move_preview_cache_store(
	p_source: Node3D, p_mount_key: Dictionary, p_result: bool
) -> void:
	_move_preview_cache_source = p_source
	_move_preview_cache_mount = p_mount_key
	_move_preview_cache_grid = _grid
	_move_preview_cache_settings = _settings
	_move_preview_cache_revision = _mounts.revision
	_move_preview_cache_result = p_result


## Rebuilds the mount a moved node would take at [param p_target_cell],
## preserving its mount kind and socket. Shared by [method update_placed_node]
## and [method would_projection_apply_for_move] so the live preview and the
## commit can never disagree on the target socket.
func _translated_mount_for_move(
	p_old_mount: PlacementMount,
	p_target_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_yaw_radians: float,
) -> PlacementMount:
	match p_old_mount.type:
		PlacementMount.Type.EDGE:
			return PlacementMount.for_edge(p_target_cell, p_old_mount.edge, p_entry)
		PlacementMount.Type.FACE:
			return PlacementMount.for_face(p_target_cell, p_old_mount.face_normal, p_entry)
		PlacementMount.Type.TOP:
			return PlacementMount.for_top(p_target_cell, p_old_mount.edge, p_entry)
		PlacementMount.Type.CORNER:
			return PlacementMount.for_corner(p_target_cell, p_old_mount.corner, p_entry)
		_:
			return PlacementMount.for_cell(
				p_target_cell, p_entry,
				ObjectPlacementGeometry3D.yaw_steps_from_rotation(p_yaw_radians))


## Seats a moved socket mount onto its translated socket through the
## placement pose path, so a drop lands exactly where a fresh placement
## would. CELL mounts keep their carry transform: sub-cell seam/mesh
## offsets survive moves by design (socket poses carry no such offset).
func _reseat_moved_socket_mount(
	p_node: Node3D, p_mount: PlacementMount, p_entry: ScenePlacementEntry
) -> void:
	match p_mount.type:
		PlacementMount.Type.EDGE:
			_apply_grid_edge_pose(p_node, p_mount.cell, p_mount.edge, p_entry)
		PlacementMount.Type.FACE:
			_pose_face_node(p_node, p_mount.cell, p_mount.face_normal, p_entry)
		PlacementMount.Type.TOP:
			_apply_grid_top_pose(
				p_node, p_mount.cell, p_mount.edge,
				_top_host_for(p_mount.cell, p_mount.edge), p_entry)
		PlacementMount.Type.CORNER:
			p_node.global_transform = _resolved_corner_transform(p_mount.cell, p_mount.corner)


## Re-seats [param p_node]'s GRID occupancy after it was moved or rotated in
## the scene, updating the world record in the same step. Returns false when
## the node is not a tracked GRID placement or cannot be seated at its new
## spot.
## Records a move-drop failure verdict and returns false for the
## [method update_placed_node] early exits, so
## [method get_last_move_drop_result] never serves a stale verdict.
func _store_move_drop_failure(p_issue: String) -> bool:
	var failure := PlacementValidation3D.Result.new()
	failure.reject(PlacementValidation3D.Reason.MISSING_ENTRY, p_issue)
	_last_move_drop_result = failure
	return false


## Re-seats a tracked GRID placement after its transform changes and updates
## its world record. Returns false when the move is invalid; read
## [method get_last_move_drop_result] for the validation reason.
func update_placed_node(p_node: Node3D) -> bool:
	# Cleared FIRST, before any early return (#1529 review): a refusal from an
	# earlier call must never be reported for this one. Callers read this
	# channel on every false return, so a stale reason here is a wrong message
	# to the player.
	_last_move_refusal = ""
	if p_node == null or not is_instance_valid(p_node) or _world_registry == null:
		return _store_move_drop_failure("Move target is missing its node or world registry.")
	var old_mount := _mounts.placement_records.get(p_node) as PlacementMount
	if old_mount == null:
		return _store_move_drop_failure("Move target holds no mount record.")
	var world_record := _world_registry.get_record_for_root(p_node)
	if world_record == null \
		or world_record.coordinate_mode != PlacementWorldRecord.CoordinateMode.GRID:
		return _store_move_drop_failure("Move target is not a tracked GRID placement.")
	var entry := world_record.scene_entry if world_record != null else old_mount.entry
	if entry == null or _grid == null:
		return _store_move_drop_failure("Move target is missing its entry or grid.")
	# A provider that hosts live socket dependents does not move (#1529).
	# The dependent's authority is its own world record, whose mount names
	# THIS provider's socket; moving would leave it mounted on a socket its
	# provider no longer owns. This is the same refusal the demolish gate
	# and the host move/rotate gate already enforce, applied here so every
	# caller of the commit path is covered and not only host dispatch.
	if _mounts.has_live_dependents(world_record, _corner_validation_context()):
		_last_move_refusal = move_refusal_has_dependents % PlacementObjectUtils.get_display_name(
			p_node)
		p_node.global_transform = world_record.transform
		return _store_move_drop_failure(_last_move_refusal)
	var old_transform := world_record.transform if world_record != null else p_node.global_transform
	if not p_node.global_position.is_finite():
		# A non-finite carry (INF/NaN positioner) can never target a cell:
		# rounding it would fabricate a sane delta, so fail closed and
		# restore the source transform instead of poisoning the node.
		p_node.global_transform = old_transform
		return _store_move_drop_failure("Move target position is not finite.")
	var target_cell := _translated_mount_cell(old_mount.cell, old_transform.origin, p_node.global_position)
	var new_mount := _translated_mount_for_move(old_mount, target_cell, entry, p_node.global_rotation.y)

	var instance_id := world_record.placement_instance_id if world_record != null else SceneEntryInstance.ensure_on(p_node, entry).placement_instance_id
	var evidence: Variant = null
	var projections := PlacementWorldProjections.new()
	projections.identity_lookup = instance_id
	# Drop legality is validated once, below, by validate_move_drop (same
	# rules as a fresh commit plus mount-face sharing). This match only
	# arms the evidence/projection payloads per mount kind.
	match new_mount.type:
		PlacementMount.Type.CELL:
			var cells := ObjectPlacementGeometry3D.footprint_cells(
				new_mount.cell, entry, new_mount.yaw_steps)
			var cell_profile: PlacementSnapProfile3D = entry.snap_profile_3d if entry != null else null
			evidence = _cell_world_aabb(new_mount.cell, entry, new_mount.yaw_steps) \
				if cell_profile == null or cell_profile.occupy_columns else null
			projections = _grid_projection_data(instance_id, cells, new_mount, entry)
		PlacementMount.Type.EDGE:
			projections.mount_socket = new_mount.to_dict()
			projections.edge_socket = ObjectPlacementGeometry3D.edge_key(new_mount.cell, new_mount.edge)
			projections.has_edge_socket = true
		PlacementMount.Type.FACE:
			projections.mount_socket = new_mount.to_dict()
			projections.face_socket = ObjectPlacementGeometry3D.face_occupancy_key(
				new_mount.cell,
				new_mount.face_normal,
				ObjectPlacementGeometry3D.mount_height_band(entry))
			projections.has_face_socket = true
		PlacementMount.Type.TOP:
			projections.mount_socket = new_mount.to_dict()
			projections.top_socket = ObjectPlacementGeometry3D.top_key(new_mount.cell, new_mount.edge)
			projections.has_top_socket = true
		PlacementMount.Type.CORNER:
			projections.mount_socket = new_mount.to_dict()
			projections.corner_socket = ObjectPlacementGeometry3D.corner_key(new_mount.cell, new_mount.corner)
			projections.has_corner_socket = true
	var provider_faces := FaceMountResolver3D.provider_face_keys_for_mount(new_mount, entry)
	if not provider_faces.is_empty():
		projections.mount_provider_faces.assign(provider_faces)

	var local_snapshot := _mounts.capture(p_node)
	_mounts.remove(p_node)
	var move_ctx := _validation_context()
	move_ctx.preview_yaw_steps = new_mount.yaw_steps
	var drop_result := PlacementValidation3D.validate_move_drop(new_mount, entry, move_ctx)
	_last_move_drop_result = drop_result
	if not drop_result.is_valid():
		_mounts.restore(local_snapshot)
		p_node.global_transform = old_transform
		return false
	# The drop is legal: socket mounts seat onto the translated socket
	# through the placement path (free-ride slop absorbed), before the
	# world record stores the transform below.
	_reseat_moved_socket_mount(p_node, new_mount, entry)
	_mounts.apply(p_node, entry, new_mount)
	var world_updated := true
	if world_record != null:
		world_updated = _world_registry.update_root(
			p_node,
			p_node.global_transform,
			evidence,
			projections,
			new_mount.to_dict())
	if not world_updated:
		_mounts.remove(p_node)
		_mounts.restore(local_snapshot)
		p_node.global_transform = old_transform
		return _store_move_drop_failure("Move drop was rejected by the world registry.")
	_set_saved_mount_data(p_node, new_mount)
	return true


func _translated_mount_cell(
	p_old_cell: Vector3i,
	p_old_position: Vector3,
	p_new_position: Vector3,
) -> Vector3i:
	# The carry delta rounds as one vector: socket mounts sit exactly on
	# lattice boundaries, so differencing two rounded cells mis-aims by a
	# cell whenever free-ride jitter crosses a rounding boundary (a wall
	# dragged three cells with -0.07 slop would land one cell short).
	var delta := _grid.to_local(p_new_position) - _grid.to_local(p_old_position)
	var step := Vector3i(
		roundi(delta.x / _grid.cell_size.x) if _grid.cell_size.x > 0.0 else 0,
		0,
		roundi(delta.z / _grid.cell_size.z) if _grid.cell_size.z > 0.0 else 0)
	return Vector3i(p_old_cell.x + step.x, 0, p_old_cell.z + step.z)


## Records a newly committed or rehydrated [param p_node] on [param p_mount]:
## the local projection, its saved mount data, and standalone tracking. The
## one projection writer for every mount type's commit and save rehydration.
func _record_projection(p_node: Node3D, p_entry: ScenePlacementEntry, p_mount: PlacementMount) -> void:
	_mounts.apply(p_node, p_entry, p_mount)
	_set_saved_mount_data(p_node, p_mount)
	_track_placed_node(p_node)

## Frees every session's ghost and unregisters every placed node from the world
## registry (nodes are not freed). Returns false and rolls back when a removal
## is refused.
## Removes all committed projections in dependency order, atomically.
## A supporting object can be registered before its dependents, so a single
## pass is incorrect for both full disposal and a save/load world reset.
## Failures restore local and shared registries and the tree-exit generation:
## the old world remains usable and its callbacks still have the right epoch.
func _retire_all_committed_projections() -> bool:
	var previous_generation := _generation
	_generation += 1
	var placement_snapshot := snapshot_placement_state()
	var world_snapshot := _world_registry.snapshot_state() if _world_registry != null else null
	var pending: Array = placement_snapshot.placed_nodes.duplicate()
	while not pending.is_empty():
		var progressed := false
		for node: Node3D in pending.duplicate():
			if node == null or not is_instance_valid(node) or _unregister_placed_node(node):
				pending.erase(node)
				progressed = true
		if progressed:
			continue
		# No dependency can be retired safely. Restore both projections,
		# including callbacks for roots that survived the aborted transaction.
		restore_placement_state(placement_snapshot)
		if _world_registry != null:
			_world_registry.restore_state(world_snapshot)
		_generation = previous_generation
		return false
	return true


## Retires committed projections and releases this service's state. Returns
## false without disposing when a placement cannot be removed safely.
func dispose() -> bool:
	if not _retire_all_committed_projections():
		return false
	# Only the successfully retired world may discard the selected player's
	# presentation. Also unhide any real object obscured by a replace preview.
	_set_preview_hidden_replaced(null)
	_contact_ring.dispose()
	_free_ghost()
	_preview_slots.clear()
	_mounts.clear()
	if _active_entry != null:
		_active_entry = null
		active_entry_changed.emit(null)
	# Disposal is a real lifecycle boundary, not just an occupancy reset.
	# External references to this retired service must not still be able to
	# place into the old grid/registry after the host has cleared its world.
	_grid = null
	_objects_parent = null
	_settings = null
	_world_registry = null
	_lifecycle_allocator = null
	_world_id = &""
	_session_id = &""
	_preview_diagnostic_sink = Callable()
	_decision_diagnostic_sink = Callable()
	_invalidate_cell_validation_cache()
	return true

## Unregisters every placed node (for a level reset) while keeping each
## session's selection. Returns false and rolls back when a removal is refused.
func clear_placement_registries() -> bool:
	if not _retire_all_committed_projections():
		return false
	_set_preview_hidden_replaced(null)
	_free_ghost()
	_preview_slots.free_ghosts()
	_mounts.clear()
	return true


func _clear_local_placement_registries() -> void:
	_generation += 1
	_free_ghost()
	_preview_slots.free_ghosts()
	_mounts.clear()

## Copies local occupancy for [method restore_placement_state]. Pair with
## [method PlacementWorldRegistry.snapshot_state] to roll back a batch.
func snapshot_placement_state() -> ObjectMountRegistry3D:
	return _mounts.snapshot()


## Restores local occupancy from [method snapshot_placement_state].
func restore_placement_state(p_snapshot: ObjectMountRegistry3D) -> bool:
	_mounts.restore_from(p_snapshot)
	_generation += 1
	return true

## Registers an already-instanced [param p_node] (from a save) as a CELL
## placement of [param p_entry] on [param p_cell], in this service and the
## world registry. [param p_yaw_steps] of -1 reads the yaw from the node.
## Returns false when the node is already tracked or the mount is not valid.
func rehydrate_cell_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_yaw_steps: int = -1,
) -> bool:
	return _rehydrate_cell_object(p_node, p_cell, p_entry, p_yaw_steps, true)


## Local projection staging for the coordinated 3D restore boundary (see
## [method PlacementMount._apply_to_local]): registers [param p_node] on
## [param p_mount] without touching the world registry.
func _rehydrate_mount_local(p_node: Node3D, p_mount: PlacementMount, p_entry: ScenePlacementEntry) -> bool:
	match p_mount.type:
		PlacementMount.Type.EDGE:
			return _rehydrate_edge_object(p_node, p_mount.cell, p_mount.edge, p_entry, false)
		PlacementMount.Type.FACE:
			return _rehydrate_face_object(p_node, p_mount.cell, p_mount.face_normal, p_entry, false)
		PlacementMount.Type.TOP:
			return _rehydrate_top_object(p_node, p_mount.cell, p_mount.edge, p_entry, false)
		PlacementMount.Type.CORNER:
			return _rehydrate_corner_object(p_node, p_mount.cell, p_mount.corner, p_entry, false)
	return _rehydrate_cell_object(p_node, p_mount.cell, p_entry, p_mount.yaw_steps, false)


func _rehydrate_cell_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_entry: ScenePlacementEntry,
	p_yaw_steps: int,
	p_register_world: bool,
) -> bool:
	if p_node == null or _mounts.placed_nodes.has(p_node):
		return false
	var yaw_steps := p_yaw_steps
	if yaw_steps < 0:
		yaw_steps = ObjectPlacementGeometry3D.yaw_steps_from_rotation(p_node.global_rotation.y)
	var profile: PlacementSnapProfile3D = p_entry.snap_profile_3d if p_entry != null else null
	var cells: Array[Vector3i]
	if p_entry != null:
		cells = ObjectPlacementGeometry3D.footprint_cells(p_cell, p_entry, yaw_steps)
	else:
		cells = []
		cells.append(p_cell)
	if not _occupancy_gate_or_create().can_apply_cell(p_cell, cells, p_entry):
		return false
	var mount := PlacementMount.for_cell(p_cell, p_entry, yaw_steps)
	var occupancy_evidence: Variant = (
		_cell_world_aabb(p_cell, p_entry, yaw_steps)
		if profile == null or profile.occupy_columns else null)
	if p_register_world and not _register_world_record(
		p_node, p_entry, mount, occupancy_evidence,
		_grid_projection_data(SceneEntryInstance.ensure_on(p_node, p_entry).placement_instance_id, cells, mount, p_entry)):
		return false
	_record_projection(p_node, p_entry, mount)
	return true


## Shared tail of the socket rehydrate paths: registers the world record
## (with [param p_evidence] as its projection data) and records the mount.
func _rehydrate_mount(
	p_node: Node3D, p_entry: ScenePlacementEntry, p_mount: PlacementMount,
	p_register_world: bool, p_evidence: Variant,
) -> bool:
	if p_register_world and not _register_world_record(p_node, p_entry, p_mount, null, p_evidence):
		return false
	_record_projection(p_node, p_entry, p_mount)
	return true


func _rehydrate_edge_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_register_world: bool,
) -> bool:
	if p_node == null or _mounts.placed_nodes.has(p_node) or not _occupancy_gate_or_create().can_apply_edge(p_cell, p_edge, p_entry):
		return false
	_warm_entry_span(p_entry)
	return _rehydrate_mount(p_node, p_entry, PlacementMount.for_edge(p_cell, p_edge, p_entry), p_register_world, {
		&"edge_socket": ObjectPlacementGeometry3D.edge_key(p_cell, p_edge),
	})

## Registers an already-instanced [param p_node] (from a save) on the [param
## p_corner] corner of [param p_cell]. Returns false when the node is already
## tracked or the mount is not valid.
func rehydrate_corner_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_entry: ScenePlacementEntry,
) -> bool:
	return _rehydrate_corner_object(p_node, p_cell, p_corner, p_entry, true)


func _rehydrate_corner_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_corner: Vector3i,
	p_entry: ScenePlacementEntry,
	p_register_world: bool,
) -> bool:
	if p_node == null or _mounts.placed_nodes.has(p_node) or not _occupancy_gate_or_create().can_apply_corner(p_cell, p_corner, p_entry):
		return false
	return _rehydrate_mount(p_node, p_entry, PlacementMount.for_corner(p_cell, p_corner, p_entry), p_register_world, {
		&"corner_socket": ObjectPlacementGeometry3D.corner_key(p_cell, p_corner),
	})


## Registers an already-instanced [param p_node] (from a save) on the [param
## p_face_normal] face of [param p_cell]. Returns false when the node is
## already tracked or the mount is not valid.
func rehydrate_face_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_face_normal: Vector3i,
	p_entry: ScenePlacementEntry,
) -> bool:
	return _rehydrate_face_object(p_node, p_cell, p_face_normal, p_entry, true)


func _rehydrate_face_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_face_normal: Vector3i,
	p_entry: ScenePlacementEntry,
	p_register_world: bool,
) -> bool:
	if p_node == null or _mounts.placed_nodes.has(p_node) or not _occupancy_gate_or_create().can_apply_face(p_cell, p_face_normal, p_entry):
		return false
	return _rehydrate_mount(p_node, p_entry, PlacementMount.for_face(p_cell, p_face_normal, p_entry), p_register_world, {
		&"face_socket": ObjectPlacementGeometry3D.face_occupancy_key(
			p_cell, p_face_normal, ObjectPlacementGeometry3D.mount_height_band(p_entry)),
	})


## Registers an already-instanced [param p_node] (from a save) on the TOP mount
## above the [param p_edge] edge of [param p_cell]. Returns false when the node
## is already tracked or the mount is not valid.
func rehydrate_top_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
) -> bool:
	return _rehydrate_top_object(p_node, p_cell, p_edge, p_entry, true)


func _rehydrate_top_object(
	p_node: Node3D,
	p_cell: Vector3i,
	p_edge: Vector3i,
	p_entry: ScenePlacementEntry,
	p_register_world: bool,
) -> bool:
	if p_node == null or _mounts.placed_nodes.has(p_node) or not _occupancy_gate_or_create().can_apply_top(p_cell, p_edge, p_entry):
		return false
	return _rehydrate_mount(p_node, p_entry, PlacementMount.for_top(p_cell, p_edge, p_entry), p_register_world, {
		&"top_socket": ObjectPlacementGeometry3D.top_key(p_cell, p_edge),
	})


## Save data for [param p_node]: its mount dictionary, entry, and world record
## save data. Empty when the node is not tracked.
func get_save_metadata(p_node: Node3D) -> Dictionary:
	var mount: PlacementMount = _mounts.placement_records.get(p_node)
	if mount == null:
		return {}
	var result := {"mount": mount.to_dict(), "entry": mount.entry}
	if _world_registry != null:
		var record := _world_registry.get_record_for_root(p_node)
		if record != null:
			result["record"] = record.to_save_data()
	return result

## Every node this service tracks as placed (a copy).
func get_placed_nodes() -> Array[Node3D]:
	return _mounts.placed_nodes.duplicate()

## The live mount index, for inspection. Change placements through the
## service, never by editing its maps.
func get_mounts() -> ObjectMountRegistry3D:
	return _mounts

## Grid column of [param p_node]'s world position, or [constant MISS].
func cell_from_world_position(p_node: Node3D) -> Vector3i:
	if _grid == null or p_node == null:
		return MISS
	return cell_from_world_point(p_node.global_position)


## Grid column of world point [param p_world_position], or [constant MISS]
## before [method configure].
func cell_from_world_point(p_world_position: Vector3) -> Vector3i:
	if _grid == null:
		return MISS
	return ObjectPlacementGeometry3D.column_key(
		_grid.local_to_map(_grid.to_local(p_world_position)))


func _ensure_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		return
	if _active_entry == null or _active_entry.packed_scene == null:
		return
	_ghost = _active_entry.packed_scene.instantiate() as Node3D
	if _ghost == null:
		return
	_preview_slots.bound_pool.disable_collisions(_ghost)
	_objects_parent.add_child(_ghost)
	_ghost.visible = false
	_ghost_valid = false

func _free_ghost() -> void:
	_ghost_tint.untrack_ghost()
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_preview_slots.bound_pool.clear()
	_ghost = null
	_ghost_valid = false
	_preview_cell = MISS
	_preview_mount = PreviewMount.NONE
	_preview_edge = Vector3i.ZERO
	_contact_ring.hide()

func _emit_decision_diagnostic(
	p_cell: Vector3i, p_mount_mode: StringName, p_issues: Array[String],
	p_normal: Vector3i = Vector3i.ZERO
) -> void:
	_PreviewDiagnostics3D.emit_decision(
		_decision_diagnostic_sink if _decision_diagnostic_sink.is_valid() else _preview_diagnostic_sink,
		p_cell, p_mount_mode, p_issues, p_normal, _ghost)

func _emit_preview_diagnostic(
	p_cell: Vector3i, p_mount_mode: StringName, p_valid: bool, p_issues: Array[String],
	p_normal: Vector3i = Vector3i.ZERO
) -> void:
	if _world_registry != null and _preview_diagnostic_sink.is_valid():
		_PreviewDiagnostics3D.emit_preview(
			_preview_diagnostic_sink, p_cell, p_mount_mode, p_valid, p_issues, p_normal,
			_ghost, _active_entry, _preview_hidden_replaced)
