## Messages for a [CollisionsCheckRule]. One resource can be shared by
## several rules.
class_name CollisionRuleSettings
extends Resource

@export_group("Messages")
## Shown in the action log when the rule passes and
## [member ActionLogSettings.print_success_reasons] is on.
@export var success_message : String = "Clear to build"

## Shown when the object has no collision shapes to check, so the rule fails.
@export var no_indicators_message : String = "No tile collision indicators to check for collisions in placement"

## Shown when something is in the way. [code]%d[/code] is replaced with the
## number of blocked tiles.
@export var fail_blocked_message : String = "Colliding on %d tile(s)"

## Shown when the rule needs an overlap and does not find one (see
## [member CollisionsCheckRule.pass_on_collision]). [code]%d[/code] is replaced
## with the number of tiles missing an overlap.
@export var fail_missing_overlap_message : String = "Missing required overlap on %d tile(s)"

@export_group("Display Settings")
## Starts each failure message with the rule's resource name. Useful while
## debugging.
@export var prepend_resource_name : bool

## Adds the checked physics layers to each failure message. Useful while
## debugging.
@export var append_layer_names = false
## Text shown before the list of checked layers.
@export var layers_tested_prefix : String = " : Layers Checked: "
