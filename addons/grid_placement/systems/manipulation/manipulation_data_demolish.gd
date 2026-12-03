## Specialized [ManipulationData] for the DEMOLISH action.
##
## Carries a live [Manipulatable] reference for pre-destroy inspection and exposes
## a [method veto] hook that listeners can call from the [signal ManipulationState.pre_demolish]
## callback to cancel the demolition. The base [member ManipulationData.target] is
## also populated (it was historically [code]null[/code] on the demolish path) so
## existing consumers that walk the data shape don't have to special-case demolish.
##
## Lifecycle (5.1.0-C):
## [codeblock]
## try_demolish:
##     status = STARTED
##     emit pre_demolish(data)   # listeners may call data.veto()
##     if data.vetoed:
##         status = CANCELED
##         return
##     root.queue_free()
##     status = FINISHED
## [/codeblock]
class_name DemolishData
extends ManipulationData

## Live [Manipulatable] that will be destroyed if no listener vetoes.
## This is the same reference that flows through [member ManipulationData.source]
## but exposed explicitly on the demolish data so listeners can read it without
## walking the data shape.
var demolish_target: Manipulatable

func _init(
	p_manipulator: Node,
	p_source: Manipulatable,
	p_target: Manipulatable,
	p_action: PlacementEnums.Action,
):
	super(p_manipulator, p_source, p_target, p_action)
	demolish_target = p_target
