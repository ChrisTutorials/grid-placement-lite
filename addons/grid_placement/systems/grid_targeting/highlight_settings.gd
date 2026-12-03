## Colors used to tint objects in each mode, such as the build preview and
## valid or invalid move and demolish targets.
class_name HighlightSettings
extends PlacementResource

@export_group("Preview & Info")
## Tint of the build preview, so it reads as a preview rather than a real
## object.
@export var build_preview_color: Color = Color(.6, .6, 1, 0.8)

## Tint of the hovered object in info mode.
@export var info_hover_color: Color = Color(0.6, 0.7, 0.7, 0.85)

@export_group("Move")
## Tint of a hovered object that can be moved.
@export var move_valid_color = Color(.2, 1, 0.2, 1)

## Tint of a hovered object that cannot be moved.
@export var move_invalid_color = Color(1, 0.2, 0.2, 1)

## Tint of the object while it is being moved.
@export var active_manipulation_color = Color(0.2, 0.2, 1.0, 0.7)

@export_group("Demolish & Reset")
## Tint of an object that can be demolished (hover target, box victim). One
## pair, read by both dimensions: 2D modulates the sprite with it, 3D overlays
## it at a fixed alpha. Softer than the move pair on purpose — a box can tint a
## dozen objects at once, and a fully saturated green or red over a whole
## building reads as an error state rather than as feedback.
@export var demolish_valid_color = Color(0.45, 1, 0.5, 1)

## Tint of an object that cannot be demolished, and of a box victim the
## release would refuse.
@export var demolish_invalid_color = Color(1, 0.45, 0.45, 1)

## Color objects go back to when they are no longer highlighted.
@export var reset_color = Color.WHITE

@export_group("3D Overlay")
## How strongly a mode color is laid over a 3D mesh, as the overlay's alpha.
## The overlay is the only 3D tint mechanism, so this is its strength knob; 2D
## modulates the sprite with the color instead and ignores it. A color's own
## alpha multiplies into it, so a project can fade one mode on its own.
@export_range(0.0, 1.0, 0.01) var overlay_alpha: float = 0.25
