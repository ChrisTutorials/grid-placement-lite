class_name ManipulationData
extends RefCounted
## Holds the data for manipulating a Manipulatable object in the game scene
## Abstract class. Inherit to a [ActionName]Data script

## Emitted when the status of the action is set to a new value
signal status_changed(status: PlacementEnums.Status)

## The character or object currently using the system to do manipulations
var manipulator: Node

## The manipulatable node that was selected as the basis for this manipulation
var source: Manipulatable

## The manipulatable component of the object to be manipulated.
## In many cases this may be a copy of the object used
## to determine the final manipulation before applying it to the original.
var target: Manipulatable

## The general message sent as part of the manipulation data
## for whether the manipulation fails or succeeds
var message: String

## True after any listener calls [method veto] from a pre-commit signal —
## [signal ManipulationState.pre_move] or [signal ManipulationState.pre_demolish].
## The owning service checks this flag after the signal fires and skips the
## world change when set. Game-owned authority uses this to reject a
## consequence without touching plugin session state.
var vetoed: bool = false

## Opaque consumer correlation (for example a game-owned entity id) carried
## verbatim onto the host dispatch's lifecycle result. Correlation is never
## used as plugin identity, and the plugin never interprets its contents.
var correlation_context: Dictionary = {}

## The results of rule check validation on the manipulation.
##
## Should be provided for manipulations that had to evaluate rules
## and have generated results
var results: ValidationResults

## The manipulation that is / was attempting to be done
var action: PlacementEnums.Action

## Status of the action
var status: PlacementEnums.Status = PlacementEnums.Status.CREATED:
	set(value):
		if status == value:
			return

		status = value
		status_changed.emit(status)


func _init(
	p_manipulator: Node, p_source: Manipulatable, p_target: Manipulatable, p_action: PlacementEnums.Action
):
	manipulator = p_manipulator
	source = p_source
	target = p_target
	action = p_action


## Cancels the pending world change for this manipulation. After this call the
## owning service skips the commit and transitions to
## [enum PlacementEnums.Status.CANCELED]. Safe to call from any pre_move /
## pre_demolish listener; idempotent within a single attempt.
func veto() -> void:
	vetoed = true


## Calls queue free on objects of the manipulation.
## Immediately removes the target root from the scene tree before queue_free
## to prevent stale collision shapes from interfering with new indicators.
## queue_free is deferred until end of frame, so without remove_child the
## old copy would remain active in the physics space until then.
func cleanup_manipulation_objects() -> void:
	if target == null:
		return

	var root := target.root
	if root != null and is_instance_valid(root):
		if root.is_inside_tree() and root.get_parent() != null:
			root.get_parent().remove_child(root)
		root.queue_free()
		target.root = null

	if is_instance_valid(target):
		target.queue_free()
		target = null


## True for the carry-lifecycle actions (MOVE/DEMOLISH) whose terminal
## transitions reset the manipulation rig, highlight, and tracking.
## Transform telemetry (ROTATE/FLIP_H/FLIP_V) shares the action channel
## but owns no lifecycle: lifecycle consumers ignore it, so a mid-carry
## rotate never resets the carry it belongs to.
func is_lifecycle_action() -> bool:
	return action == PlacementEnums.Action.MOVE or action == PlacementEnums.Action.DEMOLISH


## Determines if the data has a valid setup
func is_valid() -> bool:
	var passing := true

	if target == null:
		print_debug("ManipulationData: No target set in the data %s" % to_string())
		passing = false

	if source == null:
		print_debug("ManipulationData: No source set in the data %s" % to_string())
		passing = false

	if manipulator == null:
		print_debug("ManipulationData: No manipulator set in the data %s" % to_string())
		passing = false

	return passing
