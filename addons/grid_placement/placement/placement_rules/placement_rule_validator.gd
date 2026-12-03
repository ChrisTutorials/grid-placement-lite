## Pure logic class for placement rule validation.
## Contains no state and can be easily tested in isolation.
## Focuses on core validation logic without orchestration concerns.
class_name PlacementRuleValidationLogic
extends RefCounted

## Pure function to validate a set of rules and return results.
## No side effects - just validates rules and collects issues.
## Returns validation results with rule-issue mappings.
static func validate_placement_rules(rules: Array[PlacementRule], p_fail_fast: bool = false) -> ValidationResults:
	var results := ValidationResults.new()

	if rules.is_empty():
		results.message = "No rules to validate. Placement is valid by default."
		return results

	for rule in rules:
		if not rule:
			results.add_issue("Null rule in rules array")
			if p_fail_fast:
				return results
			continue

		if not is_instance_valid(rule):
			results.add_issue("Invalid rule instance found")
			if p_fail_fast:
				return results
			continue

		# Fail-fast: bulk scans only need the boolean, so each rule runs its
		# short-circuit verdict and a failed rule ends the seat without
		# running the remaining (expensive) rules. Verdicts are identical to
		# the full run; only the issue detail is partial.
		if p_fail_fast:
			if not rule.validate_placement_fast():
				results.add_issue("Placement rejected (fail-fast scan)")
				return results
			continue
		var rule_result : RuleResult = rule.validate_placement()
		results.add_rule_result(rule, rule_result)

	return results

## Pure function to clean null indicators from tile check rules.
## Returns count of cleaned indicators.
static func cleanup_null_indicators_from_rules(rules: Array[PlacementRule]) -> int:
	var cleaned_count := 0

	for rule in rules:
		if rule is TileCheckRule:
			var tile_rule := rule as TileCheckRule
			var i := 0
			while i < tile_rule.indicators.size():
				if tile_rule.indicators[i] == null or not is_instance_valid(tile_rule.indicators[i]):
					tile_rule.indicators.remove_at(i)
					cleaned_count += 1
				else:
					i += 1

	return cleaned_count

## Pure function to validate prerequisites for rule validation.
## Returns array of prerequisite issues.
static func validate_validation_prerequisites(rules: Array[PlacementRule]) -> Array[String]:
	var issues: Array[String] = []

	if rules.is_empty():
		return issues

	var invalid_count: int = 0
	for rule in rules:
		if not rule or not is_instance_valid(rule):
			invalid_count += 1

	if invalid_count > 0:
		issues.append("Found %d invalid or null rules" % invalid_count)

	return issues

## Extract rule setup logic
## Returns dictionary of issues for each rule that failed setup
static func setup_rules(rules: Array[PlacementRule], p_gts : GridTargetingState) -> Dictionary[PlacementRule, Array]:
	var issues : Dictionary[PlacementRule, Array] = {}

	if not p_gts:
		# Return issues for all rules since params are invalid
		for rule in rules:
			if rule:
				issues[rule] = ["GridTargetingState is null"]
		return issues

	for rule in rules:
		if not rule:
			continue

		var rule_issues := rule.setup(p_gts)
		if not rule_issues.is_empty():
			issues[rule] = rule_issues

	return issues

