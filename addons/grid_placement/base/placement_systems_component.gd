## Base category for a Node class that serves as a dependency injectable child bound by the host.
@abstract
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name PlacementSystemsComponent
extends Node

## Binds this component to the session. No-op by default; override to pull
## the states/contexts this component needs.
func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	pass

## Binds this component to one explicit host/session pair. No-op by default.
func resolve_placement_runtime(p_host: GridPlacementHost, p_session: PlacementSession) -> void:
	pass
