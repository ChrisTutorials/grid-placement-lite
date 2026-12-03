## The 3D placement cursor. Finds the GridMap cell under the mouse.
##
## Casts a ray from the camera through the mouse position and reports the
## cell it lands on, preferring objects that block [member cursor_collision_mask]
## over the ground behind them. Assign [member session] and it connects to the
## nearest [GridPlacementHost] on its own.
class_name GridPositioner3D
extends Node3D


## Where the cursor ray last landed: the point, surface normal, grid cell,
## and the object hit. [member has_hit] is false when nothing was hit.
class PickHit:
	extends RefCounted
	var has_hit: bool = false
	var position: Vector3 = Vector3.INF
	var normal: Vector3 = Vector3.ZERO
	var cell: Vector3i = GridPositioner3D.MISS
	var collider: Object = null

## Emitted when the cursor moves to a different cell. Passes [constant MISS]
## when the cursor leaves the grid, such as pointing at the sky.
signal cell_changed(p_cell: Vector3i)

## Emitted when a mouse button is pressed over a cell.
signal cell_clicked(p_cell: Vector3i, p_button_index: int)

## Emitted on every mouse move over the grid, even within the same cell.
## Use it for things that depend on where in the cell the cursor is, such as
## which edge or face a piece mounts on.
signal cursor_moved(p_cell: Vector3i)

const LOG_PREFIX: String = "[GridPositioner3D]"
## Sentinel returned by [method ray_from_screen_to_cell] on a grid miss; same
## contract as [GridCellRaycaster3D.MISS].
const MISS := GridCellRaycaster3D.MISS

#region Member variables

## Targeting state holding this positioner. Re-bind via
## [method set_targeting_state] when the active session changes.
var _targeting_state: GridTargetingState:
	set(value):
		if _targeting_state == value:
			return
		remove_self_as_positioner()
		_targeting_state = value
		if is_instance_valid(_targeting_state):
			# Write the 3D-typed parallel field
			# [member GridTargetingState.positioner_3d], not the 2D positioner.
			_targeting_state.positioner_3d = self

var _debug_settings: PlacementDebugSettings
var _targeting_settings: GridTargetingSettings
var _mode_state: ModeState
var _manipulation_state: ManipulationState
var _raycaster: GridCellRaycaster3D

## Camera to cast from. When empty, the viewport's active camera is used.
@export var camera: Camera3D

## GridMap to target. When empty, the level's target grid is used.
@export var grid: GridMap

## The player session this cursor belongs to. When set, the cursor connects
## to the nearest [GridPlacementHost] when it enters the scene.
@export var session: PlacementSession

## Optional actor this cursor places for (the player). In 3D the camera is not
## automatically the player's inventory owner, so this stays a separate
## reference. The session is the authority; leave empty for actor-free
## placement. Assigning it at runtime rebinds the session.
@export var placer_root: Node:
	set(value):
		var previous := placer_root
		placer_root = value
		_apply_placer_root(previous)

## Physics layers that stop the cursor ray, so pointing at a wall targets the
## wall instead of the floor behind it. Openings without collision, such as
## doorways, let the ray through. Set to none to always target the ground.
@export_flags_3d_physics var cursor_collision_mask: int = 1

## Cell-boundary hysteresis for mouse picking, as a fraction of the smaller
## horizontal cell size. Vertical motion in a 45-degree isometric view maps to
## the cell diagonal; without a dead band the pick flips between the two cells
## straddling that diagonal. Set to 0 to disable.
@export_range(0.0, 0.5, 0.01) var cell_stick_fraction: float = ObjectPlacementGeometry3D.EDGE_STICK_FRACTION

## Injected cursor-source callable returning a [Vector2] screen position;
## tests inject a fixed value for deterministic positioning.
var cursor_source: Callable
var _cursor_screen_resolver := CursorScreenResolver.new()

## Policy answering pointer-over-UI for press gating. Games whose UI never
## drives viewport hover, and headless tests (hover needs a display),
## replace this with a custom [PositionerUIPolicy].
var ui_policy: PositionerUIPolicy


func _init() -> void:
	ui_policy = PositionerUIPolicy.new()

## Enables/disables input processing; mirrors the 2D positioner's
## [code]input_processing_enabled[/code].
var input_processing_enabled: bool = false

## Last cell reported via [signal cell_changed] (dedupe guard); MISS both
## before the first hover and while the ray is off the grid.
var _last_emitted_cell: Vector3i = MISS

## Ground point of the last motion, used by cell-boundary hysteresis.
## [constant Vector3.INF] when the ray did not cross the ground.
var _last_ground_point: Vector3 = Vector3.INF

## Cache for the stacking terrain target: the raw pick cell and the walked-up
## target last resolved for it. While the pointer stays on the same raw cell,
## the target does not climb further after a paint commits there; the player
## must move to a new cell to stack again.
var _last_terrain_raw_cell: Vector3i = MISS
var _last_terrain_target_cell: Vector3i = MISS

## Last resolved cursor cell, or [constant MISS] if none yet. Host 3D terrain
## drags read this instead of re-raycasting every frame.
func get_current_cell() -> Vector3i:
	return _last_emitted_cell


