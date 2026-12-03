## Typed dependency callbacks for [DragService].
##
## Replaces raw [Callable] members so the compiler catches signature
## mismatches at compile time instead of relying on runtime
## [method Callable.is_valid] guards. The host passes three closures with
## stable signatures; this class documents that contract in one place.
class_name DragServiceDependencies
extends RefCounted

## Returns true when a scene_entry is selected for the active session.
var has_selected_entry: Callable  ## () -> bool

## Returns the current brush shape for the active session (or -1 if none).
var get_brush_shape: Callable  ## () -> int

## Dispatches an object placement build for the active session.
var try_build: Callable  ## (PlacementEnums.PlacementType) -> void


func _init(
	p_has_selected_entry: Callable = Callable(),
	p_get_brush_shape: Callable = Callable(),
	p_try_build: Callable = Callable(),
) -> void:
	has_selected_entry = p_has_selected_entry
	get_brush_shape = p_get_brush_shape
	try_build = p_try_build


## Returns true when all required callbacks are wired.
func is_valid() -> bool:
	return has_selected_entry.is_valid() \
		and get_brush_shape.is_valid() \
		and try_build.is_valid()
