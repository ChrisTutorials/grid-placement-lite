## Context object carrying all necessary data for placement validation.
## Supports both object-based (via indicators) and terrain-based (via cells) validation.
class_name PlacementValidationContext
extends RefCounted

enum ActionType {
	NONE,
	PLACE_OBJECT,
	PAINT_TILE
}

## The type of action being validated.
var action_type: ActionType = ActionType.NONE

## The cell being validated.
var cell: Vector2i

## The 3D cell being validated. Set only by [method for_terrain_3d]; the
## 2D [member cell] stays at its default so 2D-only rules never observe a
## 3D paint through a 2D coordinate.
var cell_3d: Vector3i

## The terrain name (if in PAINT_TILE mode).
var terrain_name: StringName

## The scene_entry resource (if in PLACE_OBJECT mode).
var scene_entry: ScenePlacementEntry

## All cells currently being placed/previewed (for adjacency checks in a brush).
## Also known as batch cells.
var preview_cells: Array[Vector2i]

## 3D batch cells for multi-cell 3D terrain validation. Set only by
## [method for_terrain_3d].
var preview_cells_3d: Array[Vector3i]

## The indicator being validated (if in PLACE_OBJECT mode).
var indicator: RuleCheckIndicator2D

## The target TileMapLayer.
var target_map: TileMapLayer

## The target GridMap for 3D terrain validation. Set only by
## [method for_terrain_3d].
var target_map_3d: GridMap

## True when this context describes a 3D terrain paint. The validation
## pipeline runs only rules that opt into 3D (see
## [method TilePaintRule.supports_3d_terrain]) so 2D-only rules never
## observe 3D coordinates they cannot interpret.
var is_3d: bool = false

## Reference to the targeting state for occupancy and collision queries.
var targeting_state: GridTargetingState

## Optional game-owned provider for placement-relevant world/physics facts.
## Grid Placement consumes this abstraction but does not own the backend (Godot
## Physics, Avian 2D, custom simulation, etc.).
## The committed-world registry for this context, when one is reachable. Rules
## that need "is a placed object here?" ask this instead of a physics query: it
## is the authority, and unlike the physics space it answers before the world's
## first step (#1886).
var world_registry_2d: PlacementWorldRegistry
var world_facts_provider_2d: PlacementWorldFactsProvider2D

## Per-batch scratch cache shared across every cell context in one multi-cell
## validation pass (line/rect/outline/flood). Rules memoize expensive,
## cell-independent resolutions here (e.g. a terrain's collision polygons) so a
## batch resolves them once instead of once per cell. Empty for single-cell
## validation. Lifetime = one batch; never global static state.
var shared_cache: Dictionary = {}

## Factory for terrain-based context.
static func for_terrain(
	p_cell: Vector2i,
	p_terrain: StringName,
	p_preview_cells: Array[Vector2i],
	p_map: TileMapLayer,
	p_gts: GridTargetingState = null,
	p_world_facts_provider_2d: PlacementWorldFactsProvider2D = null,
	p_world_registry: PlacementWorldRegistry = null
) -> PlacementValidationContext:
	var ctx := PlacementValidationContext.new()
	ctx.action_type = ActionType.PAINT_TILE
	ctx.cell = p_cell
	ctx.terrain_name = p_terrain
	ctx.preview_cells = p_preview_cells
	ctx.target_map = p_map
	ctx.targeting_state = p_gts
	ctx.world_facts_provider_2d = p_world_facts_provider_2d
	ctx.world_registry_2d = p_world_registry
	return ctx

## Factory for 3D terrain-based context. The plugin owns no game rules
## about how terrains behave; it only carries the 3D paint coordinates so
## game-authored rules can evaluate them. Rules run on a 3D paint only
## when they opt in via [method TilePaintRule.supports_3d_terrain].
static func for_terrain_3d(
	p_cell: Vector3i,
	p_terrain: StringName,
	p_preview_cells: Array[Vector3i],
	p_map: GridMap,
	p_gts: GridTargetingState = null
) -> PlacementValidationContext:
	var ctx := PlacementValidationContext.new()
	ctx.action_type = ActionType.PAINT_TILE
	ctx.is_3d = true
	ctx.cell_3d = p_cell
	ctx.terrain_name = p_terrain
	ctx.preview_cells_3d = p_preview_cells
	ctx.target_map_3d = p_map
	ctx.targeting_state = p_gts
	return ctx

## Factory for object-based context.
static func for_object(
	p_indicator: RuleCheckIndicator2D,
	p_entry: ScenePlacementEntry,
	p_map: TileMapLayer,
	p_gts: GridTargetingState = null,
	p_world_facts_provider_2d: PlacementWorldFactsProvider2D = null
) -> PlacementValidationContext:
	var ctx := PlacementValidationContext.new()
	ctx.action_type = ActionType.PLACE_OBJECT
	ctx.indicator = p_indicator
	ctx.scene_entry = p_entry
	ctx.target_map = p_map
	ctx.targeting_state = p_gts
	ctx.world_facts_provider_2d = p_world_facts_provider_2d
	if p_indicator:
		ctx.cell = p_indicator.get_tile_position(p_map)
	return ctx