## Terrain placement cell. A stacking entry climbs full-height blocks to the
## first free cell above that column ([method TerrainStacking3D.stacked_cell]).
## When [method TilePlacementEntry.builds_on_thin_tiles] is true, a thin pad is climbed too,
## so a block builds on it instead of replacing it. The raycaster resolves a
## top face to the item underneath, which is correct for INFO/MOVE/DEMOLISH.
## The green quad, terrain preview, and this read share the cell; the host
## commit uses the same climb without this pointer cache.
## The result is memoised per raw cell so a committed paint does not make the
## cursor jump up a level while the pointer is stationary. Diagnostic reads pass
## [param p_update_memo] = false: capturing evidence must not be able to change
## the next preview or commit.
func get_terrain_target_cell_3d(p_update_memo: bool = true) -> Vector3i:
	var cell := get_current_cell()
	if cell == MISS:
		return MISS
	var grid_ref := _get_target_grid()
	if grid_ref == null:
		return cell
	var active: PlacementSession = session
	if active == null:
		var host := GridPlacementHost.find_host_from(self)
		if host != null:
			active = host.get_session()
	var entry: TilePlacementEntry = active.selected_terrain_entry if active != null else null
	if entry == null or not entry.stacks_on_occupied_cells:
		if p_update_memo:
			_last_terrain_raw_cell = MISS
			_last_terrain_target_cell = MISS
		return cell
	# Same raw cell as last resolved: keep the last target so a committed
	# paint does not make the cursor jump up a level under a stationary
	# pointer. Moving to a new cell resolves (and stacks) again.
	if cell == _last_terrain_raw_cell and _last_terrain_target_cell != MISS:
		return _last_terrain_target_cell
	# 64 rows matches the old walk cap. stacked_cell stops on the row past
	# the last climbed tile, so the cap is the start row plus 63.
	var target := TerrainStacking3D.stacked_cell(
		grid_ref, true, cell, cell.y + 63, entry.builds_on_thin_tiles())
	if p_update_memo:
		_last_terrain_raw_cell = cell
		_last_terrain_target_cell = target
	return target


## Restores the cursor to [param p_cell] without emitting cell_changed.
## Deferred commits/paints move the node on the physics clock; syncing the
## emitted-cell authority here keeps [method get_current_cell] and the
## node-derived host read in agreement.
## Pick evidence for diagnostics and tests: the emitted cell plus the
## raycaster's marched/side/plane evidence and the plain-ground policy.
func get_pick_observability() -> Dictionary:
	var evidence: Dictionary = _raycaster.get_last_pick_evidence() if _raycaster != null else {}
	var hit := get_last_pick_hit()
	var collider_path := ""
	var collider_class := ""
	if hit.collider is Node and is_instance_valid(hit.collider):
		var collider_node := hit.collider as Node
		collider_path = str(collider_node.get_path()) if collider_node.is_inside_tree() else str(collider_node.name)
		collider_class = collider_node.get_class()
	# The hit is the cached winner from the same pick as the cells/ray above.
	# Keep Nodes out of the JSON-safe evidence payload.
	var hit_distance: float = evidence.get("hit_distance", INF)
	evidence["hit"] = {
		"has_hit": hit.has_hit,
		"position": hit.position if hit.has_hit else null,
		"normal": hit.normal if hit.has_hit else null,
		"cell": hit.cell if hit.has_hit else null,
		"collider": collider_path,
		"collider_class": collider_class,
		"distance": hit_distance if hit.has_hit else INF,
	}
	evidence["emitted_cell"] = _last_emitted_cell
	# The two cells a stack decision is made from: the ground column under the
	# cursor (where the piece goes) and the owner cell of the piece the ray hit
	# (what it stands on). A wide host maps its pick shell to an edge cell, so
	# logging only the hit cell cannot explain why a piece landed where it did.
	evidence["ground_cell"] = _raycaster.last_ground_cell if _raycaster != null else MISS
	evidence["volume_owner_cell"] = _raycaster.last_volume_owner_cell \
		if _raycaster != null else MISS
	var terrain_target := get_terrain_target_cell_3d(false)
	evidence["terrain_target_cell"] = terrain_target
	# True only for a full-height block under the cursor. A thin pad is
	# false here even when the stacking target has climbed above it.
	var support_grid := _get_target_grid()
	evidence["terrain_support_is_block"] = _last_emitted_cell != MISS \
		and TerrainStacking3D.is_block(support_grid, _last_emitted_cell)
	var terrain_issues: Array[String] = []
	var host := GridPlacementHost.find_host_from(self)
	if terrain_target != MISS and host != null and session != null \
			and not session.selected_terrain_name.is_empty():
		var terrain := host.get_terrain_service_for_session(session)
		if terrain != null:
			terrain_issues = terrain.validate_terrain_cell(
				session.selected_terrain_name, terrain_target, null,
				session.selected_terrain_entry, session.selected_terrain_palette)
	evidence["terrain_issues"] = terrain_issues
	evidence["plain_ground_policy"] = _placement_wants_plain_ground() or _move_drag_wants_plain_ground()
	evidence["object_volumes"] = _object_volumes_3d().size()
	# The plane the cursor targets. Without it a log cannot explain why the
	# same pixel resolves different rows after a storey change.
	evidence["plane_y"] = _raycaster.ground_plane_y if _raycaster != null else 0.0
	evidence["prefer_plane"] = _raycaster.prefer_plane if _raycaster != null else false
	evidence["plane_targeting"] = _raycaster.prefer_plane if _raycaster != null else false
	var cam: Camera3D = _raycaster.camera if _raycaster != null else null
	if cam != null:
		evidence["camera"] = str(cam.get_path())
		evidence["camera_transform"] = cam.global_transform
		evidence["camera_projection"] = cam.projection
		evidence["camera_ortho_size"] = cam.size
		evidence["camera_fov"] = cam.fov
		evidence["camera_current"] = cam.current
		if cam.is_inside_tree():
			evidence["camera_viewport_size"] = cam.get_viewport().get_visible_rect().size
	return evidence


## One compact, JSON-safe view of how the pointer resolved: screen point,
## camera, targeting plane, pick tier, resolved cells and the hit. Captures,
## probes and bug reports read this instead of re-deriving the pipeline from
## half a dozen getters that can disagree.
func get_targeting_snapshot(p_screen: Vector2 = Vector2.INF) -> Dictionary:
	var ray := _raycaster
	var cam: Camera3D = ray.camera if ray != null else null
	var screen := p_screen
	if screen == Vector2.INF and ray != null:
		screen = ray.last_screen_pos
	var viewport_size := Vector2.ZERO
	if cam != null and cam.is_inside_tree():
		viewport_size = cam.get_viewport().get_visible_rect().size
	var hit := get_last_pick_hit()
	return {
		"screen": screen,
		"cell": get_current_cell(),
		"emitted_cell": _last_emitted_cell,
		"ground_cell": ray.last_ground_cell if ray != null else MISS,
		"volume_owner_cell": ray.last_volume_owner_cell if ray != null else MISS,
		"tier": ray.last_pick_tier_3d if ray != null else &"",
		"plane_y": ray.ground_plane_y if ray != null else 0.0,
		"prefer_plane": ray.prefer_plane if ray != null else false,
		"camera_projection": cam.projection if cam != null else -1,
		"camera_ortho_size": cam.size if cam != null else 0.0,
		"camera_fov": cam.fov if cam != null else 0.0,
		"camera_position": cam.global_position if cam != null else Vector3.ZERO,
		"viewport": viewport_size,
		"hit_position": hit.position if hit.has_hit else null,
		"hit_cell": hit.cell if hit.has_hit else null,
	}


