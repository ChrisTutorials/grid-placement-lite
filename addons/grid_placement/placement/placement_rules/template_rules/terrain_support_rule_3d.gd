## Keeps stacked blocks supported when a thin terrain paints over them. Painting
## ground over a block replaces that block; if another block rests on it, the
## upper block would float, so the paint is refused. A block with nothing above
## it can still be painted over. Author it on the thin terrain's rule list; the
## stack itself is owned by [TerrainStacking3D].
class_name TerrainSupportRule3D
extends TilePaintRule

@export var held_message: String = "A block at %s holds a block above it. Clear the stack first."


func supports_3d_terrain() -> bool:
	return true


func validate_cell(p_context: PlacementValidationContext) -> Array[String]:
	if p_context == null or not p_context.is_3d:
		return []
	var grid := p_context.target_map_3d
	if grid == null:
		return []
	var cell := p_context.cell_3d
	if TerrainStacking3D.holds_stack(grid, cell):
		return [held_message % str(cell)]
	return []
