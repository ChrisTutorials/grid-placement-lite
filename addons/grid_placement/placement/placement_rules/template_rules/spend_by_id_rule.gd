## Spends a cost from a provider you pass in from code.
##
## Use this when your code creates the rule. To find the provider in the
## scene tree instead, use [SpendMaterialsRuleById].
##
## The provider is any object with these methods:[br]
## [code]get_count_by_id(id: StringName) -> int[/code][br]
## [code]try_remove_by_id(id: StringName, amount: int) -> int[/code][br]
## [code]try_add_by_id(id: StringName, amount: int) -> int[/code]
##
## [codeblock]
## var provider := MyGameProvider.new()
## var rule := SpendByIdRule.new({&"Gold": 100}, provider)
## [/codeblock]
class_name SpendByIdRule
extends SpendCostRuleBase


## [param p_costs] [Dictionary] of [StringName] id -> [int] cost.
## [param p_provider] Duck-typed [Object] implementing the three-method
## contract ([code]get_count_by_id[/code], [code]try_remove_by_id[/code],
## [code]try_add_by_id[/code]).
func _init(
	p_costs: Dictionary[StringName, int] = {},
	p_provider: Object = null,
) -> void:
	costs = p_costs
	_provider = p_provider


## Keeps the injected provider. It is construction config, not per-session
## state: nothing else can restore it, and [method PlacementRule.setup] calls
## [method tear_down] on a rule that is already set up, so dropping it here
## left a re-selected rule unable to spend ("No cost provider set").
func tear_down() -> void:
	var injected := _provider
	super.tear_down()
	_provider = injected