func restore_cell(p_cell: Vector3i) -> void:
	if p_cell == MISS:
		return
	var grid_ref: GridMap = _get_target_grid()
	if grid_ref == null:
		return
	PlacementPositioning3DUtils.move_to_tile_center(self, p_cell, grid_ref)
	_last_emitted_cell = p_cell

#endregion

## Self-configures from [member session] and registers with the nearest host.
func _ready() -> void:
	if session != null:
		_self_configure_from_session()
		_apply_placer_root(null)

## Writes [member placer_root] to the session through the session's precedence
## rule: an explicit binding this positioner did not write wins.
func _apply_placer_root(p_previous: Node) -> void:
	if session == null:
		return
	session.bind_positioner_placer_root(placer_root, p_previous)

func _self_configure_from_session() -> void:
	set_dependencies(
		session.get_states(),
		session.grid_placement_bundle,
		true,
	)
	_log_state_flow("_self_configure_from_session -> ready=%s" % str(is_input_ready()))
	_register_with_host()

## Registers this positioner's session with the nearest [GridPlacementHost]
## for input routing (split-screen support).
func _register_with_host() -> void:
	var host := GridPlacementHost.find_host_from(self)
	if host != null and session != null:
		host.register_session(self, session)

## Input dispatch: mouse motion ray-casts to a cell; a mouse button emits
## [signal cell_clicked]. Mirrors the 2D positioner's [code]_input[/code] signature.
func _input(event: InputEvent) -> void:
	if not are_dependencies_ready() or not is_input_ready():
		return
	# Mouse motion: ray-cast the cursor screen position to a GridMap cell.
	if event is InputEventMouseMotion:
		# Motion over the placement UI must clear the world target, not keep
		# tracking the cell behind the panel. Clicks are already gated below.
		if ui_policy != null and ui_policy.is_over_ui(get_viewport()):
			_emit_miss()
			return
		_handle_mouse_motion_event(event as InputEventMouseMotion)
		return

	# Mouse button: let consumers decide what the click means.
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var click := event as InputEventMouseButton
		if _raycaster == null or _raycaster.camera == null:
			return
		# _input runs before the GUI consumes the event: a press over a
		# catalog/palette control whose ray hits a cell must not emit a
		# world click (spurious placement plus action-log failure lines).
		# Motion still tracks so the hover ghost follows; only presses gate.
		if ui_policy != null and ui_policy.is_over_ui(get_viewport()):
			_report_ui_consumed_press(click)
			return
		_sync_cursor_collision_mask()
		_sync_raycaster_terrain_intent()
		# Volumes and owners are one snapshot. The climb below must see the
		# same owners the ray used, or a stack click lands in the crate's cell.
		var click_volumes := _object_volumes_3d()
		var click_owners := _object_volume_owners_3d()
		var clicked_cell: Vector3i = _raycaster.ray_from_screen_to_cell_occluded(
			click.position, click_volumes, _pick_entry_nudge(), click_owners)
		# Hover already climbs a stacking piece onto the free cell above the
		# crate. The click used to keep the raw pick, so the ghost sat above
		# while the commit landed in the crate's own cell and was refused.
		clicked_cell = _resolve_column_stack_cell(clicked_cell, click_owners)
		# A click is a deliberate target. Boundary stickiness exists to
		# damp hover jitter; applying it here rewrote the clicked cell to
		# the previous hover cell (raw != resolved in the evidence).
		var raw_clicked_cell := clicked_cell
		# The host dispatches this click from _unhandled_input (a later
		# phase), reading the positioner cell + ray. Publish the click's
		# own raycast so acquisition resolves what was clicked, not the
		# last motion: a sky click records a miss instead of inheriting
		# the stale hover cell.
		if _targeting_state != null:
			_targeting_state.pick_ray_origin_3d = _raycaster.last_ray_origin
			_targeting_state.pick_ray_dir_3d = _raycaster.last_ray_dir
			_targeting_state.has_live_pick_ray_3d = clicked_cell != MISS
			_targeting_state.last_click_missed_3d = clicked_cell == MISS
		if clicked_cell == MISS:
			_emit_miss()
		else:
			# Publish the click before diagnostics and the host's unhandled input.
			var grid_ref: GridMap = _get_target_grid()
			if grid_ref != null:
				PlacementPositioning3DUtils.move_to_tile_center(self, clicked_cell, grid_ref)
			_last_emitted_cell = clicked_cell
		if _debug_settings != null and _debug_settings.is_grid_positioner_logging_enabled(
				PlacementDebugSettings.GridPositionerLogMode.MOUSE_INPUT):
			var click_evidence := get_pick_observability()
			click_evidence["event"] = "click"
			click_evidence["button"] = click.button_index
			click_evidence["click_screen"] = click.position
			click_evidence["click_raw_cell"] = raw_clicked_cell
			click_evidence["click_resolved_cell"] = clicked_cell
			PlacementLogger.verbose("[GridPositioner3D] click %s" % str(click_evidence))
		if clicked_cell == MISS:
			return
		cell_clicked.emit(clicked_cell, click.button_index)

## Tells the host a press went to the GUI, so the failure evidence names it
## instead of the previous dispatch (the host never sees this event).
func _report_ui_consumed_press(p_event: InputEvent) -> void:
	var host := GridPlacementHost.find_host_from(self)
	if host != null:
		host.record_ui_consumed_gesture(p_event)

## Enables input handling on this node; mirrors the 2D positioner's
## [code]set_input_processing_enabled[/code].
func set_input_processing_enabled(p_enabled: bool) -> void:
	input_processing_enabled = p_enabled
	set_process_input(p_enabled)
	if p_enabled:
		refresh_cell_from_mouse()

