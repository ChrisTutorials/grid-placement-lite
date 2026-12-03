## State for targeting objects within the Grid Building System.
class_name GridTargetingState
extends PlacementResource

## Read-only collision projection of earlier seats in one object batch.
## ObjectPlacementService owns its scoped population and retirement.
class ProjectedBodyShape:
	var shape: Shape2D
	var transform: Transform2D
	var collision_layer: int
	var world_bounds: Rect2

	func _init(p_shape: Shape2D, p_transform: Transform2D, p_layer: int) -> void:
		shape = p_shape
		transform = p_transform
		collision_layer = p_layer
		world_bounds = p_transform * p_shape.get_rect()

var projected_body_shapes: Array[ProjectedBodyShape] = []
# Derived broadphase of the scoped projection array, never placement truth.
# Array population/restoration remains ObjectPlacementService-owned.
const PROJECTION_BUCKET_SIZE := 64.0
const PROJECTION_MAX_BUCKETS := 256
var _projection_buckets: Dictionary[Vector2i, Array] = {}
var _projection_wide: Array[ProjectedBodyShape] = []
var _projection_indexed: int = 0
var _projection_last: ProjectedBodyShape


## Nearby projected shapes for exact collision validation. The scoped array
## only appends during a batch; restoring a snapshot rebuilds this index.
func projected_shapes_near(p_bounds: Rect2) -> Array[ProjectedBodyShape]:
	if projected_body_shapes.size() < _projection_indexed or (_projection_indexed > 0
		and projected_body_shapes[_projection_indexed - 1] != _projection_last):
		_projection_buckets.clear()
		_projection_wide.clear()
		_projection_indexed = 0
	for i in range(_projection_indexed, projected_body_shapes.size()):
		var projected := projected_body_shapes[i]
		var bucket_rect := _projection_bucket_rect(projected.world_bounds)
		# Infinite planes have only editor draw bounds; never cull them.
		# ponytail: oversized shapes scan linearly; index them separately if
		# batches actually contain many shapes spanning >256 buckets.
		if projected.shape is WorldBoundaryShape2D or (bucket_rect.size.x > PROJECTION_MAX_BUCKETS or bucket_rect.size.y > PROJECTION_MAX_BUCKETS
			or bucket_rect.get_area() > PROJECTION_MAX_BUCKETS):
			_projection_wide.append(projected)
		else:
			for x in range(bucket_rect.position.x, bucket_rect.end.x):
				for y in range(bucket_rect.position.y, bucket_rect.end.y):
					var key := Vector2i(x, y)
					if not _projection_buckets.has(key):
						_projection_buckets[key] = []
					_projection_buckets[key].append(projected)
	_projection_indexed = projected_body_shapes.size()
	_projection_last = projected_body_shapes.back() if _projection_indexed > 0 else null
	var nearby: Array[ProjectedBodyShape] = []
	nearby.assign(_projection_wide)
	var query := _projection_bucket_rect(p_bounds)
	if query.size.x > PROJECTION_MAX_BUCKETS or query.size.y > PROJECTION_MAX_BUCKETS \
		or query.get_area() > PROJECTION_MAX_BUCKETS:
		return projected_body_shapes
	var seen: Dictionary[ProjectedBodyShape, bool] = {}
	for x in range(query.position.x, query.end.x):
		for y in range(query.position.y, query.end.y):
			for projected: ProjectedBodyShape in _projection_buckets.get(Vector2i(x, y), []):
				if not seen.has(projected):
					seen[projected] = true
					nearby.append(projected)
	return nearby


static func _projection_bucket_rect(p_bounds: Rect2) -> Rect2i:
	var first := Vector2i((p_bounds.position / PROJECTION_BUCKET_SIZE).floor())
	var last := Vector2i((p_bounds.end / PROJECTION_BUCKET_SIZE).floor())
	return Rect2i(first, last - first + Vector2i.ONE)

#region Signals
## Typically target is set by a TargetingShapeCast2D or similar casting node at runtime.
signal target_changed(new : Node2D, old : Node2D)

## 3D mirror of [signal target_changed]: the host sets [member target_3d]
## from positioner-cell resolution since 3D scene_entries carry no physics.
signal target_changed_3d(new : Node3D, old : Node3D)

