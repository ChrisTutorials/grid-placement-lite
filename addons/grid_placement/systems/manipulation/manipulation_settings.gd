## Settings for moving, rotating, flipping, and demolishing placed objects,
## and the messages shown for each action.
class_name ManipulationSettings
extends PlacementResource

@export_group("Shared - Manipulation")
## Degrees an object turns with each rotate left or right.
@export_range(0.0, 360.0, 0.01) var rotate_increment_degrees = 90.0:
	set(value):
		if not is_finite(float(value)):
			PlacementLogger.error("ManipulationSettings: non-finite rotate_increment_degrees %s rejected; keeping %s." % [str(value), str(rotate_increment_degrees)])
			return
		rotate_increment_degrees = value

## Whether demolish mode can remove objects. Each object also needs a
## [Manipulatable] that allows demolishing.
@export var enable_demolish: bool = true

## When on, players can drag a box in demolish mode to remove every object
## inside it on release. A click without dragging removes one object, and the
## [member PlacementActions.off_mode] action cancels the box. When off, objects
## are removed as soon as they are clicked.
@export var demolish_drag_box_enabled := true

## Whether objects can be rotated, both while moving and while previewing a
## build. Each object also needs [member ManipulatableSettings.rotatable].
@export var enable_rotate = true:
	set(value):
		enable_rotate = value

## Whether objects can be flipped horizontally, both while moving and while
## previewing a build.
@export var enable_flip_horizontal = true:
	set(value):
		enable_flip_horizontal = value

## Whether objects can be flipped vertically, both while moving and while
## previewing a build.
@export var enable_flip_vertical = true:
	set(value):
		enable_flip_vertical = value

## When on, an object's rotation, flip, and scale are reset when a move
## starts. Useful for objects that turn during play, such as [RigidBody2D]s,
## so they are placed the way the scene was built.
@export var reset_transform_on_manipulation = false

## When on, [member disabled_physics_layer] is turned off on the object while
## it is being moved.
@export var disable_layer_in_manipulation = false

## Physics layer turned off on the object while it is moved. Use a layer
## that only placement checks use, not one that affects gameplay physics.
## Alternatively, pause the game when a move starts.
@export_range(1, 32, 1) var disabled_physics_layer: int = 1

## Text added to the name of the copy shown while an object is moved.
@export var move_suffix: String = ""

#region Action Messages

@export_group("Messages - Demolish")
## Shown when an object is demolished. In these messages, [code]%s[/code] is
## replaced with the object's name.
@export var demolish_success := "%s was demolished successfully."
## Message when target cannot be demolished
@export var failed_not_demolishable := "%s can't be demolished: it's not marked as demolishable."
## Message when demolish target was already deleted
@export var demolish_already_deleted := "Target of demolish_data %s was already deleted."
## Shown when your game cancels a demolish by calling [code]data.veto()[/code]
## from [signal ManipulationState.pre_demolish].
@export var demolish_canceled := "Demolish of %s was canceled."

@export_group("Messages - Move")
## Message when move action starts
@export var move_started := "Moving %s"
## Message displayed when move succeeds
@export var move_success := "%s moved to new location successfully."
## Message when move fails to start
@export var failed_to_start_move := "%s was unable to start move successfully."
## Message when there is no move target
@export var no_move_target := "There is no target to move."
## Message when placement at target location is invalid
@export var failed_placement_invalid := "Cannot place %s here."

@export_group("Messages - Rotate")
## Message when target cannot be rotated
@export var target_not_rotatable := "%s cannot be rotated."
## Message when a rotate succeeds
@export var rotate_success := "%s rotated successfully."

@export_group("Messages - Flip")
## Message when target cannot be flipped horizontally
@export var target_not_flippable_horizontally := "%s target cannot be flipped horizontally."
## Message when target cannot be flipped vertically
@export var target_not_flippable_vertically := "%s target cannot be flipped vertically."
## Message when a horizontal flip succeeds
@export var flip_horizontal_success := "%s flipped horizontally successfully."
## Message when a vertical flip succeeds
@export var flip_vertical_success := "%s flipped vertically successfully."