## Re-syncs the cell from the current mouse position when input resumes after
## a suspend (or the camera moved without mouse motion), avoiding a stale
## cursor. Uses the occluded pick exactly like motion/click dispatch, so the
## refresh agrees with hover instead of reporting the plain ground cell
## behind an aimed object.
func refresh_cell_from_mouse() -> void:
	_sync_raycaster_terrain_intent()
	if not are_dependencies_ready() or not is_input_ready() or _raycaster == null:
		return
	if _raycaster.camera == null:
		return
	var viewport := get_viewport()
	if viewport == null:
		return
	if ui_policy != null and ui_policy.is_over_ui(viewport):
		_emit_miss()
		return
	var mouse_pos: Vector2 = viewport.get_mouse_position()
	_sync_cursor_collision_mask()
	_publish_smooth_tracking(mouse_pos)
	var volumes2 := _object_volumes_3d()
	var owners2 := _object_volume_owners_3d()
	var cell: Vector3i = _raycaster.ray_from_screen_to_cell_occluded(mouse_pos, volumes2, _pick_entry_nudge(), owners2)
	cell = _resolve_column_stack_cell(cell, owners2)
	if cell == MISS:
		if _targeting_state != null and _raycaster != null:
			_targeting_state.pick_ray_origin_3d = _raycaster.last_ray_origin
			_targeting_state.pick_ray_dir_3d = _raycaster.last_ray_dir
			_targeting_state.has_live_pick_ray_3d = false
		if MISS != _last_emitted_cell:
			_last_emitted_cell = MISS
			cell_changed.emit(MISS)
		return
	# Do not hold the last cell over unsupported/invalid columns: let the
	# cursor follow the pointer freely so blocked feedback can be shown.
	var _surface_ok := _surface_height_for_cell(cell) != ObjectPlacementGeometry3D.NO_GROUND
	if _surface_ok:
		cell = _apply_cell_stickiness(cell, _last_ground_point)
	var grid_ref: GridMap = _get_target_grid()
	if grid_ref == null:
		return
	if _targeting_state != null:
		_targeting_state.pick_ray_origin_3d = _raycaster.last_ray_origin
		_targeting_state.pick_ray_dir_3d = _raycaster.last_ray_dir
		_targeting_state.has_live_pick_ray_3d = true
	PlacementPositioning3DUtils.move_to_tile_center(self, cell, grid_ref)
	# Every resolved pick publishes (socket mounts vary within a cell,
	# including camera-move refreshes that land on the same cell); the
	# deduped cell_changed below covers transitions only.
	cursor_moved.emit(cell)
	if cell != _last_emitted_cell:
		_last_emitted_cell = cell
		cell_changed.emit(cell)
		if _debug_settings != null and _debug_settings.is_grid_positioner_logging_enabled(
				PlacementDebugSettings.GridPositionerLogMode.POSITIONING):
			PlacementLogger.verbose("[GridPositioner3D] pick %s" % str(get_pick_observability()))

## Returns true when dependencies are injected AND a target grid is assigned.
func is_input_ready() -> bool:
	return _targeting_state != null and _get_target_grid() != null

## Returns true when all critical dependencies are injected.
func are_dependencies_ready() -> bool:
	return _targeting_settings != null and _mode_state != null

## Dependency injection helper for tests and advanced use. Prefer
## [method resolve_placement_dependencies] at runtime. [param enable_input]
## enables input processing immediately.
func set_dependencies(p_states: PlacementStates, p_config: GridPlacementBundle, enable_input: bool = true) -> void:
	_targeting_state = p_states.targeting
	_mode_state = p_states.mode
	_manipulation_state = p_states.manipulation
	_debug_settings = p_config.settings.debug if p_config != null and p_config.settings != null else null
	_targeting_settings = p_config.settings.targeting if p_config != null and p_config.settings != null else null
	# The raycaster owns the ray-cast math; positioner owns the DI + input lifecycle.
	_free_raycaster()
	_raycaster = GridCellRaycaster3D.new()
	_raycaster.camera = camera if camera != null else _resolve_default_camera()
	_raycaster.grid = grid if grid != null else _get_target_grid()
	_raycaster.ground_plane_y = 0.0
	_raycaster.cursor_collision_mask = cursor_collision_mask
	_raycaster.placement_relevance_filter = is_placement_relevant_collider
	_try_wire_surface_height_source()
	if _targeting_state != null:
		# Write the 3D-typed parallel field, not the 2D positioner.
		_targeting_state.positioner_3d = self
	if enable_input:
		input_processing_enabled = true
		set_process_input(true)
	validate_dependencies()

## Re-binds the positioner to the active session's targeting state at
## runtime. The positioner is configured once at scene-load with the fallback
## session; a stale binding writes cells against MapA while rules read MapB,
## firing [WithinTilemapBoundsRule] on valid cells
## (gbd-s-valid-map-area-regression).
func set_targeting_state(p_targeting_state: GridTargetingState) -> void:
	# Same-state rebinds are the host's per-event safeguard, not a session
	# change: clearing the live ray here would force every click onto the
	# column fallback while hover resolves by ray (click/hover disagreement).
	# Only a real session change invalidates the ray.
	if _targeting_state == p_targeting_state:
		return
	_targeting_state = p_targeting_state
	if _targeting_state != null:
		_targeting_state.has_live_pick_ray_3d = false
	# Re-wire the raycaster to the new grid.
	if _raycaster != null:
		_raycaster.grid = _get_target_grid()

## Moves the positioner to the viewport center cell (screen center -> camera
## ray -> GridMap). 3D analog of [code]GridPositioner2D.move_to_viewport_center_tile[/code].
## [return] The tile coordinate, or [constant MISS] on a camera-ray miss.
func move_to_viewport_center_tile() -> Vector3i:
	if not is_input_ready():
		return MISS
	_ensure_raycaster()
	var viewport: Viewport = get_viewport()
	if viewport == null or _raycaster.camera == null:
		return MISS
	var screen_center: Vector2 = viewport.get_visible_rect().get_center()
	return _raycaster.ray_from_screen_to_cell(screen_center)

