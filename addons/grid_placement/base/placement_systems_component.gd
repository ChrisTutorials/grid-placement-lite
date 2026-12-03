## Base category for a Node class that serves as a dependency injectable child bound by the host.
@abstract
class_name PlacementSystemsComponent
extends Node

@abstract func resolve_placement_dependencies(p_container: PlacementSession) -> void

## Binds this component to one explicit host/session pair. No-op by default.
func resolve_placement_runtime(p_host: GridPlacementHost, p_session: PlacementSession) -> void:
	pass
