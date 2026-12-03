## Terrain rule: blocks painting where the terrain's tile collision would
## overlap something. On feature layers (such as fences), also blocks painting
## over placed objects.
class_name TilePaintCollisionRule
extends TilePaintRule

## Message shown when the rule fails. [code]%s[/code] is replaced with the cell.
@export var error_message: String = "Terrain paint is blocked by a collision at cell %s."

func validate_cell(p_context: PlacementValidationContext) -> Array[String]:
	if p_context == null:
		return ["TilePaintCollisionRule: validation context is missing."]
	if p_context.action_type != PlacementValidationContext.ActionType.PAINT_TILE:
		return []

	if p_context.target_map == null:
		return ["TilePaintCollisionRule: target_map is missing."]

	# Resolve the terrain's collision polygons ONCE per batch and reuse them for
	# every cell. Scanning the whole TileSet per cell is what made multi-cell
	# paints (line/rect/outline/flood) lag; the per-batch shared_cache collapses
	# that to a single scan. Falls back to a local resolve for single-cell calls.
	var cache_key := "tile_paint_collision_polys:%s" % p_context.terrain_name
	var polys: Array
	if p_context.shared_cache.has(cache_key):
		polys = p_context.shared_cache[cache_key]
	else:
		polys = TerrainPlacementService2D.resolve_terrain_collision_polygons(
			p_context.target_map, p_context.terrain_name)
		p_context.shared_cache[cache_key] = polys

	if TerrainPlacementService2D.cell_collides_with_polygons(
		p_context.target_map, p_context.cell, polys, p_context.targeting_state):
		return [error_message % str(p_context.cell)]

	# Feature terrains such as fences usually have no TileSet collision
	# polygons, so the check above cannot see a placed object already occupying
	# the cell. Ground terrain deliberately remains paintable underneath objects;
	# only a routed feature layer (different from the targeting state's base map)
	# performs this placed-object overlap query.
	if _feature_cell_overlaps_placed_object(p_context):
		return [error_message % str(p_context.cell)]

	return []


## True when the committed world already books a placed object over this cell.
## [param p_exclude_root] keeps the piece being manipulated from blocking itself.
func _registry_blocks_cell(p_context: PlacementValidationContext) -> bool:
	var registry: PlacementWorldRegistry = p_context.world_registry_2d
	if registry == null:
		return false
	var map := p_context.target_map
	if map.tile_set == null:
		return false
	# The exact tile collision shape is not needed here: the registry records the
	# cell rect a placed piece occupies, and this fallback only runs on the frame
	# before the world can be queried at all.
	var size := Vector2(map.tile_set.tile_size)
	var centre := map.to_global(map.map_to_local(p_context.cell))
	var rect := Rect2(centre - size * 0.5, size)
	var targeting := p_context.targeting_state
	var exclude: Node2D = targeting.target as Node2D if targeting != null else null
	return registry.find_conflict_2d(rect, exclude) != null


func _feature_cell_overlaps_placed_object(p_context: PlacementValidationContext) -> bool:
	var targeting := p_context.targeting_state
	if targeting == null or targeting.target_map == null:
		return false
	if p_context.target_map == targeting.target_map:
		return false
	if not p_context.target_map.is_inside_tree():
		return false
	var tile_set := p_context.target_map.tile_set
	if tile_set == null:
		return false
	# The registry is the authority for what a placed object occupies, and unlike
	# the physics space it answers on the frame before the world is first stepped.
	# Asking it first is what closes #1886: the query below used to be the only
	# answer, and it silently reads "clear" while the space is unreadable.
	if _registry_blocks_cell(p_context):
		return true
	var world: World2D = p_context.target_map.get_world_2d()
	# A scene-free or display-less context has no physics space to query; treat it
	# like the other preconditions (nothing observable → nothing blocks) instead
	# of faulting on the null space state.
	if world == null or world.direct_space_state == null:
		return false

	var params := PhysicsShapeQueryParameters2D.new()
	params.shape = _cell_query_shape(tile_set)
	params.transform = Transform2D(
		0.0,
		p_context.target_map.to_global(
			p_context.target_map.map_to_local(p_context.cell)))
	params.collide_with_bodies = true
	params.collide_with_areas = true

	var hits := world.direct_space_state.intersect_shape(params, 64)
	for hit: Dictionary in hits:
		var collider: Object = hit.get(&"collider")
		if not collider is Node:
			continue
		var node := collider as Node
		# TileMapLayer bodies are already handled by terrain collision polygons and
		# must not make a feature layer reject itself/the base map.
		if node is TileMapLayer:
			continue
		if _belongs_to_targeting_target(node, targeting.target):
			continue
		if _is_under_placed_parent(node):
			return true
	return false


## Build the physics query from the TileSet's real cell shape. In particular,
## isometric cells are diamonds: querying their rectangular AABB would make a
## collider in a neighboring diamond's corner can falsely block this cell.
## The small inset keeps boundary-only contact from counting as occupancy.
func _cell_query_shape(p_tile_set: TileSet) -> Shape2D:
	var size := Vector2(p_tile_set.tile_size) * 0.98
	if p_tile_set.tile_shape == TileSet.TILE_SHAPE_ISOMETRIC:
		var diamond := ConvexPolygonShape2D.new()
		diamond.points = PackedVector2Array([
			Vector2(-size.x * 0.5, 0.0),
			Vector2(0.0, -size.y * 0.5),
			Vector2(size.x * 0.5, 0.0),
			Vector2(0.0, size.y * 0.5),
		])
		return diamond
	var rect := RectangleShape2D.new()
	rect.size = size
	return rect


func _belongs_to_targeting_target(p_node: Node, p_target: Node) -> bool:
	if p_target == null:
		return false
	return p_node == p_target \
		or p_target.is_ancestor_of(p_node) \
		or p_node.is_ancestor_of(p_target)


func _is_under_placed_parent(p_node: Node) -> bool:
	var current: Node = p_node
	while current != null:
		if current.is_in_group(PlacementLevelContext.PLACED_PARENT_GROUP):
			return true
		current = current.get_parent()
	return false
