## Struct defining all action names for the Grid Building plugin.
class_name PlacementActionNames
extends RefCounted

## Mode action names
var off: StringName
var info: StringName
var build: StringName
var move: StringName
var demolish: StringName

## Building action names
var confirm: StringName
var pipette: StringName
var rotate_right: StringName
var rotate_left: StringName
var flip_horizontal: StringName
var flip_vertical: StringName

## Movement action names
var up: StringName
var down: StringName
var left: StringName
var right: StringName
var center: StringName

## Creates a new PlacementActionNames instance with default values.
static func create_default() -> PlacementActionNames:
	var action_names: PlacementActionNames = PlacementActionNames.new()
	action_names.off = PlacementActions.OFF_MODE
	action_names.info = PlacementActions.INFO_MODE
	action_names.build = PlacementActions.BUILD_MODE
	action_names.move = PlacementActions.MOVING_MODE
	action_names.demolish = PlacementActions.DEMOLISH_MODE
	action_names.confirm = PlacementActions.CONFIRM
	action_names.pipette = PlacementActions.PIPETTE
	action_names.rotate_right = PlacementActions.ROTATE_RIGHT
	action_names.rotate_left = PlacementActions.ROTATE_LEFT
	action_names.flip_horizontal = PlacementActions.FLIP_HORIZONTAL
	action_names.flip_vertical = PlacementActions.FLIP_VERTICAL
	action_names.up = PlacementActions.POSITIONER_UP
	action_names.down = PlacementActions.POSITIONER_DOWN
	action_names.left = PlacementActions.POSITIONER_LEFT
	action_names.right = PlacementActions.POSITIONER_RIGHT
	action_names.center = PlacementActions.POSITIONER_CENTER
	return action_names

## Creates a PlacementActionNames instance from an object exposing the PlacementActions fields.
static func from_gb_actions(actions: Object) -> PlacementActionNames:
	var action_names: PlacementActionNames = PlacementActionNames.new()
	action_names.off = actions.off_mode
	action_names.info = actions.info_mode
	action_names.build = actions.build_mode
	action_names.move = actions.moving_mode
	action_names.demolish = actions.demolish_mode
	action_names.confirm = actions.confirm_build
	action_names.pipette = actions.pipette
	action_names.rotate_right = actions.rotate_right
	action_names.rotate_left = actions.rotate_left
	action_names.flip_horizontal = actions.flip_horizontal
	action_names.flip_vertical = actions.flip_vertical
	action_names.up = actions.positioner_up
	action_names.down = actions.positioner_down
	action_names.left = actions.positioner_left
	action_names.right = actions.positioner_right
	action_names.center = actions.positioner_center
	return action_names

## Returns all action names as an array.
func get_all_names() -> Array[StringName]:
	return [
		off, info, build, move, demolish,
		confirm, pipette, rotate_right, rotate_left, flip_horizontal, flip_vertical,
		up, down, left, right, center
	]
