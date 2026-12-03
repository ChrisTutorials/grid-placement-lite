## Routes a resolved [enum PlacementInputHandler.InputIntent] to its handler.
##
## Extracted from GridPlacementHost (#1472). [method GridPlacementHost.
## _match_dispatch] owned a 70-line match that was pure intent-to-handler
## routing; the order-sensitive parts around it — the non-emitting reset, the
## dependency-flag heal, and the physics-window deferral — stay in the host
## because they own scheduler interaction, not routing.
##
## This router owns only the mapping and the handler table. It holds no
## session state: the acting session is an argument, and the handlers are
## closures the host wires, so no host private is reached from here.
##
## Every handler takes the same arguments — the acting session and whether
## terrain work should be deferred to the physics frame — so [method route]
## dispatches a uniform call and the host binds each intent's own constants in
## its closure.
##
## Dispatch contract (preserved from the original match):
##   - The first matching entry wins; each intent maps to exactly one handler.
##   - An unmapped intent is a routing outcome, reported as false rather than
##     silently ignored, so an intent added to the input handler without a
##     route cannot disappear.
extends RefCounted

## Per-intent handler. Signature: (PlacementSession, bool) -> void.
var _handlers: Dictionary = {}


func _init(p_handlers: Dictionary = {}) -> void:
	for intent: int in p_handlers:
		_handlers[intent] = p_handlers[intent]


## True when [param p_intent] has a routed handler.
func has(p_intent: int) -> bool:
	return _handlers.has(p_intent)


## Routes [param p_intent]. Returns false when no handler is mapped, which
## the host turns into an unhandled-intent report.
func route(
	p_intent: int,
	p_session: PlacementSession,
	p_defer_to_physics: bool,
) -> bool:
	var handler: Callable = _handlers.get(p_intent, Callable())
	if not handler.is_valid():
		return false
	handler.call(p_session, p_defer_to_physics)
	return true
