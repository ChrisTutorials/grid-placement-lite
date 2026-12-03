## Screen-space marquee for the object demolish box.
##
## Owned by [GridPlacementHost] (preloaded there, same seam as
## host_manipulation_dispatch): the host sets [member box_rect] while a
## box is active and hides the node otherwise. Input-transparent
## (MOUSE_FILTER_IGNORE) so the marquee never eats the release that
## commits the deletion. Viewport-pixel coordinates, matching
## [method Viewport.get_mouse_position].
extends Control

## Normalized marquee rect in viewport pixels.
var box_rect: Rect2 = Rect2()

const _FILL := Color(1.0, 0.2, 0.2, 0.08)
const _OUTLINE := Color(1.0, 0.25, 0.25, 0.9)
const _OUTLINE_WIDTH := 2.0
## Thickness a flat drag is drawn at: a zero-height or zero-width box still has
## to show the sweep that is about to delete, or the player sees nothing while
## the gesture is armed.
const _FLAT_DRAW_PX := 2.0


## True when the sweep is worth drawing: any travel at all. A press with no
## travel is a click, and a click is not a box.
func has_box_to_draw() -> bool:
	return box_rect.size.x > 0.0 or box_rect.size.y > 0.0


func _draw() -> void:
	if not has_box_to_draw():
		return
	var shown := box_rect
	shown.size = shown.size.max(Vector2(_FLAT_DRAW_PX, _FLAT_DRAW_PX))
	draw_rect(shown, _FILL, true)
	draw_rect(shown, _OUTLINE, false, _OUTLINE_WIDTH)