## Moves the positioner to the cell center under the cursor, falling back to
## viewport center. [return] The tile coordinate, or [constant MISS] on miss / no input.
func move_to_cursor_center_tile() -> Vector3i:
	if not is_input_ready():
		return MISS
	_ensure_raycaster()
	var screen_pos: Vector2 = _get_cursor_screen_position()
	if _raycaster.camera == null:
		return MISS
	return _raycaster.ray_from_screen_to_cell(screen_pos)


## Returns the cell under [param p_screen_pos], or [constant MISS] on miss /
## empty cell / null inputs. Lazily creates the raycaster; tests may set
## [member camera] + [member grid] directly.
func ray_from_screen_to_cell(p_screen_pos: Vector2) -> Vector3i:
	_ensure_raycaster()
	return _raycaster.ray_from_screen_to_cell(p_screen_pos)


## Occluded variant of [method ray_from_screen_to_cell]: the exact pick the
## motion/click dispatch resolves (live registry volumes + owners + entry
## nudge), for callers that must preview or assert what an already-settled
## pointer aims at without pushing another event.
func ray_from_screen_to_cell_occluded(p_screen_pos: Vector2) -> Vector3i:
	_ensure_raycaster()
	if _raycaster.camera == null:
		return MISS
	return _raycaster.ray_from_screen_to_cell_occluded(
		p_screen_pos, _object_volumes_3d(), _pick_entry_nudge(),
		_object_volume_owners_3d())


## Last winning cursor hit from the raycaster pick (one ray, one hit): the hit
## position, face normal, and cell of the tier that won, so socket picks
## (wall edge/corner/top) resolve from the SAME hit the cell came from.
## Always returns a [GridPositioner3D.PickHit]; [member PickHit.has_hit] is
## false when the raycaster is unwired, before any pick, or after a miss.
## collider names the physics body behind physics-tier wins ([code]null[/code]
## for volume/ground wins). Callers must check the hit cell matches their
## pick cell (press-anchored drags re-read a stored hit); on mismatch they
## fall back to their own ray. Callers must also reject a non-null collider
## that fails [method is_placement_relevant_collider] (set dressing the
## shared hit resolved through before the filter wired).
func get_last_pick_hit() -> PickHit:
	var hit := PickHit.new()
	if _raycaster != null and _raycaster.has_last_hit:
		hit.has_hit = true
		hit.position = _raycaster.last_hit_position
		hit.normal = _raycaster.last_hit_normal
		hit.cell = _raycaster.last_hit_cell
		hit.collider = _raycaster.last_hit_collider
	return hit

## Placement relevance of a physics pick collider: true for the target grid
## (or its tile bodies) and for bodies rooted at a registry record (placed
## walls/doors/floors); false for set dressing, rocks, the player, and any
## other unregistered body. Wired as the raycaster's
## [member GridCellRaycaster3D.placement_relevance_filter] in
## [_ensure_raycaster], and called directly by socket consumers guarding a
## shared hit. Fails open (legacy accept-all) when the grid, host, or
## registry is unavailable: the filter is strict only where verifiable.
func is_placement_relevant_collider(p_collider: Object) -> bool:
	if not (p_collider is Node):
		return false
	var node := p_collider as Node
	var pick_grid: GridMap = grid if grid != null else _get_target_grid()
	if pick_grid == null:
		return true
	if node == pick_grid or pick_grid.is_ancestor_of(node):
		return true
	var host := GridPlacementHost.find_host_from(self)
	if host == null:
		return true
	var registry := host.get_placement_world_registry_3d()
	if registry == null:
		return true
	var probe: Node = node
	while probe != null:
		if registry.get_record_for_root(probe) != null:
			return true
		probe = probe.get_parent()
	return false

## Lazily creates the raycaster used by the camera ray-cast math. Idempotent.
func _ensure_raycaster() -> void:
	if _raycaster == null:
		_raycaster = GridCellRaycaster3D.new()
		_raycaster.camera = camera if camera != null else _resolve_default_camera()
		_raycaster.grid = grid if grid != null else _get_target_grid()
		_raycaster.ground_plane_y = 0.0
		_raycaster.cursor_collision_mask = cursor_collision_mask
		_raycaster.placement_relevance_filter = is_placement_relevant_collider
	_sync_raycaster_terrain_intent()
	_sync_cursor_collision_mask()

## Returns the underlying raycaster for tests / advanced callers.
func get_raycaster() -> GridCellRaycaster3D:
	return _raycaster


## Returns validation issues (empty if valid); mirrors the 2D positioner's
## [code]get_runtime_issues[/code].
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if _targeting_state == null:
		issues.append("GridTargetingState is not injected")
	if _targeting_settings == null:
		issues.append("GridTargetingSettings is not injected")
	if _mode_state == null:
		issues.append("ModeState is not injected")
	if _raycaster == null:
		issues.append("GridCellRaycaster3D is not configured (call resolve_placement_dependencies first)")
	elif _raycaster.camera == null:
		issues.append("GridCellRaycaster3D has no camera")
	elif _raycaster.grid == null:
		issues.append("GridCellRaycaster3D has no grid")
	return issues

## Logs the issues via the configured logger; mirrors the 2D positioner's
## [code]validate_dependencies[/code].
func validate_dependencies() -> bool:
	var issues := get_runtime_issues()
	if not issues.is_empty():
		issues.append("GridPositioner3D at %s has runtime issues." % self.get_path())
		for issue in issues:
			PlacementLogger.warn(issue)
	return issues.is_empty()

## Clears [member GridTargetingState.positioner_3d] when it points at this
## node; mirrors the 2D positioner's [code]remove_self_as_positioner[/code].
func remove_self_as_positioner() -> void:
	if is_instance_valid(_targeting_state):
		if _targeting_state.positioner_3d == self:
			_targeting_state.positioner_3d = null

func _exit_tree() -> void:
	var host := GridPlacementHost.find_host_from(self)
	if host != null:
		host.unregister_session(self)
	remove_self_as_positioner()
	_free_raycaster()

#region Private helpers

