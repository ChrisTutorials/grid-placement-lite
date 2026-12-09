## Pure refund math for the 5.1 refund contract. No node, no scene
## dependencies — embed it in a [RefundService], a custom [Refunder], or any
## consumer script.
##
## Given a resolved [BuildCost], computes id -> refund amount at
## [member refund_ratio] and optionally applies it to a container through the
## canonical id interface ([code]try_add_by_id[/code]).
class_name RefundCalculator
extends RefCounted

## How fractional refund amounts are converted to whole items.
enum Rounding { ROUND, FLOOR, CEIL }

const _INT64_MAX: int = 9223372036854775807

## Fraction of the original cost returned on demolish (1.0 = full refund).
## Values above 1.0 are clamped to 1.0 with an error; non-finite values are
## clamped to 0.0; negatives are logged and produce no refund.
var refund_ratio: float = 1.0:
	set(value):
		if not is_finite(value):
			PlacementLogger.error("RefundCalculator: non-finite refund_ratio %s; clamping to 0.0 (no refund)." % str(value))
			refund_ratio = 0.0
		elif value < 0.0:
			PlacementLogger.error("RefundCalculator: negative refund_ratio %s; no refunds will be produced." % str(value))
			refund_ratio = value
		elif value > 1.0:
			PlacementLogger.error("RefundCalculator: refund_ratio %s above 1.0 would pay more than the build cost; clamping to 1.0 (full refund)." % str(value))
			refund_ratio = 1.0
		else:
			refund_ratio = value

## Rounding policy applied per entry after the ratio multiply.
var rounding: Rounding = Rounding.ROUND:
	set(value):
		if value < Rounding.ROUND or value > Rounding.CEIL:
			PlacementLogger.error("RefundCalculator: invalid rounding %s; using ROUND." % str(value))
			rounding = Rounding.ROUND
		else:
			rounding = value

func _init(p_refund_ratio: float = 1.0, p_rounding: Rounding = Rounding.ROUND) -> void:
	refund_ratio = p_refund_ratio
	rounding = p_rounding

## Computes id -> refund amount for the cost. Entries that round to zero are
## omitted. Returns an empty dictionary for a null cost. Hand-built costs
## with malformed entries (non-dictionaries, missing id/quantity) are
## reported loudly and skipped so one bad entry cannot abort the refund.
## Repeated entries for the same id are summed with saturating int64 arithmetic:
## if the sum would overflow int64, it clamps to INT64_MAX and logs an error.
func calculate(p_cost: BuildCost) -> Dictionary[StringName, int]:
	var refunds: Dictionary[StringName, int] = {}
	if p_cost == null:
		return refunds
	for entry in p_cost.entries:
		if not (entry is Dictionary):
			PlacementLogger.error("RefundCalculator: non-dictionary cost entry; skipping.")
			continue
		var entry_id: Variant = (entry as Dictionary).get("id")
		var quantity: Variant = (entry as Dictionary).get("quantity")
		if entry_id == null or not BuildCost.is_valid_quantity(quantity):
			PlacementLogger.error("RefundCalculator: malformed cost entry id='%s' quantity='%s'; skipping." % [str(entry_id), str(quantity)])
			continue
		var amount := _refund_amount(int(quantity))
		if amount > 0:
			var key := StringName(str(entry_id))
			var existing: int = refunds.get(key, 0)
			if amount > _INT64_MAX - existing:
				PlacementLogger.error("RefundCalculator: accumulated refund for '%s' exceeded int64 max; clamping to %d." % [key, _INT64_MAX])
				refunds[key] = _INT64_MAX
			else:
				refunds[key] = existing + amount
	return refunds


## Calculates and adds the refunds to the container through the canonical id
## interface. Returns the id -> amount dictionary that was ACTUALLY applied:
## per-id shortfalls (unknown ids, stacking caps) are reflected via the
## container's returned amounts, never the computed ones, so callers spending
## this dict on feedback/telemetry cannot report money the player never got.
## Empty when the cost is null, computes to nothing, or the container does not
## implement try_add_by_id (the last case logs loudly: real money computed
## but undeliverable is a misconfiguration, never a silent no-op).
func apply_to(p_container: Object, p_cost: BuildCost) -> Dictionary[StringName, int]:
	var refunds := calculate(p_cost)
	if refunds.is_empty():
		return refunds
	var provider := PlacementCostProvider.new(p_container)
	if not provider.can_add():
		PlacementLogger.error("RefundCalculator: computed %s but the container cannot accept refunds; refunding nothing." % str(refunds))
		return {}
	var applied: Dictionary[StringName, int] = {}
	for id: StringName in refunds:
		var added := provider.add(id, refunds[id])
		if added > 0:
			applied[id] = applied.get(id, 0) + added
	if applied != refunds:
		PlacementLogger.error("RefundCalculator: container accepted %s, expected %s." % [str(applied), str(refunds)])
	return applied

## Refund for one paid [param p_quantity], never above it. A full refund is
## the quantity itself: the float product is inexact above 2^53 (it paid one
## more than was spent) and overflows at INT64_MAX (it paid nothing).
func _refund_amount(p_quantity: int) -> int:
	if p_quantity <= 0 or refund_ratio <= 0.0:
		return 0
	if refund_ratio >= 1.0:
		return p_quantity
	var value := float(p_quantity) * refund_ratio
	if value >= float(p_quantity):
		return p_quantity
	return mini(_round(value), p_quantity)


func _round(p_value: float) -> int:
	match rounding:
		Rounding.FLOOR:
			return int(floor(p_value))
		Rounding.CEIL:
			return int(ceil(p_value))
		_:
			return int(round(p_value))
