## Decides whether a pointer press lands on UI and must not become a world click.
##
## Production positioners raycast in _input, which runs before the GUI
## consumes the event; without this check a catalog click whose ray hits a
## cell would emit a world click (spurious placement plus action-log failure
## lines). The live answer comes from the viewport hover state. Games whose
## UI never drives viewport hover inject a custom policy, and headless tests
## (hover needs a display) inject a stub.
class_name PositionerUIPolicy
extends RefCounted


## True when the pointer is over a GUI control in [param p_viewport].
## A null viewport reads as open viewport, never as UI.
func is_over_ui(p_viewport: Viewport) -> bool:
	return p_viewport != null and p_viewport.gui_get_hovered_control() != null
