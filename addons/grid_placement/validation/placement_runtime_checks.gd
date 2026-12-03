## Extra setup checks that report problems while the game runs.
class_name PlacementRuntimeChecks
extends Resource

## Reports a problem when the cursor's viewport has no active [Camera2D].
@export var camera_2d: bool = true
