## Typed view over a game-owned cost provider (inventory, wallet, stockpile).
##
## Grid Placement does not own inventory and cannot see its boundary. Any
## [Object] implementing this id-keyed protocol works as a provider:[br]
## [code]get_count_by_id(id: StringName) -> int[/code][br]
## [code]try_remove_by_id(id: StringName, amount: int) -> int[/code][br]
## [code]try_add_by_id(id: StringName, amount: int) -> int[/code][br][br]
## This wrapper is the one place that probes for those methods, so
## [SpendCostRuleBase] and [RefundCalculator] call a typed API. See the
## placement rules guide for the limits of spending through the plugin.
class_name PlacementCostProvider
extends RefCounted

const METHOD_COUNT: StringName = &"get_count_by_id"
const METHOD_REMOVE: StringName = &"try_remove_by_id"
const METHOD_ADD: StringName = &"try_add_by_id"

var _target: Object


func _init(p_target: Object) -> void:
	_target = p_target


## True when a provider object is set and still alive.
func is_bound() -> bool:
	return is_instance_valid(_target)


func can_count() -> bool:
	return is_bound() and _target.has_method(METHOD_COUNT)


func can_remove() -> bool:
	return is_bound() and _target.has_method(METHOD_REMOVE)


func can_add() -> bool:
	return is_bound() and _target.has_method(METHOD_ADD)


## Protocol methods the provider lacks, in protocol order. Empty when unbound.
func get_missing_methods() -> Array[StringName]:
	var missing: Array[StringName] = []
	if not is_bound():
		return missing
	for method: StringName in [METHOD_COUNT, METHOD_REMOVE, METHOD_ADD]:
		if not _target.has_method(method):
			missing.append(method)
	return missing


## Engine class of the provider, for diagnostics.
func get_target_class() -> String:
	return _target.get_class() if is_bound() else "<null>"


## Available count of [param p_id]; 0 when the provider cannot count.
func count(p_id: StringName) -> int:
	if not can_count():
		return 0
	return _target.get_count_by_id(p_id)


## Removes up to [param p_amount] of [param p_id] and returns the amount
## actually removed; 0 when the provider cannot remove.
func remove(p_id: StringName, p_amount: int) -> int:
	if not can_remove():
		return 0
	return _target.try_remove_by_id(p_id, p_amount)


## Adds up to [param p_amount] of [param p_id] and returns the amount
## actually added; 0 when the provider cannot add.
func add(p_id: StringName, p_amount: int) -> int:
	if not can_add():
		return 0
	return _target.try_add_by_id(p_id, p_amount)
