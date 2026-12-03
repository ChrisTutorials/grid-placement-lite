## Names of the Input Map actions Grid Placement listens to.
##
## Each value must match an action in Project Settings > Input Map. Change a
## value to use your own action names.
class_name PlacementActions
extends PlacementResource

# Constants for default action names (Single Source of Truth)
const OFF_MODE := &"off_mode"
const INFO_MODE := &"info_mode"
const BUILD_MODE := &"build_mode"
const MOVING_MODE := &"moving_mode"
const DEMOLISH_MODE := &"demolish_mode"
const CONFIRM := &"confirm"
const PIPETTE := &"pipette"
const ROTATE_RIGHT := &"rotate_right"
const ROTATE_LEFT := &"rotate_left"
const FLIP_HORIZONTAL := &"flip_horizontal"
const FLIP_VERTICAL := &"flip_vertical"
const POSITIONER_UP := &"positioner_up"
const POSITIONER_DOWN := &"positioner_down"
const POSITIONER_LEFT := &"positioner_left"
const POSITIONER_RIGHT := &"positioner_right"
const POSITIONER_CENTER := &"positioner_center"

@export_group("Mode")
## Turns placement off and cancels the current action.
@export var off_mode: StringName = OFF_MODE

## Enters info mode.
@export var info_mode : StringName = INFO_MODE

## Enters build mode.
@export var build_mode : StringName = BUILD_MODE

## Enters move mode.
@export var moving_mode : StringName = MOVING_MODE

## Enters demolish mode.
@export var demolish_mode : StringName = DEMOLISH_MODE

@export_group("Placement")
## Places the object or confirms the current action.
@export var confirm_build : StringName = CONFIRM

## Picks the hovered placed object and selects it in the catalog
## (eyedropper).
@export var pipette : StringName = PIPETTE

@export_group("Manipulation")
## Rotates the object right.
@export var rotate_right: StringName = ROTATE_RIGHT:
	set(value):
		rotate_right = value
		property_list_changed.emit()

## Rotates the object left.
@export var rotate_left: StringName = ROTATE_LEFT:
	set(value):
		rotate_left = value
		property_list_changed.emit()

## Flips the object horizontally.
@export var flip_horizontal: StringName = FLIP_HORIZONTAL :
	set(value):
		flip_horizontal = value
		property_list_changed.emit()

## Flips the object vertically.
@export var flip_vertical: StringName = FLIP_VERTICAL :
	set(value):
		flip_vertical = value
		property_list_changed.emit()

@export_group("Movement")
## Moves the cursor up one tile. Needs
## [member GridTargetingSettings.enable_keyboard_input].
@export var positioner_up: StringName = POSITIONER_UP :
	set(value):
		positioner_up = value
		property_list_changed.emit()

## Moves the cursor down one tile.
@export var positioner_down: StringName = POSITIONER_DOWN :
	set(value):
		positioner_down = value
		property_list_changed.emit()

## Moves the cursor left one tile.
@export var positioner_left: StringName = POSITIONER_LEFT :
	set(value):
		positioner_left = value
		property_list_changed.emit()

## Moves the cursor right one tile.
@export var positioner_right: StringName = POSITIONER_RIGHT :
	set(value):
		positioner_right = value
		property_list_changed.emit()

## Recenters the cursor. Where it goes is set by
## [member GridTargetingSettings.manual_recenter_mode].
@export var positioner_center: StringName = POSITIONER_CENTER :
	set(value):
		positioner_center = value
		property_list_changed.emit()

## Make sure each action is set in the input map.
## Delegates to [DefaultInputActionsHelper] so runtime and editor validation
## always cover the same action set.
func get_editor_issues() -> Array[String]:
	return DefaultInputActionsHelper.get_editor_issues(PlacementActionNames.from_gb_actions(self))
