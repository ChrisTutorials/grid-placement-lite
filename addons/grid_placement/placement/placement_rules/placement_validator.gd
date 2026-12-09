class_name PlacementValidator
extends RefCounted
## Runs the active [PlacementRule]s against the current target and returns
## their results. It does not own visual feedback; [IndicatorManager] handles
## that separately.

## Emitted when the placement validator is done evaluating a set of rules on a scene node
signal finished(results: ValidationResults)

## Emitted when the setup failed
signal setup_failed(issues : Dictionary[PlacementRule, Array])

## Rules that are enforced whenever placing any object into the game world by default
## Exists so you don't have to add the same rule to every single object individually
var _base_rules: Array[PlacementRule] = []

## Debug settings to pass into rules. Override in resource inspector if desired.

## Full list of rules being used by the placement validator to test object placement
var active_rules: Array[PlacementRule] = []

const ISSUE_MATCHING_PRIORITY = "Info: %d rules share visual priority [%d] %s (allowed)"

func _init(p_base_rules : Array[PlacementRule]) -> void:
	_base_rules = p_base_rules
	PlacementLogger.verbose("PlacementValidator initialized with %d base rules" % p_base_rules.size())

## Passes. No injection needed.
## [b]Returns[/b]: [i]bool[/i] - True if dependencies were successfully resolved, false otherwise
func resolve_placement_dependencies(container: PlacementSession) -> bool:
	return true

## Validates that all required dependencies are properly set.
## Returns:
##   Array[String] - List of validation issues (empty if valid)
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []


	return issues

## Validates placement rules against the current target state.
## Returns the validation results including details of each placement rule result.[br][br]
## Returns: [i]ValidationResults[/i] - Full validation results with rule details and success status
func validate_placement() -> ValidationResults:
	var results := ValidationResults.new()

	# Check prerequisites using pure logic
	var prerequisite_issues := PlacementRuleValidationLogic.validate_validation_prerequisites(active_rules)
	if not prerequisite_issues.is_empty():
		for issue in prerequisite_issues:
			results.add_error(issue)

		results.message = "Placement validator has not been successfully setup. Must run setup with true result."

		return results

	# Clean up any null indicators before validation using pure logic
	var cleaned_count := PlacementRuleValidationLogic.cleanup_null_indicators_from_rules(active_rules)
	if cleaned_count > 0:
		PlacementLogger.warn( "Cleaned up %d null indicators from %d active rules" % [cleaned_count, active_rules.size()])

	# Perform core validation using pure logic
	var validation_results := PlacementRuleValidationLogic.validate_placement_rules(active_rules)

	# Handle orchestration (logging, result processing)
	_handle_validation_orchestration(validation_results)

	return validation_results

## Bulk-scan verdict without the per-seat overhead: fail-fast rule loop,
## no null-indicator sweep (indicators are never freed mid-scan, so there
## is nothing to sweep), and no orchestration logging. Returns the same
## boolean [method validate_placement] would; issue detail is partial by
## design. Commit feedback still comes from the full per-cell validation at
## stamp time, so players lose no rejection reasons.
func validate_placement_fast() -> bool:
	var prerequisite_issues := PlacementRuleValidationLogic.validate_validation_prerequisites(active_rules)
	if not prerequisite_issues.is_empty():
		return false
	return PlacementRuleValidationLogic.validate_placement_rules(active_rules, true).is_successful()


## Handles orchestration aspects of validation (logging, result processing)
func _handle_validation_orchestration(results: ValidationResults) -> void:
	# Log issues if any exist (as verbose, not warnings - this is normal gameplay feedback)
	var issues := results.get_issues()
	if not issues.is_empty():
		PlacementLogger.verbose(str(issues))

	# Per-rule trace logging for deep debugging — log level handled internally
	for rule in results.rule_results.keys():
			var rule_result := results.rule_results[rule]
			var issues_for_rule := rule_result.issues if rule_result else []
			var status := ("PASS" if issues_for_rule.is_empty() else "FAIL")
			var rule_name: String = rule.get_class() if rule else "Unknown"
			PlacementLogger.trace( "Rule %s -> %s : %s" % [rule_name, status, issues_for_rule])

	# Set final success state based on rule validation
	if not results.is_successful():
		results.message = "Placement validation failed with issues."
	else:
		results.message = "Placement is valid. All PlacementRules validated successfully."

