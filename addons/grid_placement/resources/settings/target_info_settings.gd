class_name TargetInfoSettings
extends PlacementResource
## How [TargetInformer] formats the details it shows.

## Number of decimal places in positions.
@export var position_decimals: int = 0

## Position format. The two [code]%s[/code] are replaced with X and Y.
@export var position_format = "(%s, %s)"

## Position format for 3D targets. The three [code]%s[/code] are replaced with
## X, Y and Z, so a stacked piece reads its height instead of looking like it
## sits on the ground.
@export var position_format_3d = "(%s, %s, %s)"

## Returns an array of issues found during editor validation
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	if position_decimals < 0:
		issues.append("TargetInfoSettings position_decimals cannot be negative")

	if not position_format.contains("%s"):
		issues.append("TargetInfoSettings position_format must contain at least one %s placeholder")

	if not position_format_3d.contains("%s"):
		issues.append("TargetInfoSettings position_format_3d must contain at least one %s placeholder")

	return issues
