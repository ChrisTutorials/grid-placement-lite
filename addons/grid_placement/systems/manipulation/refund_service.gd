## Scene-free refund service for the 5.1 refund contract (6.0.0-S).
##
## Replaces the removed 5.x [code]RefundSystem[/code] node. Owns the pure refund logic
## — resolve a container, compute refund amounts via [RefundCalculator], and
## apply them through the canonical id interface. No tree dependency.
##
## Embed in a [Refunder], wrap in a host service, or use standalone.
## The inner [code]_CalculatorRefunder[/code] adapter bridges this service into
## the [ManipulationState.refunders] array so the manipulation pipeline calls
## [method on_pre_demolish] during demolish.
class_name RefundService
extends RefCounted

## Fraction of the original cost returned on demolish (demo default: half).
var refund_ratio: float = 0.5

## Rounding policy for fractional refund amounts.
var rounding: RefundCalculator.Rounding = RefundCalculator.Rounding.ROUND

## Locates the materials container under the placement owner root (the same
## locator pattern the spend rules use). Bootstrap code can set
## [member container_override] directly instead.
var locator: NodeLocator

## Code-settable container override. When set, wins over [member locator].
var container_override: Node

## Adapter bridging the RefCounted service into the Node-based refunders array.
class _CalculatorRefunder:
	extends Refunder
	var service: RefundService

	func _init(p_service: RefundService) -> void:
		service = p_service

	func on_pre_demolish(_p_target: Manipulatable, _p_cost: BuildCost) -> bool:
		return false  # Veto-only during the pre window; see on_demolish_confirmed.

	func on_demolish_confirmed(_p_target: Manipulatable, p_cost: BuildCost) -> void:
		if is_instance_valid(service):
			service.refund(p_cost)

var _refunder: _CalculatorRefunder
var _manipulation_state: ManipulationState
var _targeting_state: GridTargetingState

## Wires the service to the required states and optional locator/override.
## Call [method register] after configuring to attach the refunder adapter
## to the manipulation pipeline.
func configure(
	p_manipulation_state: ManipulationState,
	p_targeting_state: GridTargetingState,
	p_locator: NodeLocator = null,
	p_container_override: Node = null
) -> void:
	_manipulation_state = p_manipulation_state
	_targeting_state = p_targeting_state
	locator = p_locator
	container_override = p_container_override

## Registers the refunder adapter on [member _manipulation_state].
## Safe to call multiple times; duplicate registration is skipped.
func register() -> void:
	if _manipulation_state == null:
		return
	if _refunder == null:
		_refunder = _CalculatorRefunder.new(self)
	if not _manipulation_state.refunders.has(_refunder):
		_manipulation_state.refunders.append(_refunder)

## Rebinds the service to a different [PlacementSession].
## This MUST be self-sufficient: a demolish on the new session must resolve
## its container correctly without requiring a follow-up [method configure]
## call from the host. Preserves [member locator] so [_resolve_container]
## walks under the new session's owner root automatically; clears
## [member container_override] (per-session Node, host must re-set).
func bind_session(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	# Adopt BOTH state surfaces. The refunder adapter reads service state
## directly; leaving manipulation_state stale means demolish on the new
## session would still hit the old session's ManipulationState pipeline.
	var old_manipulation := _manipulation_state
	# get_states() (not .states): a lazily-built session must still bind.
	# Reading the raw field would silently keep the OLD session's surfaces.
	var incoming := p_session.get_states()
	if incoming != null:
		if incoming.targeting != null:
			_targeting_state = incoming.targeting
		if incoming.manipulation != null:
			_manipulation_state = incoming.manipulation
	# Move the pipeline hookup with the bind: each session's demolish
	# pipeline only consults its OWN ManipulationState.refunders, so a
	# field-only rebind would leave the new session refunding nothing
	# while the old session keeps a stale hookup.
	if _refunder != null and _manipulation_state != old_manipulation:
		if old_manipulation != null:
			old_manipulation.refunders.erase(_refunder)
		if _manipulation_state != null and not _manipulation_state.refunders.has(_refunder):
			_manipulation_state.refunders.append(_refunder)
	# Per-session code-set container override is gone with the old session.
	container_override = null
	# locator is INTENTIONALLY preserved. _resolve_container drives
	# locator.locate_container(owner_root) on the NEW targeting state,
	# so refunds under the new session resolve correctly.

## Unregisters the refunder adapter. Call when the service is disposed.
func unregister() -> void:
	if _manipulation_state != null and _refunder != null:
		_manipulation_state.refunders.erase(_refunder)


## Releases retained state references owned by this service.
func dispose() -> void:
	unregister()
	if _refunder != null:
		_refunder.service = null
	_refunder = null
	_manipulation_state = null
	_targeting_state = null
	locator = null
	container_override = null

## Applies the refund for a resolved cost. Returns id -> amount applied.
## Always funnels through [RefundCalculator.apply_to] (even with a null
## container) so an undeliverable non-empty refund logs loudly there instead
## of dropping the player's money silently here.
func refund(p_cost: BuildCost) -> Dictionary[StringName, int]:
	if p_cost == null:
		return {}
	var calculator := RefundCalculator.new(refund_ratio, rounding)
	return calculator.apply_to(_resolve_container(), p_cost)

## Returns runtime configuration issues (empty when healthy).
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if container_override == null and locator == null:
		issues.append("RefundService requires a locator (or a code-set container_override) to find the materials container.")
	if _manipulation_state == null:
		issues.append("RefundService has no ManipulationState; was configure() called?")
	return issues

func _resolve_container() -> Node:
	if container_override != null and is_instance_valid(container_override):
		return container_override
	if locator == null:
		return null
	var owner_root: Node = _targeting_state.get_owner_root() if _targeting_state != null else null
	if owner_root == null:
		return null
	return locator.locate_container(owner_root)
