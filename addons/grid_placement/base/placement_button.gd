## Placement consumer contract for Button-derived scene controls.
##
## Button cannot inherit [PlacementControl] while keeping Button-only members
## (`pressed`, `toggle_mode`, `button_pressed`), so this base carries the same
## typed dependency/runtime pair for buttons bound by
## [GridPlacementHost.bind_scene_consumers].
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
@abstract
class_name PlacementButton
extends Button


## Override to receive injected dependencies from the session.
@abstract func resolve_placement_dependencies(p_container: PlacementSession) -> void


## Binds this button to one explicit host/session pair. No-op by default.
func resolve_placement_runtime(p_host: GridPlacementHost, p_session: PlacementSession) -> void:
	pass
