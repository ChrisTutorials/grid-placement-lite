## Logging and debug-drawing options for Grid Placement.
##
## Feature-specific logging, such as [member grid_positioner_log_mode], only
## prints when [member level] is VERBOSE or higher.
class_name PlacementDebugSettings
extends PlacementResource

## How much the plugin logs.
enum LogLevel {
	NONE = 0,    # No logging emitted from the plugin. Not recommended because this will hide real problems.
	ERROR = 1,   # Log only error conditions that require attention
	WARNING = 2, # Log recoverable issues and unexpected states. Recommended level for games in production.
	INFO = 3,    # High-level state transitions and important lifecycle events
	DEBUG = 4,   # Developer-focused debugging information (objects, params)
	VERBOSE = 5, # Very detailed, multi-line diagnostic output
	TRACE = 6    # Extremely fine-grained tracing useful for step-by-step flow analysis
}

## Emitted when [member level] changes.
signal debug_level_changed(new_level: int)
## Emitted when [member grid_positioner_log_mode] changes.
signal grid_positioner_log_mode_changed(new_mode: int)

@export_group("Shared - Logging")
# Backing field so the setter can emit debug_level_changed.
var _level_internal: LogLevel = LogLevel.WARNING
## How much the plugin logs. WARNING is the recommended level for a shipped
## game. NONE hides real problems and is not recommended.
@export var level: LogLevel = LogLevel.WARNING:
	get:
		return _level_internal
	set(value):
		if _level_internal == value:
			return
		_level_internal = value
		debug_level_changed.emit(_level_internal)

## How much detail placement telemetry records, from SUMMARY (least) to
## TRACE (most). Separate from [member level], which controls log output.
@export_enum("SUMMARY", "DECISION", "SPATIAL", "TRACE") var telemetry_detail: int = 0

@export_group("Shared - Grid Positioner Logging")
## Which part of [GridPositioner2D] or [GridPositioner3D] to log. One mode at a time.
enum GridPositionerLogMode {
	NONE = 0,          # Disable grid positioner diagnostics
	VISIBILITY = 1,    # Visibility decisions, visual state, end-of-frame summaries
	MOUSE_INPUT = 2,   # Mouse input gating, projection, and screen/tile context
	POSITIONING = 3,   # Tile movement, recenter decisions, and related positioning helpers
	STATE_FLOW = 4     # Lifecycle events: dependency resolution, input toggles, mode changes, physics tick, deprecated APIs
}

var _grid_positioner_log_mode_internal: GridPositionerLogMode = GridPositionerLogMode.NONE

## Which part of [GridPositioner2D] or [GridPositioner3D] to log. Needs [member level] at VERBOSE
## or higher to print.
@export var grid_positioner_log_mode: GridPositionerLogMode = GridPositionerLogMode.NONE:
	get:
		return _grid_positioner_log_mode_internal
	set(value):
		if _grid_positioner_log_mode_internal == value:
			return
		_grid_positioner_log_mode_internal = value
		grid_positioner_log_mode_changed.emit(_grid_positioner_log_mode_internal)

## Shared category and severity gate for positioner and related diagnostics.
func is_grid_positioner_logging_enabled(p_mode: GridPositionerLogMode) -> bool:
	return p_mode != GridPositionerLogMode.NONE and grid_positioner_log_mode == p_mode \
		and level >= LogLevel.VERBOSE

func _init(p_default_level := LogLevel.WARNING, p_default_positioner_mode := GridPositionerLogMode.NONE) -> void:
	level = p_default_level
	grid_positioner_log_mode = p_default_positioner_mode

@export_group("2D - Indicators")
## Draws debug overlays (collision points and lines) on [RuleCheckIndicator2D]s.
@export var draw_rule_check_indicator_debug: bool = false

## Smallest radius, in pixels, of the debug collision points.
@export var indicator_collision_point_min_radius: float = 2.0

## Collision point radius as a fraction of the tile size.
@export var indicator_collision_point_scale: float = 0.15

## Smallest width, in pixels, of the debug connection lines.
@export var indicator_connection_line_min_width: float = 1.0

## Connection line width as a fraction of the tile size.
@export var indicator_connection_line_scale: float = 0.05

## Color of the debug collision points.
@export var indicator_collision_point_color: Color = Color.RED

## Color of the debug connection lines.
@export var indicator_connection_line_color: Color = Color.ORANGE

## Outline color drawn around the debug collision points.
@export var indicator_outline_color: Color = Color.WHITE

## Change the LogLevel to the passed value. Emits the [code]debug_level_changed[/code] signal if the level changes.
func set_debug_level(value: LogLevel) -> void:
	# Convenience setter that ensures the property setter is used
	level = value
