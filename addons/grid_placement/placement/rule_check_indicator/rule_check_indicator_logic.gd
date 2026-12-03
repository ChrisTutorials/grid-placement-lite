## Helper logic and diagnostics for RuleCheckIndicator2D.
##
## Centralizes small, side-effect-free helpers used by tests and runtime tooling
## to avoid duplicating formatting and inspection code across test suites.
##
## Functions here are pure (no printing/logging). Callers decide whether to log
## or attach strings to assertions.
class_name RuleCheckIndicatorLogic
extends RefCounted


## Build a concise rules diagnostic from a rules array (no indicator object required)
static func build_rules_diag_from_rules(rules: Array) -> String:
	if rules == null or rules.is_empty():
		return "rules=0 []"
	var parts: Array[String] = []
	for r in rules:
		var pass_on_collision: bool = false
		if ("pass_on_collision" in r):
			pass_on_collision = bool(r.pass_on_collision)
		var mask: int = -1
		if ("collision_mask" in r):
			mask = int(r.collision_mask)
		parts.append("{pass_on_collision=%s, mask=%d}" % [str(pass_on_collision), mask])
	return "rules=%d %s" % [rules.size(), "[" + ", ".join(parts) + "]"]

## Find the rule with highest visual priority that defines fail_visual_settings.
static func find_highest_rule_with_visual_settings(p_rules: Array[TileCheckRule]) -> TileCheckRule:
	var selected_rule: TileCheckRule = null
	# visual_priority is exported as int; use -1 sentinel so we can type it as int
	var selected_priority: int = -1
	for rule in p_rules:
		if rule == null:
			continue
		if rule.fail_visual_settings == null:
			continue
		if selected_priority == -1 or rule.visual_priority > selected_priority:
			selected_rule = rule
			selected_priority = int(rule.visual_priority)
	return selected_rule

## Validate the provided rules for the given indicator and return failing rules.
## This mirrors RuleCheckIndicator2D.validate_rules but as a pure function to aid testing.
static func validate_rules_from_rules_and_checker(p_rules: Array[TileCheckRule], failing_checker: Callable) -> Array[TileCheckRule]:
	var failing_rules : Array[TileCheckRule] = []
	if p_rules == null:
		return failing_rules
	for rule in p_rules:
		if not rule._ready:
			continue
		# failing_checker is expected to be a callable that accepts a rule and returns an Array of failing indicators
		var failing_indicators := failing_checker.call(rule)
		var is_valid: bool = failing_indicators.size() == 0
		if not is_valid:
			failing_rules.append(rule)
	return failing_rules

## Pick the appropriate display settings given validity state and failing rules.
static func choose_display_settings(p_display_rules: Array[TileCheckRule], p_is_valid: bool, valid_settings: IndicatorVisualSettings, invalid_settings: IndicatorVisualSettings) -> IndicatorVisualSettings:
	if p_is_valid:
		return valid_settings
	var displaying_rule := find_highest_rule_with_visual_settings(p_display_rules)
	if displaying_rule != null:
		return displaying_rule.fail_visual_settings
	return invalid_settings