## Emitted when the positioner node changes.
signal positioner_changed(positioner : Node2D)

## Emitted when the main target TileMapLayer changes.
signal target_map_changed(target_map : TileMapLayer)

## Emitted when the known-maps list changes (maps usable without collision checks).
signal maps_changed(maps : Array[TileMapLayer])

#region Properties
## Owner context serving as the origin for this targeting state.
var _owner_context : PlacementOwnerProvider

func _init(p_owner_context : PlacementOwnerProvider) -> void:
	_owner_context = p_owner_context

## True when all runtime requirements are met.
func is_ready() -> bool:
	return get_runtime_issues(_uses_3d_runtime_checks()).is_empty()

## Targeted node.
var target : Node2D :
	set(value):
		if target == value:
			return

		var old : Node2D = target
		# Disconnect signal from old target (if any) before switching
		_disconnect_target_signal()
		target = value

		# Auto-clear exclusions on target change, except during manual targeting
		# (move/build) or when the new target belongs to an excluded object tree.
		var should_clear := not is_manual_targeting_active and not _is_same_context_update(value)
		if should_clear:
			clear_collision_exclusions()

		# Clear the target when it exits the tree.
		if is_instance_valid(target):
			if not target.tree_exiting.is_connected(_on_target_tree_exiting):
				target.tree_exiting.connect(_on_target_tree_exiting)
			_target_signal_connected = true

		if not is_instance_valid(old):
			old = null # Ensure freed references are not emitted

		target_changed.emit(target, old)

## 3D mirror of [member target]. See [method set_manual_target_3d].
var target_3d : Node3D :
	set(value):
		if target_3d == value:
			return

		var old : Node3D = target_3d
		_disconnect_target_3d_signal()
		target_3d = value

		var should_clear := not is_manual_targeting_active and not _is_same_context_update(value)
		if should_clear:
			clear_collision_exclusions()

		if is_instance_valid(target_3d):
			if not target_3d.tree_exiting.is_connected(_on_target_3d_tree_exiting):
				target_3d.tree_exiting.connect(_on_target_3d_tree_exiting)
			_target_3d_signal_connected = true

		if not is_instance_valid(old):
			old = null

		target_changed_3d.emit(target_3d, old)

## Parent node that positions grid building objects in the world.
var positioner : Node2D :
	set(value):
		if positioner == value:
			return

		positioner = value
		positioner_changed.emit(positioner)

## Main map used for grid distances, usually where characters stand.
var target_map : TileMapLayer :
	set(value):
		if target_map == value:
			return

		target_map = value
		# Single-layer convenience: with no explicit maps list, the target map
		# stands in as the only known map; multi-layer setups assign [member maps].
		if value != null and maps.is_empty():
			var fallback: Array[TileMapLayer] = [value]
			maps = fallback
		target_map_changed.emit(target_map)

# 6.0.0-3D-Surface (Wave B1.5): parallel 3D fields; the host picks the active
# set by dimensions flag.

## 3D mirror of [member target_map], typed [GridMap] so the 3D service needs
## no casts; 2D users never touch it.
var target_map_3d : GridMap :
	set(value):
		if target_map_3d == value:
			return
		target_map_3d = value

## 3D mirror of [member positioner], kept separate so 2D positioners (cast to
## Node2D) keep their type.
var positioner_3d : Node3D :
	set(value):
		if positioner_3d == value:
			return
		positioner_3d = value

## Optional world/physics facts provider so preview, validation, and reports
## share one truth source without depending on a physics backend.
var world_facts_provider_2d: PlacementWorldFactsProvider2D

## All maps known to the targeting state. Optional for single-layer levels:
## empty falls back to [member target_map]. List every gameplay-relevant layer
## once the level uses more than one; cosmetic maps can be excluded.
var maps : Array[TileMapLayer]:
	set(value):
		maps = value
		maps_changed.emit(maps)

## Tile size property that delegates to the target map's tile set
var tile_size: Vector2i :
	get:
		return get_tile_size()
	set(value):
		set_tile_size(value)

## Nodes excluded from indicator collision validation, primarily the original
## object during a manipulation move. Auto-cleared when the target changes;
## set at the start of the move and left to auto-clear when it ends.
var collision_exclusions: Array[Node] = []

