## Adapter/contract interface for the grid targeting service (6.0.0-S).
##
## 6.0.0-211: a 3D group gets [GridTargetingService3D], a 2D group gets
## the 2D base class. Both satisfy this contract so the host stops
## branching on concrete type. The 3D variant takes a different
## configure_for_3d() signature (no path_manager) and the group dispatches it
## using [method configure_for_3d] / [method configure_for_2d] on the
## concrete adapter; the host only sees the contract surface.
class_name TargetingServiceContract
extends RefCounted

## Bitmask of dimensions this targeting implementation supports.
func supported_dimensions() -> int:
	return 0

## 2D configure signature: includes path_manager.
func configure_for_2d(
	p_targeting_state: GridTargetingState,
	p_targeting_settings: GridTargetingSettings,
	p_mode_state: ModeState,
	p_path_manager: PlacementAStarPathManager,
) -> void:
	PlacementLogger.error("TargetingServiceContract: configure_for_2d() not implemented on " + str(self))

## 3D configure signature: no path_manager.
func configure_for_3d(
	p_targeting_state: GridTargetingState,
	p_targeting_settings: GridTargetingSettings,
	p_mode_state: ModeState,
) -> void:
	PlacementLogger.error("TargetingServiceContract: configure_for_3d() not implemented on " + str(self))

## Aggregates any runtime issues. Optional; default empty.
func get_runtime_issues() -> Array[String]:
	return []
