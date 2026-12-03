## Contains contexts for resolving references to current objects within the grid building system instance
class_name PlacementContexts
extends RefCounted

## Holds reference to current indicator manager object
var indicator: IndicatorContext

## Holds reference to the currently owning game node for the instance of the grid building system and related modules
var owner: PlacementOwnerProvider

func _init() -> void:
	indicator = IndicatorContext.new()
	owner = PlacementOwnerProvider.new()

## Ensures all runtime contexts are properly initialized.
## Contexts may need to have their properties defined by game objects like PlacementLevelContext and PlacementOwner
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if indicator:
		issues.append_array(indicator.get_runtime_issues())
	else:
		issues.append("IndicatorContext is null")

	if owner:
		issues.append_array(owner.get_runtime_issues())
	else:
		issues.append("PlacementOwnerProvider is null")

	return issues

## Validates editor configuration before nodes are set up.
## This should be called during the editor setup phase.[br]
## Returns:[br]
##   [b]Array[String][/b] - List of editor configuration issues (empty if valid)
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []
	issues.append_array(indicator.get_editor_issues())
	issues.append_array(owner.get_editor_issues())
	return issues
