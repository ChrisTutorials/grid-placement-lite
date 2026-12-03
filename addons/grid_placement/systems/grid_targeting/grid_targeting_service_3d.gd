## Scene-free 3D grid targeting service. 3D mirror of
## [GridTargetingService] (6.0.0-S, AStar-less for Wave B1).
##
## 6.0.0-3D-Surface (Wave B1.2): handles tile<->world coordinate
## mapping, closest-valid-tile resolution, and targeting readiness
## validation for [GridMap]. AStarGrid3D integration is a
## follow-up (the 2D service's AStar integration is a
## 2026-06-13 hardening pass; the 3D path-manager mirror can
## land in Wave B1.5 or as a separate sub-task).
##
## Differences from the 2D service:
## - [Vector2i] / [Vector2] → [Vector3i] / [Vector3]
## - [TileMapLayer] → [GridMap]
## - [AStarGrid2D] / [PlacementAStarPathManager] deferred to
##   a follow-up (3D path manager mirror not in Wave B1 scope)
## - [GridTargetingSettings] is reused as-is (the boolean
##   toggles are dimension-agnostic; the 2D-specific AStar
##   fields are simply not consulted in the 3D service)
##
## Signal emission + input handling stay on the hosting Node
## (the positioner). The service is pure logic over injectable
## state, parallel to the 2D service's contract.
class_name GridTargetingService3D
# 6.0.0-211: satisfies the group's register_targeting(TargetingServiceContract)
# surface; PlacementServiceGroup dispatches configure_for_3d on this adapter.
extends TargetingServiceContract

#region Injected Dependencies

var _targeting_state: GridTargetingState
var _targeting_settings: GridTargetingSettings
var _mode_state: ModeState

#endregion


func supported_dimensions() -> int:
	return Dimensions.DIMENSIONS_3D


## Injects all required dependencies. Call once before use.
## [param p_targeting_state] The [GridTargetingState] (the data
## carrier; its [member GridTargetingState.target_map] is the
## active [GridMap]).
## [param p_targeting_settings] The [GridTargetingSettings]
## (booleans + AStar settings; the AStar settings are
## ignored in Wave B1).
## [param p_mode_state] The [ModeState] (for runtime validation).
func configure_for_3d(
	p_targeting_state: GridTargetingState,
	p_targeting_settings: GridTargetingSettings,
	p_mode_state: ModeState,
) -> void:
	_targeting_state = p_targeting_state
	_targeting_settings = p_targeting_settings
	_mode_state = p_mode_state


#region Public API

## Move the positioner to the closest valid tile from
## [param p_target_tile]. When
## [member GridTargetingSettings.limit_to_adjacent] is on,
## the result is constrained by [param p_source]'s position and
## [member GridTargetingSettings.max_tile_distance].
##
## AStar-based pathfinding is deferred to the 3D path-manager
## mirror (Wave B1.5 / follow-up). For Wave B1, the closest-tile
## resolution is a simple bounds snap.
## [return] [code]OK[/code] on success, [code]ERR_UNCONFIGURED[/code]
## Returns the tile coordinate at [param p_global_position] on
## [param p_grid]. The 3D analog of the 2D service's
## [method GridTargetingService.get_tile_from_global_position].
## [param p_grid] The [GridMap] to use for the conversion. May be
## different from the active target map (e.g., for off-grid
## queries).
static func get_tile_from_global_position(p_global_position: Vector3, p_grid: GridMap) -> Vector3i:
	return PlacementPositioning3DUtils.get_tile_from_global_position(p_global_position, p_grid)


## Returns true when the targeting subsystem passes all runtime
## checks. Logs any issues via the configured logger.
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
		var state_issues := _targeting_state.get_runtime_issues(true)
		issues.append_array(state_issues)
		if state_issues.size() > 0:
			issues.append("GridTargetingState is not yet valid. Check above warnings for more information.")

	return issues


## Returns runtime validation issues (dependencies).
func get_runtime_issues() -> Array[String]:
	return _get_runtime_issues()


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

	# AStarGrid3D check: deferred to Wave B1.5 / 3D path-manager
	# mirror. For Wave B1, the service runs without AStar
	# (closest-tile resolution is bounds-snap + max-distance
	# heuristic).

	return issues


#endregion
