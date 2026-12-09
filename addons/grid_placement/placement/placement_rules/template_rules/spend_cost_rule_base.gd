## Base class for rules that spend a cost when something is placed.
##
## Use [SpendByIdRule] or [SpendMaterialsRuleById] instead of this class.
##
## Costs are keyed by id, such as [code]&"gold"[/code] or
## [code]&"wood"[/code]. What the ids mean is up to your game: it supplies a
## provider (see [PlacementCostProvider]) that checks and removes amounts.
## If any cost cannot be paid in full, everything already taken is refunded and
## placement fails. Full multi-id atomicity requires the provider to guarantee
## complete restoration in [code]try_add_by_id[/code] (or to wrap spends in its
## own transaction); rollback shortfalls are detected, logged, and reported in
## [method apply]'s issues.
##
## A malformed cost table (an empty id or a zero/negative amount) is refused
## by [method _find_malformed_costs] BEFORE the provider is touched, in setup,
## in the preview and in [method apply], so a misconfiguration can never
## debit one id and then depend on the provider to give it back.
@abstract
class_name SpendCostRuleBase
extends PlacementRule

## What placing costs: each id mapped to an amount.
## Assigning it registers every id with [IdRegistry], so a rule loaded from a
## [code].tres[/code] (whose costs arrive after [code]_init[/code]) is known
## at spend time just like one built in code.
@export var costs: Dictionary[StringName, int] = {}:
	set(value):
		costs = value
		_stamp_cost_ids(value)

## Game-owned provider implementing the [PlacementCostProvider] protocol.
## Set by subclasses (via [NodeLocator] or direct injection).
var _provider: Object

## Stamps every cost id into the IdRegistry so the spend-time assert_known
## checks registration, not an empty domain. Runs from the [member costs]
## setter and again from [method setup] (which also covers ids added by
## mutating the dictionary in place).
func _stamp_cost_ids(p_costs: Dictionary[StringName, int]) -> void:
	for id: StringName in p_costs:
		IdRegistry.register(IdRegistry.DOMAIN_RESOURCES, id, self)

#region Public API

## Pure cost-shape check shared by [method get_setup_issues],
## [method validate_placement] and [method apply]. Returns one record per
## malformed entry, in table order: [code]{id, amount, reason}[/code] where
## reason is [code]&"empty_id"[/code] or [code]&"non_positive"[/code]. Reads
## nothing but [param p_costs]; affordability is a separate, provider-side
## question.
static func _find_malformed_costs(p_costs: Dictionary[StringName, int]) -> Array[Dictionary]:
	var malformed: Array[Dictionary] = []
	for id: StringName in p_costs:
		if String(id).is_empty():
			malformed.append({id = id, amount = p_costs[id], reason = &"empty_id"})
		elif p_costs[id] <= 0:
			malformed.append({id = id, amount = p_costs[id], reason = &"non_positive"})
	return malformed


## Returns true when every cost id has enough available count in the provider.
func validate_placement() -> RuleResult:
	# Mirror apply(): it refuses a malformed cost table, so the preview must
	# not show green for a placement the commit will refuse.
	var refused := _refusal_messages(_find_malformed_costs(costs))
	if not refused.is_empty():
		return RuleResult.build(self, refused)
	var missing := get_missing_costs(_provider)
	if missing.is_empty():
		return RuleResult.build(self, [])
	var failed_message := "Not Enough Materials: "
	for id: StringName in missing:
		failed_message += "\n" + String(id) + " : " + str(missing[id])
	return RuleResult.build(self, [failed_message])


## Spends the costs from the provider. Atomic when the provider guarantees
## complete restoration via [code]try_add_by_id[/code] (or uses a transactional
## provider): if any id cannot be removed in full, every previously spent id is
## refunded before the issues are reported. If the provider rejects or partially
## accepts a rollback refund, the shortfall is logged and appended to the
## returned issues.
func apply() -> Array[String]:
	var issues: Array[String] = []
	var spent: Dictionary[StringName, int] = {}

	# Preflight the whole table before the first debit (#2089). setup() can be
	# bypassed (costs mutated after setup, apply() driven directly), and a
	# check inside the spend loop would already have debited earlier ids.
	# A negative amount passed to a naive provider would also pay the player
	# to build while returning removed == expected.
	var malformed := _find_malformed_costs(costs)
	if not malformed.is_empty():
		for entry: Dictionary in malformed:
			PlacementLogger.error("SpendCostRuleBase: %s cost %d for '%s' refused; spending nothing." % [
				"non-positive" if entry.reason == &"non_positive" else "empty-id", entry.amount, entry.id])
		return _refusal_messages(malformed)

	var provider := PlacementCostProvider.new(_provider)
	if not provider.is_bound():
		issues.append("No cost provider set. Cannot spend costs.")
		return issues
	if not provider.can_remove():
		issues.append("Provider must implement try_remove_by_id(id, amount) -> int.")
		return issues

	for id: StringName in costs:
		# 6.0.0: assert_known catches typos like "wodo" vs "wood" at
		# spend-time (after the loader already saw them at load time, today
		# via placement_catalog / settings; this asserts as a safety net).
		IdRegistry.assert_known(IdRegistry.DOMAIN_RESOURCES, id)
		var removed := provider.remove(id, costs[id])
		if removed > 0:
			spent[id] = removed
		if removed != costs[id]:
			issues.append("Expected to spend %d of '%s' but actually spent %d" % [costs[id], id, removed])
			issues.append_array(_refund_spent(provider, spent))
			return issues

	return issues


## Re-stamps cost ids before setup so ids added in place after assignment
## (e.g. [code]costs[&"wood"] = 2[/code]) are registered too.
func setup(p_gts: GridTargetingState) -> Array[String]:
	_stamp_cost_ids(costs)
	return super.setup(p_gts)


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
	for entry: Dictionary in _find_malformed_costs(costs):
		if entry.reason == &"empty_id":
			issues.append("Empty cost id in rule " + resource_path)
		else:
			issues.append("Cost for '%s' must be positive in rule %s" % [entry.id, resource_path])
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

## Player-facing refusal lines for [method _find_malformed_costs] records.
static func _refusal_messages(p_malformed: Array[Dictionary]) -> Array[String]:
	var out: Array[String] = []
	for entry: Dictionary in p_malformed:
		if entry.reason == &"empty_id":
			out.append("Cost id is empty; refused to spend.")
		else:
			out.append("Cost for '%s' must be positive; refused to spend." % entry.id)
	return out


## Refunds every id already spent back to the provider. Returns any rollback
## shortfall issues (and logs them loudly) when the provider fails to restore
## the exact amount previously removed.
func _refund_spent(p_provider: PlacementCostProvider, p_spent: Dictionary[StringName, int]) -> Array[String]:
	var rollback_issues: Array[String] = []
	for id: StringName in p_spent:
		var expected := p_spent[id]
		var restored := p_provider.add(id, expected)
		if restored != expected:
			var msg := "Rollback shortfall for '%s': expected to restore %d but provider accepted %d" % [
				id, expected, restored]
			PlacementLogger.error("SpendCostRuleBase: %s." % msg)
			rollback_issues.append(msg)
	return rollback_issues

#endregion
