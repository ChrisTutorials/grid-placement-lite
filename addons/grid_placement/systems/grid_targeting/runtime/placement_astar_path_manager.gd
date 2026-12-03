## Manage configuration and path queries for AStarGrid2D instances used by grid targeting.
class_name PlacementAStarPathManager
extends RefCounted

var _grid: AStarGrid2D = AStarGrid2D.new()
var _settings: GridTargetingSettings

## Optionally configure dependencies during construction.
## [param settings] Targeting settings to apply immediately.
func _init(settings: GridTargetingSettings) -> void:
	_settings = settings

## Return the managed AStarGrid2D instance.
## [return] The active AStarGrid2D.
func get_grid() -> AStarGrid2D:
	return _grid

## Replace the managed AStarGrid2D instance.
## [param grid] Grid to adopt; when null, a new AStarGrid2D is allocated.
func set_grid(grid: AStarGrid2D) -> bool:
	var new_grid := grid if grid != null else AStarGrid2D.new()
	if _grid == new_grid:
		return false
	_grid = new_grid
	return true

## Configure the manager using targeting settings and optional logger.
## [param settings] Targeting settings that drive grid configuration.
func configure(settings: GridTargetingSettings) -> void:
	_settings = settings
	_apply_settings()

## Apply the current settings to the managed grid, updating key heuristics and region.
func _apply_settings() -> void:
	if _grid == null or _settings == null:
		return
	_grid.diagonal_mode = _settings.diagonal_mode
	_grid.default_compute_heuristic = _settings.default_compute_heuristic
	_grid.default_estimate_heuristic = _settings.default_estimate_heuristic
	_grid.cell_shape = _settings.cell_shape
	_update_region_from_settings()
	_grid.update()

## Update the grid region using the targeting settings region_size.
func _update_region_from_settings() -> void:
	if _grid == null or _settings == null:
		return
	var size: Vector2i = _settings.region_size
	_grid.region = Rect2(0, 0, float(size.x), float(size.y))