func _free_raycaster() -> void:
	if not is_instance_valid(_raycaster):
		_raycaster = null
		return
	if _raycaster.is_inside_tree():
		_raycaster.queue_free()
	else:
		_raycaster.free()
	_raycaster = null

## 6.0.0-213: session-bound [member GridTargetingState.target_map_3d] takes
## precedence over the @export grid fallback so multi-session dispatch never
## reads a stale inspector value.
## Returns the 3D object placement service via the host, or null.
func _host_service() -> ObjectPlacementService3D:
	var host := GridPlacementHost.find_host_from(self)
	if host == null:
		return null
	return host.get_object_placement_service_3d()


## Cell a stacking click or hover must use. A piece that requires column
## support climbs to the first free cell above a provider in [param p_cell]'s
## column. Every other entry keeps [param p_cell]. Hover, refresh, and click
## all go through here so the ghost and the commit name the same cell.
func _resolve_column_stack_cell(p_cell: Vector3i, p_owners: Array[Vector3i]) -> Vector3i:
	if p_cell == MISS:
		return p_cell
	var entry := _active_stack_entry()
	var profile: PlacementSnapProfile3D = entry.snap_profile_3d if entry != null else null
	if profile == null or not profile.require_column_support:
		return p_cell
	var host := GridPlacementHost.find_host_from(self)
	var reg := host.get_placement_world_registry_3d() if host != null else null
	# Which piece the cursor is on answers "is there something to stand on?".
	# A wide room's pick shell and hit margins can resolve to an edge cell, so
	# the hit cell alone would say no. Where the piece GOES is still the column
	# under the cursor: a 3x1 over a 2x1 must land where the player points, not
	# on the host room's anchor cell, or the host pulls every wider piece left.
	var picked_owner: Vector3i = _raycaster.last_volume_owner_cell \
		if _raycaster != null else MISS
	var has_provider := picked_owner != MISS or p_owners.has(p_cell)
	if not has_provider and reg != null:
		has_provider = reg.find_column_mount_record_3d(p_cell) != null
	if not has_provider:
		return p_cell
	var climb_from: Vector3i = p_cell
	if picked_owner != MISS:
		# The ground column under the cursor, not the cell the ray struck or
		# the host's anchor: a 3x1 aimed at a 2x1's right-hand cell must stand
		# on that column, and a perspective ray strikes the room's roof well
		# inside the pixel's column.
		var aimed: Vector3i = _raycaster.last_ground_cell \
			if _raycaster.last_ground_cell != MISS else p_cell
		climb_from = Vector3i(aimed.x, picked_owner.y, aimed.z)
	return _first_free_cell_above(reg, climb_from)


func _active_stack_entry() -> ScenePlacementEntry:
	var svc := _host_service()
	if svc != null:
		var active := svc.get_active_entry()
		if active != null:
			return active
	if session != null:
		return session.selected_entry
	return null


## First cell above [param p_cell] with no column mount record. Stacking a
## column climbs the whole stack, so a third crate lands on the second
## instead of inside it.
func _first_free_cell_above(p_registry: PlacementWorldRegistry, p_cell: Vector3i) -> Vector3i:
	var target_y := p_cell.y + 1
	var guard := 0
	while guard < 64 and p_registry != null:
		if not p_registry.has_mount_at_3d(Vector3i(p_cell.x, target_y, p_cell.z)):
			break
		target_y += 1
		guard += 1
	return Vector3i(p_cell.x, target_y, p_cell.z)


func _get_target_grid() -> GridMap:
	if _targeting_state != null and _targeting_state.target_map_3d != null:
		return _targeting_state.target_map_3d
	return grid

## Resolves the default camera from the viewport when none was injected.
func _resolve_default_camera() -> Camera3D:
	if camera != null:
		return camera
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return null
	return viewport.get_camera_3d()

## Resolves the cursor screen position from the injected source or the viewport mouse.
func _get_cursor_screen_position() -> Vector2:
	return _cursor_screen_resolver.get_screen_position(get_viewport(), cursor_source)


## The screen point this positioner aims from: the injected [member cursor_source]
## when one is set (tests, and games with a non-pointer cursor), else the
## viewport pointer. Public so the gestures that live above the positioner —
## the demolish box anchors and grows on this point — read the same cursor the
## aiming does instead of re-reading the OS pointer behind it.
func get_cursor_screen_position() -> Vector2:
	return _get_cursor_screen_position()

## Ray-casts a mouse-motion event to a cell and moves the positioner there.
func _handle_mouse_motion_event(p_motion: InputEventMouseMotion) -> void:
	if _raycaster == null or _raycaster.camera == null:
		return
	# Terrain intent can change from the palette without a click/refresh.
	# Without this sync the motion ray kept the previous ground-extent bound
	# and missed bare plane, clearing the indicator on an otherwise valid
	# terrain target.
	_sync_raycaster_terrain_intent()
	# Smooth cursor tracking publishes on every motion, ahead of and
	# independent of the grid-cell path: an off-grid or far-away aim must
	# still move the ghost instead of freezing it at the last cell hit.
	_publish_smooth_tracking(p_motion.position)
	# Use the raycaster's occluded pick so hovering a tall object resolves its
	# own column instead of the ground cell behind it (parallax).
	_sync_cursor_collision_mask()
	var volumes := _object_volumes_3d()
	var owners := _object_volume_owners_3d()
	var cell: Vector3i = _raycaster.ray_from_screen_to_cell_occluded(
		p_motion.position, volumes, _pick_entry_nudge(), owners)
	# Stacking entries target the cell above an accepted provider, not the
	# provider's own cell. (Issue #1724.) Click uses the same resolver.
	cell = _resolve_column_stack_cell(cell, owners)
	if cell == MISS:
		# Grid miss clears the GRID contract (pick ray + cell), but must
		# not discard a valid off-grid Smooth tracking point.
		if _targeting_state != null and _raycaster != null:
			_targeting_state.pick_ray_origin_3d = _raycaster.last_ray_origin
			_targeting_state.pick_ray_dir_3d = _raycaster.last_ray_dir
			_targeting_state.has_live_pick_ray_3d = false
		if MISS != _last_emitted_cell:
			_last_emitted_cell = MISS
			cell_changed.emit(MISS)
		return
	var _surface_ok2 := _surface_height_for_cell(cell) != ObjectPlacementGeometry3D.NO_GROUND
	if _surface_ok2:
		cell = _apply_cell_stickiness(cell, _last_ground_point)
	var grid_ref: GridMap = _get_target_grid()
	if grid_ref == null:
		return
	# Update the world position before cell_changed listeners run so smooth
	# placement and the grid preview consume the same pointer hit.
	if _targeting_state != null and _raycaster != null:
		_targeting_state.pick_ray_origin_3d = _raycaster.last_ray_origin
		_targeting_state.pick_ray_dir_3d = _raycaster.last_ray_dir
		_targeting_state.has_live_pick_ray_3d = true
	PlacementPositioning3DUtils.move_to_tile_center(self, cell, grid_ref)
	# Every motion publishes (socket mounts vary within a cell); the
	# deduped cell_changed below covers transitions only.
	cursor_moved.emit(cell)
	if cell != _last_emitted_cell:
		_last_emitted_cell = cell
		cell_changed.emit(cell)
		if _debug_settings != null and _debug_settings.is_grid_positioner_logging_enabled(
				PlacementDebugSettings.GridPositionerLogMode.MOUSE_INPUT):
			PlacementLogger.verbose("[GridPositioner3D] pick %s" % str(get_pick_observability()))

