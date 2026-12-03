## Unified result model for placement validation.
## Aggregates rule-level results and per-cell error messages.
class_name PlacementValidationResult
extends RefCounted

## Overall success status.
var success: bool = true

## Map of Vector2i cell to an array of error messages for that cell.
var cell_issues: Dictionary = {} # Dictionary[Vector2i, Array[String]]

## List of individual RuleResult objects from executed rules.
var rule_results: Array[RuleResult] = []

## Adds an issue for a specific cell.
func add_cell_issue(p_cell: Vector2i, p_message: String) -> void:
	if not cell_issues.has(p_cell):
		cell_issues[p_cell] = []
	cell_issues[p_cell].append(p_message)
	success = false

## Adds a rule result to the collection.
func add_rule_result(p_result: RuleResult) -> void:
	rule_results.append(p_result)
	if not p_result.is_successful():
		success = false

## Returns a flattened list of all unique error messages.
func get_all_issues() -> Array[String]:
	var issues: Array[String] = []
	var seen := {}

	for cell in cell_issues:
		for issue in cell_issues[cell]:
			if not seen.has(issue):
				issues.append(issue)
				seen[issue] = true

	for res in rule_results:
		for issue in res.get_issues():
			if not seen.has(issue):
				issues.append(issue)
				seen[issue] = true

	return issues

## Returns true if the validation was successful.
func is_successful() -> bool:
	return success
