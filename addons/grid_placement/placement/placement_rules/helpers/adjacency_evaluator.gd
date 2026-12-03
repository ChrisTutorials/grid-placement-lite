## Shared logic for evaluating adjacency requirements across different rule domains.
class_name AdjacencyEvaluator
extends RefCounted

## Neighbor offsets shared by every adjacency rule, so the rules agree on what
## "left", "above", or "diagonal" means.
const HORIZONTAL_DIRS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT]
const VERTICAL_DIRS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN]
const DIAGONAL_DIRS: Array[Vector2i] = [
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1),
]

## Returns the offsets a rule counts: the four orthogonal neighbors, plus the
## four diagonals when [param p_include_diagonal] is on. Always a fresh array,
## so a caller may extend it.
static func neighbor_dirs(p_include_diagonal: bool) -> Array[Vector2i]:
	var dirs: Array[Vector2i] = []
	dirs.append_array(HORIZONTAL_DIRS)
	dirs.append_array(VERTICAL_DIRS)
	if p_include_diagonal:
		dirs.append_array(DIAGONAL_DIRS)
	return dirs

## Counts how many matching neighbors exist in the specified directions.
static func count_matching_neighbors_in_dirs(
	p_cell: Vector2i,
	p_batch_cells: Array[Vector2i],
	p_target_map: TileMapLayer,
	p_match_terrain: StringName,
	p_dirs: Array[Vector2i]
) -> int:
	var count := 0
	var neighbors := []
	for dir in p_dirs:
		neighbors.append(p_cell + dir)

	# Committed map cells satisfy adjacency, and so do batch mates: cells in
	# p_batch_cells represent the same in-flight paint operation (same
	# terrain), so counting them lets a drag-created wall block bootstrap
	# itself from empty space. Isolated single paints carry no mates and
	# still fail closed.
	for n in neighbors.duplicate():
		if n != p_cell and p_batch_cells.has(n):
			count += 1
			neighbors.erase(n)
	if p_target_map:
		var resolved_terrain_set := -1
		var resolved_terrain := -1

		if not p_match_terrain.is_empty():
			var resolved := TerrainTilePainter.resolve_terrain_by_name(p_target_map.tile_set, p_match_terrain)
			if resolved != null:
				resolved_terrain_set = resolved.terrain_set
				resolved_terrain = resolved.terrain

		for n in neighbors:
			var tile_data := p_target_map.get_cell_tile_data(n)
			if not tile_data:
				continue

			if resolved_terrain_set != -1:
				if tile_data.terrain_set == resolved_terrain_set and tile_data.terrain == resolved_terrain:
					count += 1
			else:
				# If no specific terrain to match, any non-empty cell counts
				count += 1

	return count
