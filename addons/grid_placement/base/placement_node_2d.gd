## 2D variant of `PlacementNode` providing a common base for Scene2D plugin nodes.
##
## Use this base for Node2D-derived components that are part of plugin systems, so
## they receive consistent DI and lifecycle behavior expected across the project.
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name PlacementNode2D
extends Node2D




func resolve_placement_dependencies(p_container : PlacementSession) -> void:
	PlacementLogger.warn("Abstract function. Implement in inheriting script.")


func resolve_placement_runtime(p_host: GridPlacementHost, p_session: PlacementSession) -> void:
	pass
