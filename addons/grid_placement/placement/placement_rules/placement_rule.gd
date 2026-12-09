## Base class for placement validation conditions.
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name PlacementRule
extends PlacementResource

var _grid_targeting_state: GridTargetingState

## Stable identifier for this rule.
##
## Used in logs, telemetry and [PlacementExplain] output so a rule that
## refused a placement is named by a token an agent can grep, instead of a
## resource path. Defaults to the rule's class name; override only when a
## rule must publish a different public identity.
func get_rule_id() -> StringName:
	var script := get_script()
	if script != null:
		var global_name := StringName(script.get_global_name())
		if global_name != &"":
			return global_name
	return StringName(resource_path.get_file().get_basename())


## Returns the types of actions this rule supports.
## Overridden by subclasses to define their domain (Objects vs Terrain).
func get_supported_actions() -> Array[int]:
	# Default to object placement for backward compatibility
	return [PlacementValidationContext.ActionType.PLACE_OBJECT]

## Whether the rule is ready for use.
var _ready: bool = false

## True when this rule cannot decide without a placer root (range, inventory,
## anything that reads [method GridTargetingState.get_owner_root]). Placement is
## actor-free until an enabled rule answers true, and the host then refuses with
## a typed missing-placer reason instead of running the rule against null.
func requires_placer() -> bool:
	return false

const REASON_VIRTUAL: String = "This is a virtual condition function and should be implemented in a class that inherits from PlacementRule"

## Checks a set of shape casts for building validity and
## returns whether the condition has been met or not
func validate_placement() -> RuleResult:
	return RuleResult.build(self, [REASON_VIRTUAL])

## Boolean verdict for bulk scans (ordered-drag simulation). Default runs
## the full validation; hot template rules override with first-failure
## short-circuits that skip issue assembly. Overrides MUST agree with
## [method validate_placement]'s success boolean — commit feedback still
## comes from the full per-cell validation at stamp time.
func validate_placement_fast() -> bool:
	return validate_placement().is_successful()

## The base function sets the grid targeting state for context which sources the target object being placed and the placer.
## Returns any issues found in the setup as an Array[String].[br][br]
## [code]p_gts[/code]: [i]GridTargetingState[/i] - Holds contextual state information for what is being targeted for placement and who is doing the placing
func setup(p_gts: GridTargetingState) -> Array[String]:
	if _ready:
		tear_down()

	_grid_targeting_state = p_gts
	var issues: Array[String] = []
	issues.append_array(get_setup_issues())
	_ready = issues.is_empty()
	return issues

## Optional code to be executed if this and all other tested rules validate successfully
func apply() -> Array[String]:
	return []

## Any cleanup code to run after the system changes preview instances or stops building
## Runs before the building system changes scene_entry preview
func tear_down() -> void:
	_grid_targeting_state = null
	_ready = false

func _to_string() -> String:
	return "PlacementRule: %s" % resource_path

## Returns an array of issues found during editor validation
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	return issues

## Returns blocking issues that should fail setup immediately.
## Runtime diagnostics that are useful for inspection but do not prevent rule
## evaluation should stay in [method get_runtime_issues] instead of this path.
func get_setup_issues() -> Array[String]:
	var issues: Array[String] = []

	issues.append_array(get_editor_issues())

	if not _grid_targeting_state:
		issues.append("[grid_targeting_state] is null")

	return issues

## Returns an array of issues found during runtime validation
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = get_setup_issues()

	if _grid_targeting_state:
		issues.append_array(_grid_targeting_state.get_runtime_issues())

	if not _ready:
		issues.append("PlacementRule is not ready - setup() must be called before use")

	return issues