## Tries setup on all of the p_rules PlacementRule
## Uses pure logic class for composition over inheritance
## Returns a dictionary PlacementRules and the issues found for each rule that had issues
## [param] p_rules : Array[PlacementRule] - The placement rules to setup
## [param] p_gts : GridTargetingState - The current grid targeting state
func _setup_rules(p_rules : Array[PlacementRule], p_gts : GridTargetingState) -> Dictionary[PlacementRule, Array]:
	return PlacementRuleValidationLogic.setup_rules(p_rules, p_gts)

## Sets the active rules set and rule_check_indicators for
## validating the current target's placement position
## Uses pure logic class for composition over inheritance
## Returns a dictionary of issues
func setup(p_rules : Array[PlacementRule], p_gts : GridTargetingState) -> Dictionary[PlacementRule, Array]:
	if p_rules.is_empty():
		PlacementLogger.info("PlacementValidator.setup called with 0 rules. Placement will succeed by default.")

	var rule_issues := _setup_rules(p_rules, p_gts)

	if rule_issues.is_empty():
		var tile_check_rules : Array[TileCheckRule] = []
		for rule in p_rules.filter(func(r): return r is TileCheckRule):
			tile_check_rules.append(rule)
		_pre_check_tile_rules(tile_check_rules) # Find potential warnings
		# Set active rules after successful setup
		active_rules = p_rules
	else:
		setup_failed.emit(rule_issues)

	return rule_issues

## Gets rules combined across three tiers: base → category → scene_entry.
## Entry-level ignore ([param p_ignore_base]) keeps only [param p_entry_rules].
## Profile-level ignore ([param p_profile_ignore]) drops only the base tier so
## sibling-profile rules survive — one profile can never silently erase rules
## supplied by unrelated profiles. [param p_category_rules] are rules
## collected from the scene_entry's [PlacementProfile]s.
func get_combined_rules(p_entry_rules: Array, p_category_rules: Array = [], p_ignore_base: bool = false, p_profile_ignore: bool = false) -> Array[PlacementRule]:
	return PlacementRuleResolver.resolve_object(
		_base_rules, p_category_rules, p_entry_rules, p_ignore_base, p_profile_ignore)

func _pre_check_tile_rules(p_tile_check_rules: Array[TileCheckRule]) -> void:
	var priority_rule_dict := {}

	for rule in p_tile_check_rules:
		if priority_rule_dict.has(rule.visual_priority):
			priority_rule_dict[rule.visual_priority].append(rule)
		else:
			priority_rule_dict[rule.visual_priority] = [rule]

	for key in priority_rule_dict:
		var rules := priority_rule_dict.get(key)
		var rules_names := "["

		for rule in rules:
			rules_names += "%s, " % rule

		rules_names += "]"

		var rules_with_priority: int = priority_rule_dict[key].size()
		if rules_with_priority > 1:
			# Duplicated priorities are allowed; log only as verbose info to avoid implying action required
			PlacementLogger.verbose( ISSUE_MATCHING_PRIORITY % [rules_with_priority, key, rules_names])

## Tear down base & scene_entry specific rules
func tear_down() -> void:
	for rule in active_rules:
		rule.tear_down()

	active_rules.clear()

## Clean up null indicators from all active tile check rules.
## This prevents null reference errors during validation.
## Uses pure logic for composition over inheritance
## Runs execute on each of the active rules
##
## This is code that generally runs after validation is successful and the validated
## action takes place
##
## Returns the first failing rule's issues (empty when every rule applied).
## Rules after a failing one are not applied: a spend rule that came up short
## has already refunded itself, and the commit is undone by the caller.
func apply_rules() -> Array[String]:
	for rule in active_rules:
		var issues: Array[String] = []
		issues.assign(rule.apply())
		if not issues.is_empty():
			return issues
	return []
