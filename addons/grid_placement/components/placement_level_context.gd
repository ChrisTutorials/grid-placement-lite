## Tells Grid Placement which maps and parent node a level uses.
##
## Add one to each level scene and assign the tile map to target and the node
## that placed objects go under. A level uses exactly one surface:
## [member target_map] for a 2D [TileMapLayer] level or [member target_map_3d]
## for a 3D [GridMap] level.
class_name PlacementLevelContext
extends PlacementSystemsComponent

## Stable scene-tree group marking the configured parent that owns placed objects.
## Collision validation uses this scope to distinguish placed-object bodies from
## unrelated world actors and TileMapLayer collision bodies.
const PLACED_PARENT_GROUP: StringName = &"grid_placement_placed_parent"

@export_group("2D Surface")
## The TileMapLayer the cursor targets and objects are placed on.
@export var target_map : TileMapLayer

## Every TileMapLayer in the level that placement should know about.[br][br]
## Optional for single-layer levels: when empty, [member target_map] is the
## only map. Add each layer once you paint terrain features (fences, walls)
## onto their own layers.
@export var maps : Array[TileMapLayer]

@export_group("3D Surface")
## The GridMap the cursor targets and objects are placed on. Assign exactly one
## surface: [member target_map] for 2D levels or this for 3D levels, matching
## [member GridPlacementSettings.dimensions].
@export var target_map_3d : GridMap

@export_group("Placed Objects")
## The node placed objects are added under. A Node2D for a 2D level, a Node3D
## for a 3D level.
@export var objects_parent: Node

var _targeting_state : GridTargetingState
var _building_state : PlacementState

## Applies this level's surface and placed-object parent to [param p_container].
func resolve_placement_dependencies(p_container : PlacementSession) -> void:
	_targeting_state = p_container.get_states().targeting
	_building_state = p_container.get_building_state()

	var issues : Array[String] = get_runtime_issues()
	for issue in issues:
		PlacementLogger.warn(issue)

	_warn_on_dimension_mismatch(p_container)

	apply_to(_targeting_state, _building_state)

## True when this context drives a 3D [GridMap] surface.
## Assigning [member target_map_3d] selects the 3D path; otherwise the context
## stays on the 2D TileMapLayer path, so existing 2D levels are unaffected.
func is_3d() -> bool:
	return target_map_3d != null

## Applies this level's surface to [param p_targeting] and its placed-object
## parent to [param p_building]. When the 2D [member maps] list is empty,
## [member target_map] is used as the only map.
func apply_to(p_targeting: GridTargetingState, p_building : PlacementState) -> void:
	if is_3d():
		p_targeting.target_map_3d = target_map_3d
	else:
		# Single-layer convenience: an empty maps list falls back to target_map
		# so one TileMapLayer level does not need the same layer assigned twice.
		var effective_maps: Array[TileMapLayer] = maps
		if effective_maps.is_empty() and target_map != null:
			effective_maps = [target_map] as Array[TileMapLayer]
		if target_map == null or effective_maps.is_empty() or objects_parent == null:
			PlacementLogger.warn("PlacementLevelContext is not fully configured.")

		p_targeting.target_map = target_map
		p_targeting.maps = effective_maps

	var previous_parent: Node = p_building.placed_parent
	if previous_parent != null and previous_parent != objects_parent:
		previous_parent.remove_from_group(PLACED_PARENT_GROUP)
	p_building.placed_parent = objects_parent
	if objects_parent != null:
		objects_parent.add_to_group(PLACED_PARENT_GROUP)

## Warns when the authored surface does not match the session's configured
## dimension. Services are composed from the bundle, so a mismatch would place
## against a surface the runtime is not validating.
func _warn_on_dimension_mismatch(p_container : PlacementSession) -> void:
	var settings : GridPlacementSettings = p_container.settings
	if settings == null and p_container.grid_placement_bundle != null:
		settings = p_container.grid_placement_bundle.settings
	if settings == null:
		return
	var settings_3d: bool = settings.dimensions == Dimensions.DIMENSIONS_3D
	if settings_3d == is_3d():
		return
	PlacementLogger.warn(
		"PlacementLevelContext: %s surface assigned but GridPlacementSettings.dimensions is %s."
		% ["3D GridMap" if is_3d() else "2D TileMapLayer", "3D" if settings_3d else "2D"])

## Returns editor-setup issues for this level context.
func get_editor_issues() -> Array[String]:
	var issues : Array[String] = []

	if target_map == null and target_map_3d == null:
		issues.append("No target map set for PlacementLevelContext")

	if target_map != null and target_map_3d != null:
		issues.append("PlacementLevelContext has both target_map and target_map_3d assigned; assign exactly one")

	if objects_parent == null:
		issues.append("No objects parent set for PlacementLevelContext")

	# 2D-only legacy check: a 3D context has no maps list to fill in.
	if target_map_3d == null and maps.size() == 0 and target_map == null:
		issues.append("No maps set for PlacementLevelContext")

	return issues

## Returns the same wiring issues used by [method get_editor_issues].
func get_runtime_issues() -> Array[String]:
	return get_editor_issues()
