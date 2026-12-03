## Centralized enums used across the Grid Building plugin.
##
## Collects shared enum types (modes, actions, statuses, tile types) used by systems, UI, and tests.
class_name PlacementEnums

## Defines what building operation is being performed.
## Values are explicit so saved scenes keep their meaning; 2 was the BUILD
## alias of PLACE, removed in 6.2.
enum Mode {
	OFF = 0, ## Building systems are offline
	INFO = 1, ## Targeting objects for information purposes only
	MOVE = 3, ## Changing Position, Rotation, or Size of Existing Objects
	DEMOLISH = 4, ## Destroying destructible objects from the scene
	PLACE = 5, ## Objects currently being placed
}

## Actions that can be taken within the placement system.
## Values are explicit so stored reports keep their meaning; 0 was the BUILD
## alias of PLACE, removed in 6.2.
enum Action {
	MOVE = 1, ## Move object to new location
	ROTATE = 2, ## Rotate object left or right
	FLIP_H = 3, ## Flip horizontally
	FLIP_V = 4, ## Flip vertically
	DEMOLISH = 5, ## Destroy a scene object
	PLACE = 6, ## Place object in location
}

## Axis a flip transform was applied along. Discriminator for the single
## [signal ManipulationParent.flipped] signal so consumers connect once and
## branch on the axis instead of wiring two separate signals.
enum FlipAxis {
	HORIZONTAL, ## Mirrored across the vertical axis (scale.x *= -1)
	VERTICAL, ## Mirrored across the horizontal axis (scale.y *= -1)
}

## Type of placement operation being performed
## PlacementType is the canonical name (5.1+)
enum PlacementType {
	SINGLE, ## Single click/confirmation placement
	DRAG, ## Continuous drag-placement across multiple tiles
	TERRAIN, ## Terrain-aware tile placement into a TileMapLayer
	AREA = 4, ## Bulk shape-commit reporting: per-item events plus one summary (3 was DECORATION, removed in 6.2)
}

## Placement tools available to object categories and scene_entries.
## SINGLE is the default fallback for all objects. Larger brush shapes
## (LINE, RECTANGLE_FILL, FLOOD_FILL) are opt-in per category/scene_entry.
enum ObjectTool {
	SINGLE, ## Single-cell placement (default, always available)
	LINE, ## Line of cells between two endpoints
	RECTANGLE_FILL, ## Filled rectangle between two corners
	RECTANGLE_OUTLINE, ## Outline/perimeter of a rectangle
	FLOOD_FILL, ## Flood-fill connected cells matching a predicate
}

## How a [ScenePlacementEntry]'s tool list interacts with its categories' tool lists.
enum ToolOverrideMode {
	INHERIT, ## Use exactly what the categories provide (default)
	REPLACE, ## Ignore categories; use only the scene_entry's list
	ADD, ## Categories' tools + scene_entry's additions
	REMOVE, ## Categories' tools - scene_entry's removals
}

## Status for a build / manipulation action
enum Status {CREATED, STARTED, FAILED, FINISHED, CANCELED} # Data for action has been created  # Action has been started and is running  # Action failed to execute. Some actions can continue to attempt to finish after initial failing.  # Action has finished executing successfully,  # Action was manually canceled before finishing execution

## Projection methods for screen to world conversion
enum ProjectionMethod {UNPROJECT, SCREEN_TO_WORLD, CAMERA_INVERSE, EVENT_GLOBAL, EVENT_POS}

## Manual recenter targets for GridPositioner2D input actions
enum CenteringMode {CENTER_ON_SCREEN, CENTER_ON_MOUSE} ## Center on the middle of the active viewport  ## Center on the current mouse cursor position

## True when the mode represents active placement.
static func is_placement_mode(p_mode: Mode) -> bool:
	return p_mode == Mode.PLACE

## Convert Mode enum to a stable string for diagnostics and UI
static func mode_to_string(mode: Mode) -> String:
	match mode:
		Mode.OFF:
			return "OFF"
		Mode.INFO:
			return "INFO"
		Mode.MOVE:
			return "MOVE"
		Mode.DEMOLISH:
			return "DEMOLISH"
		Mode.PLACE:
			return "PLACE"
		_:
			return str(int(mode))

## Convert ProjectionMethod enum to string
static func projection_method_to_string(method: ProjectionMethod) -> String:
	match method:
		ProjectionMethod.UNPROJECT:
			return "unproject_position"
		ProjectionMethod.SCREEN_TO_WORLD:
			return "screen_to_world"
		ProjectionMethod.CAMERA_INVERSE:
			return "camera_inverse"
		ProjectionMethod.EVENT_GLOBAL:
			return "event.global_position"
		ProjectionMethod.EVENT_POS:
			return "event.position"
		_:
			return str(int(method))

## Coordinate mode for placement targeting.
## GRID snaps to cell centers (default). SMOOTH uses exact world positions.
enum PlacementCoordinateMode {
	GRID,   ## Cell-based targeting (default, existing behavior)
	SMOOTH, ## Exact world-position targeting (free placement)
}

## Metadata keys used by PlacementSession / PlacementStates / preview
## factories to attach information to scene-tree nodes via
## [code]Node.set_meta()[/code]. Centralizing the keys here is the
## single source of truth for cross-module meta key usage.
class PlacementMeta:
	## Marks a node as a placement preview (terrain preview, drag
	## preview, indicator preview, etc.). Read by the demo world loader
	## to skip preview nodes during save/load and by indicator
	## cleanup paths to free preview-owned collision shapes.
	const PREVIEW := "gb_preview"
