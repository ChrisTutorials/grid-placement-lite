## Which actions are allowed on a [Manipulatable] object, and the extra rules
## a move must pass. One resource can be shared by many objects.
class_name ManipulatableSettings
extends PlacementResource

@export_group("Move Rules")
## Extra rules a move must pass. They are checked together with the base
## rules in [member GridPlacementSettings.placement_rules] unless
## [member ignore_base_rules] is on.
@export var move_rules : Array[TileCheckRule] = []

## When on, moves skip the base rules and check only [member move_rules].
## Useful for objects with fully custom move checks, such as flying units
## that ignore terrain.
@export var ignore_base_rules : bool = false

@export_group("Transform")
## Whether this object can be rotated.
@export var rotatable : bool = false

## When on, rotating does not turn the node. [signal ManipulationParent.rotated]
## is still emitted with the new angle, so objects that swap sprites per
## direction can handle the art themselves.
@export var disable_rotation_transform: bool = false

## Whether this object can be flipped horizontally.
@export var flip_horizontal : bool = false

## Whether this object can be flipped vertically.
@export var flip_vertical : bool = false

## Whether this object can be moved.
@export var movable = true

## Whether this object can be demolished.
@export var demolishable = true

## Returns an array of issues found during editor validation
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	for i in range(move_rules.size()):
		if move_rules[i] == null:
			issues.append("Move rule at index %d is null" % i)

	return issues
