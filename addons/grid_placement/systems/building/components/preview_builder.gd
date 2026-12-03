## Creates and tracks 2D object previews. Use [method from_container] to build
## it from a [PlacementSession], or construct it with placement settings and states.
class_name PreviewBuilder
extends RefCounted

var _preview_factory: PreviewFactory
var _current_preview: Node2D = null
var _building_state : PlacementState
var _targeting_state : GridTargetingState
var _building_settings: PlacementSettings


## Creates a builder from explicit placement settings, targeting state, and
## building state.
func _init(p_building_settings: PlacementSettings, p_targeting_state: GridTargetingState, p_building_state : PlacementState) -> void:
	_building_settings = p_building_settings
	_targeting_state = p_targeting_state
	_building_state = p_building_state
	_preview_factory = PreviewFactory.new(_building_settings)


## Creates a builder from the session's resolved settings and states.
## Returns null when [param container] is null.
static func from_container(container: PlacementSession) -> PreviewBuilder:
	if container == null:
		PlacementLogger.error("PreviewBuilder.from_container: null session; cannot wire dependencies.")
		return null
	var p_building_settings: PlacementSettings = container.get_settings().building
	var targeting_state: GridTargetingState = container.get_targeting_state()
	var building_state: PlacementState = container.get_states().building
	var builder: PreviewBuilder = PreviewBuilder.new(p_building_settings, targeting_state, building_state)
	return builder

## Rebinds settings and states from [param container]. Returns false when the
## session is null.
func resolve_placement_dependencies(container: PlacementSession) -> bool:
	if container == null:
		PlacementLogger.warn("PreviewBuilder: null session; dependencies unresolved.")
		return false
	_building_settings = container.get_settings().building
	_targeting_state = container.get_targeting_state()
	_building_state = container.get_states().building
	_preview_factory = PreviewFactory.new(_building_settings)
	return true

## Returns issues for missing targeting, building, or preview-factory references.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	if not _targeting_state:
		issues.append("GridTargetingState is not set")

	if not _building_state:
		issues.append("PlacementState is not set")


	if not _preview_factory:
		issues.append("PreviewFactory is not set")

	return issues

## Creates the selected entry's preview, or returns null if targeting or the
## scene entry is not ready to create one.
func create_preview(p_entry: ScenePlacementEntry) -> Node2D:
	clear_preview()
	if _targeting_state == null:
		PlacementLogger.warn("create_preview: no targeting state wired; preview skipped")
		return null
	# Resolve the most up-to-date positioner from the single source of truth.
	var positioner : Node2D = _targeting_state.positioner
	if positioner == null:
		# No targeting environment is wired (bare harness, unready scene): a
		# preview has no parent to live under. Skip creation cleanly instead of
		# crashing the factory — callers treat a null preview as "no preview".
		PlacementLogger.warn("create_preview: no positioner wired; preview skipped")
		return null
	_current_preview = _preview_factory.instance_preview(
		p_entry,
		positioner,
		_resolve_tile_size(),
		resolve_anchor_mode(p_entry))

	# instance_preview returns null for scene_entries without a usable scene
	# (bare entries in signal-isolation tests, broken resources). A null
	# preview is a valid "no preview" state, not a crash: log and bail out.
	if not _current_preview:
		PlacementLogger.error( "Failed to instance preview for scene_entry: %s" % p_entry)
		return null

	# Update runtime states to point to the newly created preview
	if _building_state != null:
		_building_state.preview = _current_preview
	if _targeting_state != null:
		_targeting_state.target = _current_preview
		# CRITICAL: Add preview to collision exclusions to prevent self-collision detection
		# The preview object should not detect collisions with itself when indicators are checking placement validity
		if not _targeting_state.collision_exclusions.has(_current_preview):
			_targeting_state.collision_exclusions.append(_current_preview)
		PlacementLogger.trace("[PreviewBuilder] Added preview to collision_exclusions: %s" % _current_preview.name)

	return _current_preview

## Returns the current preview, or null when none is active.
func get_preview() -> Node2D:
	return _current_preview if _current_preview != null else null

## Resolves the targeted map's cell size for the per-entry cell anchor via the
## targeting state this builder owns. Vector2i.ZERO means nothing is resolvable
## (bare harness); the factory then keeps the historical cell-center seat.
func _resolve_tile_size() -> Vector2i:
	if _targeting_state != null and _targeting_state.target_map != null \
			and _targeting_state.target_map.tile_set != null:
		return _targeting_state.target_map.tile_set.tile_size
	return Vector2i.ZERO

## Resolves an entry's effective 2D cell anchor: an explicit entry mode wins;
## INHERIT (the entry default) falls back to the building settings'
## game-wide [member PlacementSettings.default_cell_anchor_mode], and to
## CELL_CENTER when no settings are available (bare harness).
func resolve_anchor_mode(p_entry: ScenePlacementEntry) -> ScenePlacementEntry.CellAnchorMode:
	return PlacementSettings.resolve_cell_anchor(p_entry, _building_settings)

## Frees the active preview node.
func clear_preview() -> void:
	if is_instance_valid(_current_preview):
		# Remove from collision exclusions before clearing
		if _targeting_state != null:
			var idx := _targeting_state.collision_exclusions.find(_current_preview)
			if idx >= 0:
				_targeting_state.collision_exclusions.remove_at(idx)
			PlacementLogger.trace("[PreviewBuilder] Removed preview from collision_exclusions: %s" % _current_preview.name)

		# Store references before clearing
		var parent := _current_preview.get_parent()

		# Remove from parent safely
		if parent and is_instance_valid(parent):
			parent.remove_child(_current_preview)

		_current_preview.free()
	_current_preview = null

	if _targeting_state != null and _building_state != null and _targeting_state.target == _building_state.preview:
		_targeting_state.target = null
	if _building_state != null:
		_building_state.preview = null

func align_to_grid(collision_shape_global_position : Vector2) -> void:
	if _building_state == null or _building_state.preview == null:
		return
	var tile_size := _resolve_tile_size()
	if tile_size.x <= 0 or tile_size.y <= 0:
		PlacementLogger.warn("align_to_grid: no tile size resolvable; alignment skipped")
		return
	var preview_offset := Vector2(
		int(collision_shape_global_position.x) % tile_size.x,
		int(collision_shape_global_position.y) % tile_size.y
	)
	_building_state.preview.global_position += preview_offset


## Optional: Check if a preview is currently being shown.
func has_active_preview() -> bool:
	return is_instance_valid(_current_preview)
