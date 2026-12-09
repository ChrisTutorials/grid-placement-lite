## Spends a cost from an inventory node found in the scene tree.
##
## Set [member costs] and a [member locator] that finds the inventory under
## the player that owns the placement. To pass the inventory in from code
## instead, use [SpendByIdRule]. The same ids are used for refunds (see
## [BuildCost]).[br][br]
## The inventory node needs these methods:[br]
## • [code]get_count_by_id(id: StringName) -> int[/code][br]
## • [code]try_remove_by_id(id: StringName, amount: int) -> int[/code][br]
## • [code]try_add_by_id(id: StringName, amount: int) -> int[/code] (used to give items back)
class_name SpendMaterialsRuleById
extends SpendCostRuleBase

## Finds the inventory node to spend from, under the player that owns the
## placement.
@export var locator: NodeLocator

## The spender root node where the provider should be located.
var _owner_root: Node


func _init(
	p_costs: Dictionary[StringName, int] = {},
	p_locator: NodeLocator = NodeLocator.new(),
) -> void:
	costs = p_costs
	locator = p_locator


func get_setup_issues() -> Array[String]:
	var issues: Array[String] = super.get_setup_issues()
	if _owner_root != null and _provider == null:
		issues.append("No material container found for spender " + str(_owner_root.get_path()))
	return issues


## The inventory lives under the placer, so this rule cannot run actor-free.
func requires_placer() -> bool:
	return not costs.is_empty()


func setup(p_gts: GridTargetingState) -> Array[String]:
	if p_gts == null:
		return ["GridTargetingState is null"]
	if _ready:
		tear_down()
	_owner_root = p_gts.get_owner_root()
	_provider = _locate_container(_owner_root)
	return super.setup(p_gts)


func tear_down() -> void:
	_owner_root = null
	super.tear_down()


#region Internal

func _locate_container(p_owner_root: Node) -> Node:
	if p_owner_root == null or locator == null:
		return null
	return locator.locate_container(p_owner_root)

#endregion
