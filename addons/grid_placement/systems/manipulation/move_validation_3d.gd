## Explicit validation authority for 3D moves.
##
## Evaluates authored move rules ([PlacementRule]) headlessly through the
## shared [PlacementRuleValidationLogic] contract — no indicator manager, no
## authored demo scene, no visual preview state required. Presentation layers
## ([IndicatorManager3D] quads, ghost tint) consume verdicts; they never own
## them.
##
## Scope: authored rule policy only. Structural 3D policy (occupancy,
## grounding, sockets) stays single-sourced in [PlacementValidation3D] /
## [ObjectPlacementService3D], and dimensional scene effects (projection
## commit/rollback) stay with the host dispatch. This authority therefore
## introduces no second occupancy truth and duplicates no host rule logic:
## the host keeps its scene-context gates (smooth occupancy, grounding,
## projection commit) while this authority owns the move-rule verdict that
## [ManipulationService3D.try_placement] commits on.
class_name MoveValidation3D
extends RefCounted

## Base rules that apply to every 3D move unless the moved object's settings
## opt out via [member ManipulatableSettings.ignore_base_rules]. Wired by the
## host from the session bundle (empty for the 3D demo, which authors no
## base rules); empty by default so direct-constructed services stay usable.
var _base_rules: Array[PlacementRule] = []


## Installs the session base rules. Duplicates the array so later caller
## mutation cannot change verdicts mid-move.
func set_base_rules(p_rules: Array[PlacementRule]) -> void:
	_base_rules = p_rules.duplicate()


## Validates one 3D move's authored rules and returns the verdict.
##
## [param p_move_rules] rules from the moved object's
## [ManipulatableSettings.move_rules]; [param p_ignore_base] drops the base
## tier; [param p_targeting] is forwarded to rule setup when available so
## rules that need targeting context can arm (mirrors the 2D setup window).
## Without targeting, rules evaluate directly — rules that genuinely need
## setup report through their own [method PlacementRule.validate_placement].
##
## Never consults indicators or preview state. An empty combined rule set
## succeeds for the recorded reason "no rules", never for a missing manager.
func validate_move_rules(
	p_move_rules: Array[PlacementRule],
	p_ignore_base: bool,
	p_targeting: GridTargetingState = null,
) -> ValidationResults:
	var combined: Array[PlacementRule] = PlacementRuleResolver.resolve_object(
		_base_rules, [], p_move_rules, p_ignore_base, false)
	if combined.is_empty():
		return ValidationResults.new(true, "No placement rules to validate", {})

	if p_targeting != null:
		var setup_issues := PlacementRuleValidationLogic.setup_rules(
			combined, p_targeting)
		if not setup_issues.is_empty():
			return _setup_failure_results(setup_issues)

	var results: ValidationResults = PlacementRuleValidationLogic.validate_placement_rules(combined)
	if results.is_successful():
		results.message = "3D move rules passed (%d rule(s))." % combined.size()
	else:
		results.message = "3D move blocked by %d failing rule(s)." % results.get_failing_rules().size()
	return results


## Maps rule-setup issues to honest failure results: the explicit-false
## verdict fails the result, and every issue is also recorded as an
## error so setup causes stay visible in get_errors() diagnostics.
func _setup_failure_results(p_setup_issues: Dictionary[PlacementRule, Array]) -> ValidationResults:
	var count: int = p_setup_issues.size()
	var failed := ValidationResults.new(
		false, "3D move rule setup failed with %d issue(s)." % count, {})
	failed.add_error(failed.message)
	for rule: PlacementRule in p_setup_issues.keys():
		var issues: Array = p_setup_issues[rule]
		var rule_name := str(rule.get_class()) if rule != null else "null rule"
		for issue: String in issues:
			failed.add_error("%s: %s" % [rule_name, issue])
	return failed
