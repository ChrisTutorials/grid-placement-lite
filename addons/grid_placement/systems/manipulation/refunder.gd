## Base class for consumers who want to inspect / veto a demolish at
## [signal ManipulationState.pre_demolish] time (5.1.0-D refund contract).
##
## Register instances on [member ManipulationState.refunders]; each one is
## called with the live [Manipulatable] and the [BuildCost] stamped at
## placement time (or [code]null[/code] when nothing was stamped). Implement
## [method on_pre_demolish] and return [code]true[/code] to veto the demolition.
##
## [b]Authority contract:[/b] [method on_pre_demolish] is veto-only. Apply
## refunds, resource grants, or other game-world consequences from
## [method on_demolish_confirmed], which runs after the demolish is FINISHED
## and after every registered refunder has had its veto chance. Applying
## consequences from [method on_pre_demolish] can grant a refund for a demolish
## a later refunder vetoes.
class_name Refunder
extends RefCounted

## Called after demolish validation passes and before [code]queue_free[/code].
## [param p_cost] is the [BuildCost] read from the target's metadata via
## [constant BuildCost.META_KEY], or [code]null[/code] when no cost was stamped.
## Return [code]true[/code] to veto. The default implementation is a no-op.
func on_pre_demolish(_p_target: Manipulatable, _p_cost: BuildCost) -> bool:
	return false


## Called after a demolish reaches [enum PlacementEnums.Status.FINISHED],
## i.e. after the veto window closed and the world change was applied. Apply
## refund side effects here. [param p_target] may be null for terrain demolish.
## The default implementation is a no-op.
func on_demolish_confirmed(_p_target: Manipulatable, _p_cost: BuildCost) -> void:
	pass
