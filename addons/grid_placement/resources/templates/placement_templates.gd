## Scenes Grid Placement creates at runtime.
class_name PlacementTemplates
extends PlacementResource

## Scene used for each tile indicator under the placement preview. Its root
## must be a [RuleCheckIndicator2D].
@export var rule_check_indicator: PackedScene

func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []
	if rule_check_indicator == null:
		issues.append("Rule check indicator is not set")
	return issues
