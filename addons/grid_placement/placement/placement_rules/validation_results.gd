## Results from building rule validation tests.
class_name ValidationResults
extends RefCounted

## Success or failure message.
var message : String

## Individual rule results
var rule_results : Dictionary[PlacementRule, RuleResult] = {}

## Setup/configuration errors (developer problems)
## Fix these issues for your game
var _errors : Array[String] = []

## Construction-time verdict. Part of the single success conjunction in
## [method is_successful]: an explicit `false` can never report success,
## even with no recorded errors or failing rules. Defaults to `true` so a
## bare `new()` stays a success-capable accumulator — validators construct
## empty results and fail them by recording errors or rule results.
var _explicit_success : bool = true

## Constructor for creating validation results.[br][br]
## [code]p_is_successful[/code]: [i]bool[/i] - Whether validation passed[br]
## [code]p_message[/code]: [i]String[/i] - Success or failure message[br]
## [code]p_rule_results[/code]: [i]Dictionary[PlacementRule, Array][/i] - Individual rule results including an array of issues for each rule prevent successful placement validation
func _init(p_is_successful : bool = true, p_message : String = "", p_rule_results : Dictionary[PlacementRule, RuleResult] = {}) -> void:
	self.message = p_message
	self.rule_results = p_rule_results
	self._explicit_success = p_is_successful

## Adds a rule result for a specific placement rule.
func add_rule_result(p_placement_rule : PlacementRule, p_result : RuleResult) -> void:
	assert(p_result != null, "Rule result being added is null.")
	rule_results[p_placement_rule] = p_result

## Builds an honest failure result: explicit-false verdict plus the message
## recorded as an error, so the failure surfaces in both [method is_successful]
## and [method get_errors]. Prefer this over bare [code]new(false, ...)[/code]
## so future failure paths cannot reintroduce success-reporting failures.
static func failed(p_message: String) -> ValidationResults:
	var result := ValidationResults.new(false, p_message, {})
	result.add_error(p_message)
	return result

## Per-rule validation issues only. Setup/authority problems recorded via
## [method add_error] live separately in [method get_errors] by design, so
## game-facing rule feedback never mixes with developer diagnostics: a
## failed result can therefore report empty issues here while
## [method is_successful] is false — always check [method get_errors] too
## (or the message) before concluding a failure is unexplained.
func get_issues() -> Array[String]:
	var all_issues: Array[String] = []

	for result in rule_results.values():
			all_issues.append_array(result.get_issues())

	return all_issues

## Adds a configuration/setup error
## This should be reported to the developer appropriately
func add_error(p_error : String) -> void:
	_errors.append(p_error)

## Adds a setup/configuration issue (alias for add_error).
## Used by pure validation logic callers that expect an 'add_issue' API.
func add_issue(p_issue : String) -> void:
	add_error(p_issue)

## The single success authority: the construction verdict AND no recorded
## errors AND no failing rules. Recorded failures dominate an explicit
## success, and an explicit failure is sticky — later passing rules cannot
## revive it.
func is_successful() -> bool:
	return _explicit_success and not has_errors() and not has_failing_rules()

## Whether the validation had any failing placement rules
func has_failing_rules() -> bool:
	return not get_failing_rules().is_empty()

## Whether the validation had any development configuration or setup errors
## These should be reported to the developer
func has_errors() -> bool:
	return not _errors.is_empty()

## Gets the successful rules
func get_successful_rules() -> Array[PlacementRule]:
	var successful_rules: Array[PlacementRule] = []
	for rule in rule_results.keys():
		var rule_result : RuleResult = rule_results[rule]
		if rule_result.issues.is_empty():
			successful_rules.append(rule)
	return successful_rules

## Gets the failing rules
func get_failing_rules() -> Array[PlacementRule]:
	var failing_rules: Array[PlacementRule] = []
	for rule in rule_results.keys():
		var rule_result : RuleResult = rule_results[rule]
		if not rule_result.get_issues().is_empty():
			failing_rules.append(rule)
	return failing_rules

## Gets the configuration/setup errors in a duplicated array. These are
## deliberately excluded from [method get_issues]; read both channels when
## diagnosing a failed result.
func get_errors() -> Array[String]:
	return _errors.duplicate()


## Generates a concise summary string of the validation results.
func get_summary_string() -> String:
	var total_rules := rule_results.size()
	var successful_rules := get_successful_rules().size()
	var failed_rules := get_failing_rules().size()
	var success_rate := 0.0
	if total_rules > 0:
		success_rate = float(successful_rules) / float(total_rules)

	var all_issues := get_issues()

	return "Validation Summary: Total Rules: %d, Successful: %d, Failed: %d, Success Rate: %.2f%%, Issues: %s" % [
		total_rules, successful_rules, failed_rules, success_rate * 100, str(all_issues)
	]
