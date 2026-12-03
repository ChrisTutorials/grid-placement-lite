## Adapter/contract interface for the brush lifecycle (6.0.0-S).
##
## 6.0.0-210/211: the host and the service group must NOT hold a concrete
## [BrushCoordinator] reference when running in 3D mode (a 2D-only
## component), but the 2D brush flow remains unchanged when the contract
## IS satisfied. Concrete implementations override [method supported_dimensions]
## to declare 2D-only or 2D+3D capability. The factory refuses to wire a
## 2D-only brush into a 3D group rather than crashing at runtime.
class_name BrushServiceContract
extends RefCounted

## Capability flag for 2D brush support. Always 0 for 3D-only impls.
const DIMENSION_2D: int = 1 << 0

## Bitmask of supported dimensions for this brush implementation.
func supported_dimensions() -> int:
	return 0

## Wires the brush service to runtime state and the (capability-gated)
## terrain service. Implementations MUST gate their 2D-specific setup
## behind [method supported_dimensions] returning DIMENSION_2D.
func configure(p_states: PlacementStates, p_terrain_service: TerrainServiceContract) -> void:
	PlacementLogger.error("BrushServiceContract: configure() not implemented")

## Rebinds [PlacementStates] on multi-session dispatch.
func set_states(p_states: PlacementStates) -> void:
	PlacementLogger.error("BrushServiceContract: set_states() not implemented")

## Returns diagnostics for the host diagnostics panel.
func get_runtime_issues() -> Array[String]:
	return []