@export_group("Messages - General Failures")
## Message when manipulation data is invalid
@export var invalid_data := "%s is not valid. Cannot move object"
## Message when manipulation state validation fails
@export var failed_manipulation_state_invalid := "Manipulation state failed to validate. Check warnings for possible missing properties."
## Message when object is not manipulatable
@export var failed_object_not_manipulatable := "%s is not manipulatable."
## Message when object is not movable
@export var failed_object_not_movable := "%s is not movable"
## Message when an object cannot be moved or rotated because other pieces
## are attached to it, such as paintings or roof pieces.
@export var failed_object_has_dependents := "%s has attached items; remove them first."
## Message when root node is not assigned
@export var failed_root_not_assigned := "%s's root has not been assigned"
## Message when root is not a Node2D
@export var failed_root_not_node2D := "%s's root is not a Node2D"
## Message when there is no target object
@export var failed_no_target_object := "There is no target object."
## Message when target is not manipulatable
@export var target_not_manipulatable := "Target is not manipulatable."
## Message for unsupported node types
@export var unsupported_node_type := "Unsupported node type %s"

#endregion

func get_editor_issues() -> Array[String]:
	var issues : Array[String] = []

	# Validate all messages are non-empty
	if demolish_success.is_empty():
		issues.append("ManipulationSettings: Demolish success message is empty.")
	if failed_not_demolishable.is_empty():
		issues.append("ManipulationSettings: Failed not demolishable message is empty.")
	if demolish_already_deleted.is_empty():
		issues.append("ManipulationSettings: Demolish already deleted message is empty.")
	if demolish_canceled.is_empty():
		issues.append("ManipulationSettings: Demolish canceled message is empty.")
	if move_started.is_empty():
		issues.append("ManipulationSettings: Move started message is empty.")
	if move_success.is_empty():
		issues.append("ManipulationSettings: Move success message is empty.")
	if failed_to_start_move.is_empty():
		issues.append("ManipulationSettings: Failed to start move message is empty.")
	if no_move_target.is_empty():
		issues.append("ManipulationSettings: No move target message is empty.")
	if failed_placement_invalid.is_empty():
		issues.append("ManipulationSettings: Failed placement invalid message is empty.")
	if target_not_rotatable.is_empty():
		issues.append("ManipulationSettings: Target not rotatable message is empty.")
	if target_not_flippable_horizontally.is_empty():
		issues.append("ManipulationSettings: Target not flippable horizontally message is empty.")
	if target_not_flippable_vertically.is_empty():
		issues.append("ManipulationSettings: Target not flippable vertically message is empty.")
	if invalid_data.is_empty():
		issues.append("ManipulationSettings: Invalid data message is empty.")
	if failed_manipulation_state_invalid.is_empty():
		issues.append("ManipulationSettings: Failed manipulation state invalid message is empty.")
	if failed_object_not_manipulatable.is_empty():
		issues.append("ManipulationSettings: Failed object not manipulatable message is empty.")
	if failed_object_not_movable.is_empty():
		issues.append("ManipulationSettings: Failed object not movable message is empty.")
	if failed_root_not_assigned.is_empty():
		issues.append("ManipulationSettings: Failed root not assigned message is empty.")
	if failed_root_not_node2D.is_empty():
		issues.append("ManipulationSettings: Failed root not Node2D message is empty.")
	if failed_no_target_object.is_empty():
		issues.append("ManipulationSettings: Failed no target object message is empty.")
	if target_not_manipulatable.is_empty():
		issues.append("ManipulationSettings: Target not manipulatable message is empty.")
	if unsupported_node_type.is_empty():
		issues.append("ManipulationSettings: Unsupported node type message is empty.")

	return issues