## Publishes the cursor's smooth ground tracking point for [param
## p_screen_pos]. Runs on every motion regardless of the grid-cell outcome,
## so off-grid and far-away aims keep the smooth ghost under the cursor.
## True-sky rays (no ground crossing) leave the last point untouched.
func _publish_smooth_tracking(p_screen_pos: Vector2) -> void:
	if _raycaster == null:
		return
	var tracked: Vector3 = _raycaster.ray_ground_tracking_point(p_screen_pos)
	_last_ground_point = tracked
	if _targeting_state == null or tracked == Vector3.INF:
		return
	_targeting_state.smooth_world_position_3d = tracked
	_targeting_state.has_live_smooth_position_3d = true


## Keeps the previously reported cell until the cursor is past the boundary
## shared with that cell by the stick margin. Only that shared boundary is
## checked, so a point near a different edge or corner cannot hold the old
## cell (the failure mode of a nearest-boundary dead band, which made iso
## diagonal motion strobe). One-cell jumps are damped; a teleport is accepted.
func _apply_cell_stickiness(p_candidate: Vector3i, p_ground_point: Vector3) -> Vector3i:
	# Flat terrain hover must name the same cell as an immediate click.
	if _raycaster.ground_extent_bypass and not _raycaster.surface_height_source.is_valid():
		return p_candidate
	if cell_stick_fraction <= 0.0 or _last_emitted_cell == MISS:
		return p_candidate
	if p_candidate == _last_emitted_cell:
		return p_candidate
	# A height-only change is a real surface change, not a boundary flip.
	if p_candidate.x == _last_emitted_cell.x and p_candidate.z == _last_emitted_cell.z:
		return p_candidate
	var delta := p_candidate - _last_emitted_cell
	if maxi(absi(delta.x), absi(delta.z)) > 1:
		return p_candidate
	var grid_ref: GridMap = _get_target_grid()
	if grid_ref == null or p_ground_point == Vector3.INF:
		return p_candidate
	var local := grid_ref.to_local(p_ground_point)
	var center := grid_ref.map_to_local(_last_emitted_cell)
	var half := grid_ref.cell_size * 0.5
	var margin := cell_stick_fraction * minf(grid_ref.cell_size.x, grid_ref.cell_size.z)
	if delta.x > 0 and local.x < center.x + half.x + margin:
		return _last_emitted_cell
	if delta.x < 0 and local.x > center.x - half.x - margin:
		return _last_emitted_cell
	if delta.z > 0 and local.z < center.z + half.z + margin:
		return _last_emitted_cell
	if delta.z < 0 and local.z > center.z - half.z - margin:
		return _last_emitted_cell
	return p_candidate


## Void hover: publishes the off-grid ray with the live flag cleared
## (mirroring the click branch) and emits cell_changed(MISS) on transition,
## so ghosts, quads, target tint, and informer clear instead of freezing at
## the last hovered cell. Deduped like any other cell.
func _emit_miss() -> void:
	if _targeting_state != null and _raycaster != null:
		_targeting_state.pick_ray_origin_3d = _raycaster.last_ray_origin
		_targeting_state.pick_ray_dir_3d = _raycaster.last_ray_dir
		_targeting_state.has_live_pick_ray_3d = false
	if _targeting_state != null:
		_targeting_state.has_live_smooth_position_3d = false
	if MISS != _last_emitted_cell:
		_last_emitted_cell = MISS
		cell_changed.emit(MISS)


## Live placed-object occupancy boxes for occluded picking. Empty when no
## host/registry is wired (pure ground-plane math, the legacy contract).
func _object_volumes_3d() -> Array[AABB]:
	if _placement_wants_plain_ground() or _move_drag_wants_plain_ground():
		return []
	var host := GridPlacementHost.find_host_from(self)
	if host == null:
		return []
	var registry := host.get_placement_world_registry_3d()
	if registry == null:
		return []
	return registry.get_pick_volumes_3d()


## Owner mount cell per [_object_volumes_3d] entry (same order): core hits
## resolve the owner's column instead of the entry-side neighbor. Empty
## when the host or registry is missing, and in plain-ground CELL placement
## (the raycaster keeps legacy mapping in both cases).
func _object_volume_owners_3d() -> Array[Vector3i]:
	if _placement_wants_plain_ground() or _move_drag_wants_plain_ground():
		return []
	var host := GridPlacementHost.find_host_from(self)
	if host == null:
		return []
	var registry := host.get_placement_world_registry_3d()
	if registry == null:
		return []
	return registry.get_pick_volume_owners_3d()


