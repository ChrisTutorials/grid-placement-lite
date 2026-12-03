## Settings for placing objects and painting terrain: the preview, drag
## placement, and terrain brush limits.
class_name PlacementSettings
extends PlacementResource

## Bulk previews revalidate external physics/rule changes periodically.
const DRAG_PREVIEW_REFRESH_INTERVAL_TICKS := 30

@export_group("Shared - Preview")
## Class names of scripts kept on the placement preview. Every other script is
## removed from the preview so it does not run game logic.
@export var preview_kept_script_types : Array[String] = ["Manipulatable"]

## Adds a [SceneEntryInstance] to every placed object, recording which entry
## it came from so it can be rebuilt when a level loads.[br][br]
## [b]Note:[/b] it stores the entry's file path. If you move or rename entry
## files, saved objects lose the link; look entries up by
## [member PlacementEntry.id] instead if your files move often.
@export var add_entry_instance = true

## Z index of the placement preview. Keep it above
## [member indicator_z_index] so the preview draws over the tile indicators.
@export var preview_instance_z_index = 200 :
	set(value):
		preview_instance_z_index = value

## Z index of the tile indicators. Keep it below
## [member preview_instance_z_index] so they draw under the preview.
@export var indicator_z_index: int = 150

## Where on the targeted 2D cell objects are placed, for entries set to
## INHERIT. See [enum ScenePlacementEntry.CellAnchorMode].
@export var default_cell_anchor_mode: ScenePlacementEntry.CellAnchorMode = \
	ScenePlacementEntry.CellAnchorMode.CELL_CENTER

## Effective 2D cell anchor for [param p_entry]: its explicit mode wins, INHERIT
## falls back to [member default_cell_anchor_mode] from [param p_settings], and
## CELL_CENTER applies when there are no settings. The one place this rule is written.
static func resolve_cell_anchor(
	p_entry: ScenePlacementEntry,
	p_settings: PlacementSettings,
) -> ScenePlacementEntry.CellAnchorMode:
	if p_entry != null and p_entry.cell_anchor_mode != ScenePlacementEntry.CellAnchorMode.INHERIT:
		return p_entry.cell_anchor_mode
	if p_settings != null:
		return p_settings.default_cell_anchor_mode
	return ScenePlacementEntry.CellAnchorMode.CELL_CENTER

## How a line or rectangle drag of objects is previewed.
enum DragGhostStyle {
	## A tile-shaped marker on each cell where an object will be placed.
	PER_OBJECT_MARKERS,
	## Only the outline of the line or rectangle being dragged.
	SPAN_LINES,
	## A see-through copy of the object on each cell.
	OBJECT_GHOSTS,
}
## How a line or rectangle drag of objects is previewed. See
## [enum DragGhostStyle].
@export var drag_ghost_style: DragGhostStyle = DragGhostStyle.PER_OBJECT_MARKERS

## Optional marker texture for PER_OBJECT_MARKERS, stretched to one tile.
## Leave empty to draw the map's tile shape.
@export var drag_marker_texture: Texture2D

@export_group("Shared - Terrain Brush")
## Rules checked whenever any terrain is painted.
@export var base_tile_paint_rules: Array[TilePaintRule] = []

## When on, terrain can only be painted over cells that already have a tile.
## When off (default), painting empty space adds new cells.
@export var terrain_paint_requires_existing_cell: bool = false

## Most cells one terrain brush stroke (line, rectangle, or flood fill) can
## paint. Keeps large drags from stalling the game. Cannot be set above
## [constant BrushShapeGenerator.MAX_BRUSH_CELLS].
@export var max_terrain_brush_cells: int = BrushShapeGenerator.DEFAULT_BRUSH_CELLS:
	set(value):
		max_terrain_brush_cells = clampi(value, 1, BrushShapeGenerator.MAX_BRUSH_CELLS)

## Most tiles one object drag can fill. The number of objects placed is this
## divided by the object's size in tiles (at least 1), so dragging large
## objects stays responsive. The preview shows only what will be placed.
@export var max_object_drag_placements: int = BrushShapeGenerator.DEFAULT_OBJECT_DRAG_PLACEMENTS:
	set(value):
		max_object_drag_placements = clampi(value, 1, BrushShapeGenerator.MAX_BRUSH_CELLS)

@export_group("Shared - Preview Script")
## Script added to the root of the placement preview after its other scripts
## are removed. Does not replace a script that was kept.
@export var preview_root_script : Script = load("res://addons/grid_placement/components/building_node.gd")