## Manual targeting mode: automatic targeting systems will not overwrite the
## target and collision exclusions persist across updates. Used during BUILD
## (preview) and MOVE (manipulation copy); set via set_manual_target(), cleared
## via clear_manual_target().
var is_manual_targeting_active: bool = false

## Exact world position for SMOOTH placement mode, updated by the positioner or
## an external caller; grid mode ignores it.
var smooth_world_position: Vector2 = Vector2.ZERO

## True once the positioner wrote a real pointer position, distinguishing "no
## data yet" from a legitimate origin placement so the host does not flash a
## preview at (0,0).
var has_live_smooth_position: bool = false

## 3D exact world position for SMOOTH placement mode; grid mode ignores it.
var smooth_world_position_3d: Vector3 = Vector3.ZERO

## True once the 3D positioner has written a real pointer position.
var has_live_smooth_position_3d: bool = false

## World-space pointer ray of the latest 3D hover, mirrored from the spike
## by the positioner. Hover identity resolves the record this ray hit.
var pick_ray_origin_3d: Vector3 = Vector3.INF
var pick_ray_dir_3d: Vector3 = Vector3.DOWN

## True once the 3D positioner wrote a real pointer ray. Keyboard nav and
## session rebinds clear it, so click-time acquisition never answers from a
## ray that predates the positioner cell.
var has_live_pick_ray_3d: bool = false

## Viewport-local screen point the latest 2D mouse motion aimed from. The 2D
## path aims with a shape cast at the pointer, so this screen point is the
## input record: read it instead of the engine's own mouse position, which
## injected or synthetic input never updates.
var pick_screen_2d: Vector2 = Vector2.INF

## True once the 2D positioner aimed from a delivered pointer. The tile that
## pointer produced travels with it, so a seat moved by a key, a recenter or a
## script is not explained by a pointer that no longer aims it.
var has_live_pick_screen_2d: bool = false
var pick_cell_2d: Vector2i = Vector2i.ZERO

## True when the latest 3D click raycast missed the grid (sky/void click).
## Set by the positioner's click branch alongside the ray publish; consumed
## (read + cleared) by click-time acquisition so a sky click finds no
## target instead of acting on the stale hover cell. Defaults false so
## headless/tests without clicks keep the legacy behavior.
var last_click_missed_3d: bool = false

## Clears the collision exclusion list. Auto-called on target change when
## manipulation is inactive; call manually to end manipulation.
func clear_collision_exclusions() -> void:
	collision_exclusions.clear()

## Locks the target against automatic updates (BUILD locks the preview, MOVE the
## manipulation copy).
## [param p_target] The node to lock, or null to clear manual targeting.
func set_manual_target(p_target: Node2D) -> void:
	if p_target == null:
		is_manual_targeting_active = false
	else:
		is_manual_targeting_active = true
	target = p_target

## 3D mirror of [method set_manual_target].
func set_manual_target_3d(p_target: Node3D) -> void:
	if p_target == null:
		is_manual_targeting_active = false
	else:
		is_manual_targeting_active = true
	target_3d = p_target

## Clears manual targeting mode so automatic targeting resumes; does NOT clear
## the target node itself.
func clear_manual_target() -> void:
	is_manual_targeting_active = false

#endregion

#region Methods
## Sets the target map and maps array; an empty [param p_maps] falls back to
## [param p_target_map] alone.
func set_map_objects(p_target_map: TileMapLayer, p_maps: Array[TileMapLayer]) -> void:
	target_map = p_target_map
	if p_maps.is_empty() and p_target_map != null:
		var fallback: Array[TileMapLayer] = [p_target_map]
		maps = fallback
	else:
		maps = p_maps


## Tileset of the target map.
func get_target_map_tile_set() -> TileSet:
	if target_map == null:
		return null
	if target_map.tile_set == null:
		return null
	return target_map.tile_set

## Gets the tile size from the target map's tile set
func get_tile_size() -> Vector2i:
	var tile_set := get_target_map_tile_set()
	if tile_set == null:
		return Vector2i(16, 16)  # Default fallback
	return tile_set.tile_size

