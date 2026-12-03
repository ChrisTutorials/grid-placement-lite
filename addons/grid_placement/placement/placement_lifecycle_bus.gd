## Plugin-owned signal bus for versioned placement lifecycle results.
##
## Grid Placement owns placement identity, geometry, occupancy, committed
## records, save/restore, and the typed [PlacementLifecycleResult]. This bus is
## the single emission point a host exposes so consumers (other hosts, telemetry,
## and external game integrations) can observe lifecycle results without Grid
## Placement interpreting any consumer-owned identity. See
## [code]placement/PLACEMENT_LIFECYCLE_CONTRACT.md[/code].
##
## The bus is additive 6.0 surface: it never changes dispatch behavior, and
## emitting a result never mutates plugin or consumer state. Consumers connect
## to [signal lifecycle_result_emitted] and translate the result into their own
## envelope (mirroring the established plugin-bus pattern: one typed signal
## subscribers observe).
class_name PlacementLifecycleBus
extends RefCounted

## Emitted whenever the host records a [HostDispatchResult] that carries a
## non-null [PlacementLifecycleResult]. Fires once per recorded dispatch,
## including rejected, cancelled, and restored outcomes.
signal lifecycle_result_emitted(result: PlacementLifecycleResult)

## Emit a lifecycle result to all connected consumers. No-op for a null result.
## Safe to call from the host's dispatch-result setter so every recorded
## dispatch funnels through one emission point.
func emit_result(p_result: PlacementLifecycleResult) -> void:
	if p_result == null:
		return
	lifecycle_result_emitted.emit(p_result)
