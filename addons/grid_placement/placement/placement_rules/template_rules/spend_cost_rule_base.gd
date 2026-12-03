## Base class for rules that spend a cost when something is placed.
##
## Use [SpendByIdRule] or [SpendMaterialsRuleById] instead of this class.
##
## Costs are keyed by id, such as [code]&"gold"[/code] or
## [code]&"wood"[/code]. What the ids mean is up to your game: it supplies a
## provider (see [PlacementCostProvider]) that checks and removes amounts.
## If any cost cannot be paid in full, everything already taken is given
## back and placement fails.
@abstract
class_name SpendCostRuleBase
extends PlacementRule

## What placing costs: each id mapped to an amount.
@export var costs: Dictionary[StringName, int] = {}

## Game-owned provider implementing the [PlacementCostProvider] protocol.
## Set by subclasses (via [NodeLocator] or direct injection).
var _provider: Object

## Stamps every cost id into the IdRegistry so the spend-time assert_known
## checks registration, not an empty domain. Subclasses call this from _init.
func _stamp_cost_ids(p_costs: Dictionary[StringName, int]) -> void:
	for id: StringName in p_costs:
		IdRegistry.register(IdRegistry.DOMAIN_RESOURCES, id, self)

#region Public API

## Returns true when every cost id has enough available count in the provider.
func validate_placement() -> RuleResult:
	var missing := get_missing_costs(_provider)
	if missing.is_empty():
		return RuleResult.build(self, [])
	var failed_message := "Not Enough Materials: "
	for id: StringName in missing:
		failed_message += "\n" + String(id) + " : " + str(missing[id])
	return RuleResult.build(self, [failed_message])


## Spends the costs from the provider. Atomic: if any id cannot be removed
## in full, every previously spent id is refunded before the issues are
## reported.
func apply() -> Array[String]:
	var issues: Array[String] = []
	var spent: Dictionary[StringName, int] = {}

	var provider := PlacementCostProvider.new(_provider)
	if not provider.is_bound():
		issues.append("No cost provider set. Cannot spend costs.")
		return issues
	if not provider.can_remove():
		issues.append("Provider must implement try_remove_by_id(id, amount) -> int.")
		return issues

	for id: StringName in costs:
		# Enforcement for the get_setup_issues() positivity contract: setup
		# can be bypassed (costs mutated after setup, apply() driven
		# directly), and a negative amount passed to a naive provider pays
		# the player to build while returning removed == expected, which the
		# short-spend check below cannot catch. Refuse loudly, spend
		# nothing, and roll back like any other failed spend.
		if costs[id] <= 0:
			PlacementLogger.error("SpendCostRuleBase: non-positive cost %d for '%s' refused; spending nothing." % [costs[id], id])
			issues.append("Cost for '%s' must be positive; refused to spend." % id)
			_refund_spent(provider, spent)
			return issues
		# 6.0.0: assert_known catches typos like "wodo" vs "wood" at
		# spend-time (after the loader already saw them at load time, today
		# via placement_catalog / settings; this asserts as a safety net).
		IdRegistry.assert_known(IdRegistry.DOMAIN_RESOURCES, id)
		var removed := provider.remove(id, costs[id])
		if removed > 0:
			spent[id] = removed
		if removed != costs[id]:
			issues.append("Expected to spend %d of '%s' but actually spent %d" % [costs[id], id, removed])
			_refund_spent(provider, spent)
			return issues

	return issues


func tear_down() -> void:
	_provider = null
	super.tear_down()

#endregion

#region Diagnostics

## Validates the costs dict and the provider protocol.
func get_setup_issues() -> Array[String]:
	var issues: Array[String] = super.get_setup_issues()
	if costs.is_empty():
		issues.append("No costs configured for rule " + resource_path)
	for id: StringName in costs:
		if String(id).is_empty():
			issues.append("Empty cost id in rule " + resource_path)
		elif costs[id] <= 0:
			issues.append("Cost for '%s' must be positive in rule %s" % [id, resource_path])
	var provider := PlacementCostProvider.new(_provider)
	if not provider.is_bound():
		issues.append("No cost provider set for rule %s" % resource_path)
	for method: StringName in provider.get_missing_methods():
		issues.append("Provider for rule %s must implement %s. Found class: %s" % [
			resource_path, method, provider.get_target_class()])
	return issues


## Returns id -> missing amount for every cost the provider cannot cover.
func get_missing_costs(p_container: Object) -> Dictionary[StringName, int]:
	var missing: Dictionary[StringName, int] = {}
	var provider := PlacementCostProvider.new(p_container)
	for id: StringName in costs:
		var have := provider.count(id)
		if have < costs[id]:
			missing[id] = costs[id] - have
	return missing

#endregion

#region Internal

## Refunds every id already spent back to the provider.
func _refund_spent(p_provider: PlacementCostProvider, p_spent: Dictionary[StringName, int]) -> void:
	for id: StringName in p_spent:
		p_provider.add(id, p_spent[id])

#endregion
