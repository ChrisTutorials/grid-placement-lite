## Base class for things that can be placed: objects and terrains.
##
## Do not create this directly. Use [ScenePlacementEntry] for objects or
## [TilePlacementEntry] for terrains.
@abstract
class_name PlacementEntry
extends PlacementResource

@export_group("Identity")
## Icon shown in the UI.
@export var icon: Texture2D

## Stable id for save files and for referring to this entry from your own
## systems. Keep it unchanged once it is in use.
@export var id: StringName

@export_group("Rules")
## Rules checked only for this entry. For a [TilePlacementEntry], use
## [TilePaintRule]s.
@export var placement_rules: Array[PlacementRule] = []

## When on, the base rules and profile rules are skipped and only
## [member placement_rules] are checked.
@export var ignore_base_rules: bool = false

## Returns the human-readable display name for UI/editor purposes.
## Subclasses override to provide type-specific logic.
func get_display_name() -> StringName:
	return get_debug_identifier()

