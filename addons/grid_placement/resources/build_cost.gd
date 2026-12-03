## What was paid to build an object, so it can be refunded on demolish.
##
## Your game stores it on the placed [Manipulatable] as metadata under
## [constant META_KEY] when the object is built. A [Refunder] reads it back
## when the object is demolished (see [signal ManipulationState.pre_demolish]).
## Costs are keyed by id; your inventory decides what each id means. See the
## refund-on-demolish guide.
class_name BuildCost
extends Resource

## Metadata key the cost is stored under on the [Manipulatable]. Use this
## constant instead of typing the string.
const META_KEY: StringName = &"placement_build_cost"

## Items paid. Each dictionary has an [code]id[/code] ([StringName]) and a
## [code]quantity[/code] ([int]).
@export var entries: Array[Dictionary] = []

## Currency paid, as currency id ([StringName]) mapped to amount.
@export var currency: Dictionary = {}

## Optional. The resource this cost came from, such as the
## [ScenePlacementEntry]. For reference only; refunds do not use it.
@export var source_resource: Resource

## Canonical cost resolution for a placed (or design-time) instance:
## 1. An explicit [constant META_KEY] stamp on the Manipulatable wins — it is
##    the consumer override hook for dynamic costs (discounts, scaling).
## 2. [member Manipulatable.build_cost_rule] — the demolishable object's own
##    label, referencing the saved spend rule directly (for scenes with no
##    ScenePlacementEntry backing).
## 3. The [SceneEntryInstance] found under the root, via
##    [method ScenePlacementEntry.get_build_costs] (which sums the scene_entry's
##    [SpendMaterialsRuleById] costs). The instantiator attaches this at
##    runtime and the save system restores it, so runtime-built,
##    editor-placed, and save-restored copies all resolve the same cost.
## Returns null when no source applies (refunders then decide).
static func resolve_for(p_manipulatable: Manipulatable) -> BuildCost:
	if p_manipulatable == null:
		return null
	if p_manipulatable.has_meta(META_KEY):
		return p_manipulatable.get_meta(META_KEY) as BuildCost

	if p_manipulatable.build_cost_rule != null and not p_manipulatable.build_cost_rule.costs.is_empty():
		var rule_cost := from_costs(p_manipulatable.build_cost_rule.costs)
		rule_cost.source_resource = p_manipulatable.build_cost_rule
		return rule_cost

	var search_root: Node = p_manipulatable.root if p_manipulatable.root != null else p_manipulatable
	var instance: SceneEntryInstance = PlacementSearchUtils.find_first(search_root, SceneEntryInstance)
	if instance == null or instance.scene_entry == null:
		return null
	var costs := instance.scene_entry.get_build_costs()
	if costs.is_empty():
		return null
	var cost := from_costs(costs)
	cost.source_resource = instance.scene_entry
	return cost

## Canonical constructor: id -> amount dictionary, matching the
## [SpendMaterialsRuleById] cost shape. Malformed entries (null id, null or
## non-numeric quantity) are reported loudly and skipped so one bad entry
## cannot abort the whole cost into a null return.
static func from_costs(p_costs: Dictionary) -> BuildCost:
	var cost := BuildCost.new()
	for id in p_costs:
		if id == null:
			PlacementLogger.error("BuildCost.from_costs: null id; skipping entry.")
			continue
		var quantity: Variant = p_costs[id]
		if not is_valid_quantity(quantity):
			PlacementLogger.error("BuildCost.from_costs: invalid quantity '%s' for '%s'; skipping entry." % [str(quantity), String(id)])
			continue
		if int(quantity) < 0:
			PlacementLogger.error("BuildCost.from_costs: negative quantity '%s' for '%s' would pay out instead of charging; skipping entry." % [str(quantity), String(id)])
			continue
		cost.entries.append({id = StringName(id), quantity = int(quantity)})
	return cost

## Convenience constructor for the common case where the cost is a flat
## list of (id, quantity) pairs, e.g. [[&"coin", 10], [&"wood", 4]].
## Malformed pairs are reported loudly and skipped instead of crashing.
static func from_pairs(p_pairs: Array) -> BuildCost:
	var cost := BuildCost.new()
	for index in p_pairs.size():
		var pair: Variant = p_pairs[index]
		if not (pair is Array) or (pair as Array).size() < 2 or (pair as Array)[0] == null:
			PlacementLogger.error("BuildCost.from_pairs: malformed pair at index %d; expected [id, quantity]; skipping." % index)
			continue
		var quantity: Variant = (pair as Array)[1]
		if not is_valid_quantity(quantity):
			PlacementLogger.error("BuildCost.from_pairs: invalid quantity at index %d; skipping pair." % index)
			continue
		if int(quantity) < 0:
			PlacementLogger.error("BuildCost.from_pairs: negative quantity at index %d would pay out instead of charging; skipping pair." % index)
			continue
		cost.entries.append({id = StringName((pair as Array)[0]), quantity = int(quantity)})
	return cost


## Quantity coercion guard shared by the constructors and [RefundCalculator]:
## ints, floats, and numeric strings coerce via int(); null and non-numeric
## strings do not.
## Non-finite floats are rejected explicitly: int(INF) is platform-defined
## (INT64_MIN on x86, which the negative check catches by accident, but
## INT64_MAX on ARM, which it does not), so only an is_finite gate keeps a
## colossal quantity out of the cost on every export target.
static func is_valid_quantity(p_quantity: Variant) -> bool:
	if p_quantity is float and not is_finite(p_quantity):
		return false
	if p_quantity is int or p_quantity is float or p_quantity is bool:
		return true
	if p_quantity is String and (p_quantity as String).is_valid_int():
		return true
	return false

## Returns a new [BuildCost] with every entry quantity and currency amount
## scaled by [param p_factor]. Used to refund multi-cell terrain demolish at
## per-cell cost. Factor <= 1 returns a duplicate of this cost.
func multiplied(p_factor: int) -> BuildCost:
	var scaled := BuildCost.new()
	scaled.source_resource = source_resource
	var factor: int = maxi(p_factor, 1)
	for entry: Dictionary in entries:
		scaled.entries.append({
			id = entry.get("id"),
			quantity = int(entry.get("quantity", 0)) * factor,
		})
	for currency_id: Variant in currency.keys():
		scaled.currency[currency_id] = int(currency[currency_id]) * factor
	return scaled
