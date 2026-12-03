## Scene-free grid targeting service.
## Makes AStar/grid positioning logic directly
## unit-testable without a scene tree.
##
## Handles: tile-to-world coordinate mapping, closest-valid-tile resolution,
## AStarGrid2D configuration, and targeting readiness validation.
##
## Signal emission (astar_grid_changed) and input handling stay on the
## hosting Node — the service is pure logic over injectable state.
##
## Usage:
##   var service := GridTargetingService.new()
##   service.configure_for_2d(targeting_state, targeting_settings, mode_state,
##                            path_manager)
class_name GridTargetingService
# 6.0.0-211: satisfies the group's register_targeting(TargetingServiceContract)
# surface; PlacementServiceGroup dispatches configure_for_2d on this adapter.
extends TargetingServiceContract

#region Injected Dependencies

var _targeting_state: GridTargetingState
var _targeting_settings: GridTargetingSettings
var _mode_state: ModeState
var _path_manager: PlacementAStarPathManager

#endregion


func supported_dimensions() -> int:
	return Dimensions.DIMENSIONS_2D


## Injects all required dependencies. Call once before use.
func configure_for_2d(
	p_targeting_state: GridTargetingState,
	p_targeting_settings: GridTargetingSettings,
	p_mode_state: ModeState,
	p_path_manager: PlacementAStarPathManager,
) -> void:
	_targeting_state = p_targeting_state
	_targeting_settings = p_targeting_settings
	_mode_state = p_mode_state
	_path_manager = p_path_manager


#region Public API

## Returns the tile coordinate at [param p_global_position] on [param p_map].
func get_tile_from_global_position(p_global_position: Vector2, p_map: Node2D) -> Vector2i:
	var map_position := p_map.to_local(p_global_position)
	return p_map.local_to_map(map_position)


## Updates the AStarGrid2D according to targeting settings.
func update_astar_grid(p_astar: AStarGrid2D) -> void:
	if _targeting_settings == null:
		PlacementLogger.warn("GridTargetingSettings is null. Unable to configure AStarGrid2D.")
		return

	if _path_manager == null:
		_path_manager = PlacementAStarPathManager.new(_targeting_settings)

	if p_astar != null:
		_path_manager.set_grid(p_astar)

	_path_manager.configure(_targeting_settings)


## Returns true when the targeting subsystem passes all runtime checks.
func validate_ready() -> bool:
	var issues := get_targeting_issues()
	for issue in issues:
		PlacementLogger.warn(issue)
	return issues.is_empty()


## Collects all issues that would prevent targeting from functioning.
## Aggregates runtime dependency checks plus state-level issues.
func get_targeting_issues() -> Array[String]:
	var issues: Array[String] = _get_runtime_issues()

	if _targeting_state:
		var state_issues := _targeting_state.get_runtime_issues()
		issues.append_array(state_issues)
		if state_issues.size() > 0:
			issues.append("GridTargetingState is not yet valid. Check above warnings for more information.")

	return issues


## Returns runtime validation issues (dependencies, AStar grid health).
func get_runtime_issues() -> Array[String]:
	return _get_runtime_issues()


## Accessor for the underlying path manager.
func get_path_manager() -> PlacementAStarPathManager:
	return _path_manager


#endregion


#region Private Helpers

func _get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	if not _targeting_state:
		issues.append("GridTargetingState is not set")

	if not _targeting_settings:
		issues.append("GridTargetingSettings is not set")
	else:
		var editor_issues: Array[String] = _targeting_settings.get_editor_issues()
		if not editor_issues.is_empty():
			issues.append_array(editor_issues)
			issues.append("GridTargetingSettings are not valid yet")

	if not _mode_state:
		issues.append("ModeState is not set")

	var active_grid: AStarGrid2D = null
	if _path_manager != null:
		active_grid = _path_manager.get_grid()

	if not is_instance_valid(active_grid):
		issues.append("AStarGrid2D must be set for system to run. Has GridTargetingState.target_map been set yet?")
	else:
		if active_grid.region.size.x == 0 or active_grid.region.size.y == 0:
			issues.append("AStarGrid2D region size is unusable " + str(active_grid.region.size))
		if _targeting_settings and active_grid.default_compute_heuristic != _targeting_settings.default_compute_heuristic:
			issues.append("AStarGrid2D heuristic mismatch with settings")

	return issues


#endregion