## Sets the tile size on the target map's tile set
func set_tile_size(size: Vector2i) -> void:
	var tile_set := get_target_map_tile_set()
	if tile_set != null:
		tile_set.tile_size = size
	else:
		PlacementLogger.error("GridTargetingState: Cannot set tile_size - no target_map or tile_set available")

## Validates runtime readiness and logs any issues.
func validate_runtime(logger: PlacementLogger = null) -> bool:
	var issues := get_runtime_issues()
	for issue in issues:
		PlacementLogger.warn(issue)
	return issues.is_empty()

func get_owner() -> Node:
	# 6.3: the session's placer root is the actor; the legacy node is only an
	# adapter for it, so a scene without one still answers with the player.
	return _owner_context.get_effective_owner() if _owner_context else null

func get_owner_root() -> Node:
	return _owner_context.get_owner_root() if _owner_context else null

## Returns an array of issues found during editor validation
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	if _owner_context == null:
		issues.append("GridTargetingState owner context is not set")

	return issues

## Checks minimum setup dependencies after properties are set.
## [param p_is_3d] Validates the 3D fields instead of the 2D ones.
func get_runtime_issues(p_is_3d: bool = false) -> Array[String]:
	var issues : Array[String] = []
	issues.append_array(get_editor_issues())
	if p_is_3d or _uses_3d_runtime_checks():
		issues.append_array(_validate_3d_runtime_checks())
	else:
		issues.append_array(_validate_2d_runtime_checks())
	return issues

## 6.0.0-212: 2D runtime checks (target_map + positioner + maps list), split
## from the 3D path.
func _validate_2d_runtime_checks() -> Array[String]:
	var issues: Array[String] = []
	if target_map == null:
		issues.append("Property [target_map] is NULL")
	if target_map != null and positioner == null:
		issues.append("Property [positioner] is NULL")

	# Single-layer levels may leave maps empty: target_map acts as the only
	# known map (see the target_map setter and set_map_objects fallback).
	if maps.is_empty() and target_map == null:
		issues.append("[maps] is empty.")
	return issues

## 6.0.0-212: 3D runtime checks (target_map_3d + positioner_3d), split from the
## 2D path.
func _validate_3d_runtime_checks() -> Array[String]:
	var issues: Array[String] = []
	if target_map_3d == null:
		issues.append("Property [target_map_3d] is NULL")
	if target_map_3d != null and not is_instance_valid(positioner_3d):
		issues.append("Property [positioner_3d] is NULL")
	return issues

func _uses_3d_runtime_checks() -> bool:
	if target_map != null or is_instance_valid(positioner):
		return false
	return target_map_3d != null or is_instance_valid(positioner_3d)

#endregion

#region Internal target lifecycle management
var _target_signal_connected : bool = false
var _target_3d_signal_connected : bool = false

## Disconnects the target's tree_exiting signal (if connected).
func _disconnect_target_signal() -> void:
	if not _target_signal_connected:
		return
	if is_instance_valid(target) and target.tree_exiting.is_connected(_on_target_tree_exiting):
		target.tree_exiting.disconnect(_on_target_tree_exiting)
	_target_signal_connected = false

## Clears the target when it exits the scene tree.
func _on_target_tree_exiting() -> void:
	if target != null:
		# Setting to null invokes the setter, which handles disconnect (idempotent).
		target = null

## Disconnects the 3D target's tree_exiting signal (if connected).
func _disconnect_target_3d_signal() -> void:
	if not _target_3d_signal_connected:
		return
	if is_instance_valid(target_3d) and target_3d.tree_exiting.is_connected(_on_target_3d_tree_exiting):
		target_3d.tree_exiting.disconnect(_on_target_3d_tree_exiting)
	_target_3d_signal_connected = false

## Clears the 3D target when it exits the scene tree.
func _on_target_3d_tree_exiting() -> void:
	if target_3d != null:
		target_3d = null

## True when [param new_target] is a descendant of an excluded node, detecting
## when TargetingShapeCast2D reports a different node of the same object.
func _is_same_context_update(new_target: Node) -> bool:
	if new_target == null or collision_exclusions.is_empty():
		return false

	for exclusion in collision_exclusions:
		if not is_instance_valid(exclusion):
			continue

		var current: Node = new_target
		while current != null:
			if current == exclusion:
				return true  # new_target is part of excluded object tree
			current = current.get_parent()

	return false

#endregion