## True when CELL placement or terrain painting is active. Both address
## ground columns, so placed-object volumes (rocks, crates, dressing) must
## not occlude the pick: the cursor ray resolves the ground cell plainly
## instead of the occluder's mount cell. Terrain selection clears the
## object service's active entry, so the service-entry check alone left
## terrain painting exposed to object-volume occlusion.
## Object-targeting modes (INFO/MOVE/DEMOLISH) and socket entries (EDGE,
## FACE, CORNER, TOP) keep the occluded pick.
func _placement_wants_plain_ground() -> bool:
	if _mode_state == null \
		or not PlacementEnums.is_placement_mode(_mode_state.current):
		return false
	var host := GridPlacementHost.find_host_from(self)
	if host == null:
		return false
	var active_session: PlacementSession = session if session != null else host.get_session()
	if active_session != null and host.is_painting_terrain_for_session(active_session):
		return true
	var service := host.get_object_placement_service_3d()
	if service == null:
		return false
	var entry := service.get_active_entry()
	if entry == null:
		return false
	var profile := entry.snap_profile_3d
	if profile == null:
		return true
	# A piece that needs a provider UNDERNEIGHT it resolves placed providers
	# through the occluded pick, so the cursor targets the cell above them
	# (issue #1724). That is decided by require_column_support, not by
	# occupy_columns: a layer that shares its cell with the piece below it
	# (a floor, a room on a foundation) also has occupy_columns = false, and
	# a floor aimed at open ground has to resolve the GROUND, not the nearest
	# object. require_column_support is the field that says "there is a
	# provider under this piece".
	if profile.require_column_support:
		return false
	return profile.snap_mode == PlacementSnapProfile3D.SnapMode.CELL


## True during an in-flight 3D move-drag: MOVE mode with a grabbed target.
## The drop addresses a ground column, so placed-object volumes must not
## occlude the pick: the cursor ray pierces them to the ground instead of
## snapping onto the occluder's mount cell. Grab acquisition (nothing
## grabbed yet) keeps the occluded pick, as do INFO/DEMOLISH and
## PLACE with socket entries. Derived live from manipulation state,
## so no lifecycle site can leak it on.
func _move_drag_wants_plain_ground() -> bool:
	if _mode_state == null or _mode_state.current != PlacementEnums.Mode.MOVE:
		return false
	if _manipulation_state == null:
		return false
	var active := _manipulation_state.active_manipulatable
	return active != null and is_instance_valid(active)


## Applies [member cursor_collision_mask] to the raycaster for an occluded pick,
## except under the plain-ground policies (CELL placement, in-flight move
## drags). Those picks must reach the ground column past placed objects, and
## a solid body on the mask (a wall, or the move source still in physics)
## would stop the ray short exactly like the volumes they already drop.
func _sync_cursor_collision_mask() -> void:
	if _raycaster == null:
		return
	var plain := _placement_wants_plain_ground() or _move_drag_wants_plain_ground()
	# Terrain painting wants no object volumes or blocking solids, but a
	# tall terrain column's SIDE must still resolve that column (then stack
	# above it). The ground-plane side rule is for object/CELL picks only.
	var terrain_painting := session != null and not session.selected_terrain_name.is_empty()
	_raycaster.plain_ground = plain and not terrain_painting
	if plain:
		_raycaster.cursor_collision_mask = 0
	else:
		_raycaster.cursor_collision_mask = cursor_collision_mask


## Entry nudge matching the volume source: registry pick boxes carry
## PICK_MARGIN_3D growth, so the nudge reaches past it (plus the legacy
## 1cm); the raycaster shrinks hits by the nudge to map the object's own
## column at any ray angle. Harmless when volumes are empty.
func _pick_entry_nudge() -> float:
	return PlacementWorldRegistry.PICK_MARGIN_3D + 0.01


## Wires the cursor march to the live placement support surface when the
## chain is available. Retried on input: the projection service binds after
## the positioner configures, so a setup-time attempt alone would stick to
## the legacy plane. Setups without a service stay unwired (legacy plane).
func _try_wire_surface_height_source() -> void:
	if _raycaster == null or _raycaster.surface_height_source.is_valid():
		return
	if _get_target_grid() == null or _surface_settings() == null:
		return
	_raycaster.surface_height_source = _surface_height_for_cell


## Surface height for the cursor march: the live placement support surface
## for the column, so the cursor and commits agree on "the ground".
## [constant ObjectPlacementGeometry3D.NO_GROUND] when the chain
## (host/service/settings/grid) breaks or the column has no ground; the march
## skips those columns and falls back to the seed plane when none has a height.
func _surface_height_for_cell(p_cell: Vector3i) -> float:
	return ObjectPlacementGeometry3D.resolve_surface_height(
		p_cell, _get_target_grid(), _surface_settings())


## Placement settings of the live 3D service, or null when the host or
## service is not bound yet.
func _surface_settings() -> ObjectPlacementSettings3D:
	var host := GridPlacementHost.find_host_from(self)
	if host == null:
		return null
	var service := host.get_object_placement_service_3d()
	if service == null:
		return null
	return service.get_settings()


func _log_state_flow(p_message: String) -> void:
	if _debug_settings != null and _debug_settings.is_grid_positioner_logging_enabled(
			PlacementDebugSettings.GridPositionerLogMode.STATE_FLOW):
		PlacementLogger.verbose("%s %s" % [LOG_PREFIX, p_message])

#endregion


## Syncs terrain targeting before each ray. Non-stacking terrain paints the
## ground editing plane, so foreground blocks cannot steal empty cells behind
## them. Stacking terrain and object modes keep the support-surface march.
func _sync_raycaster_terrain_intent() -> void:
	if _raycaster == null:
		return
	var active := session
	if active == null:
		var host := GridPlacementHost.find_host_from(self)
		active = host.get_session() if host != null else null
	_raycaster.ground_extent_bypass = active != null \
		and not active.selected_terrain_name.is_empty() \
		and _mode_state != null and PlacementEnums.is_placement_mode(_mode_state.current)
	if _raycaster.ground_extent_bypass and (active.selected_terrain_entry == null \
			or not active.selected_terrain_entry.stacks_on_occupied_cells):
		_raycaster.surface_height_source = Callable()
	else:
		_try_wire_surface_height_source()
