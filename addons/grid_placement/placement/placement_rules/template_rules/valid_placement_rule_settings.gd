## Messages for a [ValidPlacementTileRule].
class_name ValidPlacementRuleSettings
extends Resource

@export_group("Messages")
## Shown in the action log when the rule passes and
## [member ActionLogSettings.print_success_reasons] is on.
@export var success_message : String = "Valid placement"

## Shown when a tile under the object does not have the required custom data.
@export var failed_message : String = "Tiles in expected tile areas are missing"

## Shown when the object has no collision shapes, so there are no tiles to check.
@export var no_indicators_message : String = "No tile collision indicators to check for valid tile placement"
