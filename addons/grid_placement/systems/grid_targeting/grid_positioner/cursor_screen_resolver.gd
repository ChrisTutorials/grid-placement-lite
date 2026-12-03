class_name CursorScreenResolver
extends RefCounted


## Resolves cursor screen positions. Tests can inject a Callable while runtime
## falls back to the active viewport mouse position. A null viewport reads as
## Vector2.ZERO (off-tree callers fail closed instead of faulting).
func get_screen_position(p_viewport: Viewport, p_cursor_source: Callable) -> Vector2:
	if p_viewport == null:
		return Vector2.ZERO
	if p_cursor_source.is_valid():
		var result := p_cursor_source.call()
		if result != null:
			return result as Vector2
	return p_viewport.get_mouse_position()
