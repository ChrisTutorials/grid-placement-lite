## Highlight colors and target info display settings.
class_name PlacementVisualSettings
extends PlacementResource

## Colors used to highlight objects in each mode.
@export var highlight: HighlightSettings

## How [TargetInformer] formats target details.
@export var target_info: TargetInfoSettings

var _default_highlight: HighlightSettings
var _default_target_info: TargetInfoSettings

func get_highlight() -> HighlightSettings:
	if highlight != null:
		return highlight
	if _default_highlight == null:
		_default_highlight = HighlightSettings.new()
		PlacementLogger.warn("PlacementVisualSettings.highlight was not configured — using default HighlightSettings")
	return _default_highlight

func get_target_info() -> TargetInfoSettings:
	if target_info != null:
		return target_info
	if _default_target_info == null:
		_default_target_info = TargetInfoSettings.new()
		PlacementLogger.warn("PlacementVisualSettings.target_info was not configured — using default TargetInfoSettings")
	return _default_target_info

func get_editor_issues() -> Array[String]:
	var issues : Array[String] = []
	# Only report issues for properties that cannot be auto-defaulted.
	# Both sub-properties have lazy defaults via get_*() methods,
	# so null @export values are not blocking issues.
	return issues
