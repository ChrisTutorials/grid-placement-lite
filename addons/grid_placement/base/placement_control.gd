## Base class for UI controls that need Grid Building dependencies.
##
## Controls that read placement state, systems, settings, or loggers should
## extend this class or implement the same `resolve_placement_dependencies`
## method. [GridPlacementHost.bind_scene_consumers] calls it for scene consumers
## when the controller binds its session.
@abstract
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name PlacementControl
extends Control

## The host and session explicitly assigned by the scoped injector. UI controls
## use this pair for runtime commands; they never search the SceneTree.
var _placement_host: GridPlacementHost
var _placement_session: PlacementSession


## Override to receive injected dependencies from the session.
@abstract func resolve_placement_dependencies(p_container: PlacementSession) -> void


## Binds this control to one explicit host/session pair. The injector invokes
## this only for controls inside its injection scope, which prevents one
## player's UI from resolving another player's runtime in split-screen scenes.
func resolve_placement_runtime(
	p_host: GridPlacementHost,
	p_session: PlacementSession,
) -> void:
	_placement_host = p_host
	_placement_session = p_session


func get_placement_host() -> GridPlacementHost:
	return _placement_host if is_instance_valid(_placement_host) else null

