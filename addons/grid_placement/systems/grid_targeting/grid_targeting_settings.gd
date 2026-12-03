## Settings for the placement cursor: how it moves, where it may go, and
## the pathing grid used to limit its range.
class_name GridTargetingSettings
extends PlacementResource

@export_group("Shared - Targeting")
## When on, the cursor stays within [member max_tile_distance] tiles of the
## player character (the [PlacementOwner]'s root). For mouse movement in 2D,
## [member restrict_to_map_area] must also be on.
@export var limit_to_adjacent = false

## How many tiles from the player character the cursor may go, when
## [member limit_to_adjacent] is on.
@export_range(0, 20, 1, "or_greater") var max_tile_distance: int = 3

## When on, the cursor can only move onto cells that have a tile on the
## target map. When off, it moves freely and snaps to the grid.
@export var restrict_to_map_area = false

@export_group("2D - GridPositioner2D")
## Whether the 2D cursor follows the mouse.
@export var enable_mouse_input: bool = true

## Whether the 2D cursor can be moved with the keyboard. Needs the cursor
## actions in [PlacementActions] to exist in the Input Map.
@export var enable_keyboard_input: bool = false

## When on, the 2D cursor keeps following input while placement is off.
## Useful for level editors or debug tools. When off (default), the cursor
## stops moving until a mode such as build or move is entered.
@export var remain_active_in_off_mode: bool = false

## Where the [member PlacementActions.positioner_center] action moves the
## cursor: the center of the screen or the mouse position.
@export var manual_recenter_mode: PlacementEnums.CenteringMode = PlacementEnums.CenteringMode.CENTER_ON_SCREEN

## Where the cursor goes when it becomes active:
## - NONE: stays where it is.
## - LAST_SHOWN: where it was last shown, else the mouse or screen center.
## - VIEW_CENTER: the center of the screen.
## - MOUSE_CURSOR: the mouse position, else the screen center.
enum RecenterOnEnablePolicy {NONE, LAST_SHOWN, VIEW_CENTER, MOUSE_CURSOR}
## Where the 2D cursor goes when it becomes active. See
## [enum RecenterOnEnablePolicy].
@export var position_on_enable_policy: RecenterOnEnablePolicy = RecenterOnEnablePolicy.MOUSE_CURSOR

## When on, the 2D cursor hides while the mouse is over UI that handles it,
## such as a button. Only applies when [member enable_mouse_input] is on.
@export var hide_on_handled: bool = true


@export_group("2D - AStarGrid2D")
## Size, in cells, of the pathing grid used by [member limit_to_adjacent].
@export var region_size = Vector2i(50, 50):
	set(value):
		if region_size == value:
			return

		region_size = value
		notify_property_list_changed()

## Cell shape of the pathing grid. Match your TileSet.
@export var cell_shape = AStarGrid2D.CellShape.CELL_SHAPE_SQUARE:
	set(value):
		if cell_shape == value:
			return

		cell_shape = value
		notify_property_list_changed()

## Whether pathing can move diagonally.
@export var diagonal_mode = AStarGrid2D.DiagonalMode.DIAGONAL_MODE_ALWAYS:
	set(value):
		if diagonal_mode == value:
			return

		diagonal_mode = value
		notify_property_list_changed()

## How the pathing grid measures the cost between cells.
@export var default_compute_heuristic = AStarGrid2D.HEURISTIC_EUCLIDEAN:
	set(value):
		if default_compute_heuristic == value:
			return

		default_compute_heuristic = value
		notify_property_list_changed()

## How the pathing grid estimates the remaining distance to the target.
@export var default_estimate_heuristic = AStarGrid2D.HEURISTIC_EUCLIDEAN:
	set(value):
		if default_estimate_heuristic == value:
			return

		default_estimate_heuristic = value
		notify_property_list_changed()

func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	if max_tile_distance < 0:
		issues.append("Max tile distance must be a positive value on %s" % self)

	return issues

