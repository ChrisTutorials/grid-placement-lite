## Utility functions for geometry calculations and shape operations.
##
## Provides static methods for working with collision shapes, bounding boxes, and coordinate transformations in grid building contexts.
class_name PlacementGeometryUtils

## Converts an array of Vector2 points to a bounding Rect2.
## Returns a Rect2 that bounds all points in the given PackedVector2Array, with the origin at p_rect_position.
static func points_array_to_rect_2d(p_vector_array: PackedVector2Array, p_rect_position: Vector2) -> Rect2:
	var left_bound := p_vector_array[0].x
	var right_bound := p_vector_array[0].x
	var top_bound := p_vector_array[0].y
	var bottom_bound := p_vector_array[0].y

	for index in range(1, p_vector_array.size(), 1):
		if (p_vector_array[index].x < left_bound):
			left_bound = p_vector_array[index].x

		if (p_vector_array[index].x > right_bound):
			right_bound = p_vector_array[index].x

		if (p_vector_array[index].y < top_bound):
			top_bound = p_vector_array[index].y

		if (p_vector_array[index].y > bottom_bound):
			bottom_bound = p_vector_array[index].y

	var size := Vector2(
		abs(left_bound - right_bound),
		abs(top_bound - bottom_bound)
	)

	var generated_rect := Rect2(p_rect_position, size)

	return generated_rect



## Returns a dictionary mapping each collidable node (CollisionObject2D or CollisionPolygon2D)
## to its array of Shape2D objects. This allows you to check collision layers/masks and know which shapes belong to which node.
## Supports both standard collision objects and polygon-defined collision shapes.
## Recursively returns a dictionary mapping each collidable node (CollisionObject2D or CollisionPolygon2D)
## to its array of Shape2D objects. Includes root and all children.
## Useful for mapping collision owners to their shapes for collision checks.
static func get_all_collision_shapes_by_owner(root_node: Node2D) -> Dictionary[Node2D, Array]:
	var result: Dictionary[Node2D, Array] = {}
	if root_node == null:
		PlacementLogger.warn("get_all_collision_shapes_by_owner: root_node is null.")
		return result

	# Add root if it's a collidable node
	if root_node is CollisionObject2D or root_node is CollisionPolygon2D:
		var shapes: Array[Shape2D] = PlacementGeometryUtils.get_shapes_from_owner(root_node)
		if not shapes.is_empty():
			result[root_node] = shapes

	# Recursively add all children that are collision owners
	for child in root_node.get_children():
		if child is Node2D:
			result.merge(get_all_collision_shapes_by_owner(child))

	return result

## Helper to get all shape 2Ds that a owner Node2D has.
## Returns all Shape2D objects owned by a Node2D (CollisionObject2D or CollisionPolygon2D). Converts polygons to ConvexPolygonShape2D if possible.[br][br]
## [code]p_owner[/code]: [i]Node2D[/i] - Node to extract shapes from (CollisionObject2D or CollisionPolygon2D)
static func get_shapes_from_owner(p_owner: Node2D) -> Array[Shape2D]:
	var shapes: Array[Shape2D] = []
	if p_owner is CollisionObject2D:
		var collision_owner := p_owner as CollisionObject2D
		for owner: int in collision_owner.get_shape_owners():
			for shape_index: int in collision_owner.shape_owner_get_shape_count(owner):
				var shape := collision_owner.shape_owner_get_shape(owner, shape_index)
				if shape is Shape2D:
					shapes.append(shape)

		# REGRESSION FIX: If no shape owners found, check for CollisionShape2D children
		# This handles cases where collision objects are created dynamically and haven't been
		# registered with the physics system yet (e.g., from PackedScene instantiation)
		if shapes.is_empty():
			for child in p_owner.get_children():
				if child is CollisionShape2D:
					var collision_shape := child as CollisionShape2D
					if collision_shape.shape != null:
						shapes.append(collision_shape.shape)
	elif p_owner is CollisionPolygon2D:
		# Convert polygon to ConvexPolygonShape2D(s)
		# Decompose into convex parts to handle concave polygons safely
		if p_owner.polygon.size() >= 3:
			var convex_parts := Geometry2D.decompose_polygon_in_convex(p_owner.polygon)
			for part in convex_parts:
				var poly_shape: ConvexPolygonShape2D = ConvexPolygonShape2D.new()
				poly_shape.points = part
				shapes.append(poly_shape)
	return shapes


# Makes a rect2 have equal sized sides as a a square and round the sizing up to be able to fit
# all tile squares inside of the original shape to be tested on
## Returns a square Rect2 that fully contains the input Rect2, rounding up to the largest dimension.
## Useful for fitting non-square shapes into square tiles or grids.
static func grow_rect2_to_square(p_rect: Rect2) -> Rect2:
	var abs_rect_size := abs(p_rect.size)
	var abs_larger_dimension := max(abs_rect_size.x, abs_rect_size.y)
	var larger_dimension_size := Vector2(
		abs_larger_dimension * sign(p_rect.size.x),
		abs_larger_dimension * sign(p_rect.size.y)
	)
	return Rect2(p_rect.position, larger_dimension_size)


## Returns all tile positions overlapped by a rectangle, with a small buffer (epsilon) to avoid counting adjacent tiles for exact fits.
## Useful for mapping which tiles are covered by a rectangular shape in a TileMapLayer.
static func get_overlapped_tiles_for_rect(rect_center: Vector2, rect_size: Vector2, tile_map: TileMapLayer, epsilon: float = 0.1) -> Array[Vector2i]:
	if tile_map == null or tile_map.tile_set == null:
		return []
	var tile_size: Vector2 = tile_map.tile_set.tile_size
	var half_size := rect_size / 2.0
	var left := rect_center.x - half_size.x + epsilon
	var right := rect_center.x + half_size.x - epsilon
	var top := rect_center.y - half_size.y + epsilon
	var bottom := rect_center.y + half_size.y - epsilon

	var left_tile := tile_map.local_to_map(tile_map.to_local(Vector2(left, rect_center.y)))
	var right_tile := tile_map.local_to_map(tile_map.to_local(Vector2(right, rect_center.y)))
	var top_tile := tile_map.local_to_map(tile_map.to_local(Vector2(rect_center.x, top)))
	var bottom_tile := tile_map.local_to_map(tile_map.to_local(Vector2(rect_center.x, bottom)))

	var tile_positions: Array[Vector2i] = []
	for x in range(left_tile.x, right_tile.x + 1):
		for y in range(top_tile.y, bottom_tile.y + 1):
			tile_positions.append(Vector2i(x, y))
	return tile_positions


## Returns all tile positions overlapped by a polygon (PackedVector2Array), using polygon clipping against each tile rect.
## Only counts tiles where the intersection area exceeds epsilon (default 0.01).
## Useful for strict mapping of which tiles are covered by a polygonal shape in a TileMapLayer.
## tile_type: TileSet.TileShape (required)
## epsilon: minimum intersection area to count as covered (default 0.01)
static func get_overlapped_tiles_for_polygon(
	polygon: PackedVector2Array,
	tile_map: TileMapLayer,
	tile_type: TileSet.TileShape,
	epsilon: float = 0.01
) -> Array[Vector2i]:
	var overlapped: Array[Vector2i] = []
	if polygon.size() < 3:
		return overlapped

	# Use tile_shape directly (no conversion needed)
	var tile_shape: TileSet.TileShape = tile_type

	# Get tile size
	var tile_size: Vector2 = tile_map.tile_set.tile_size

	# Compute bounding box of polygon to limit tile checks
	var aabb := Rect2(polygon[0], Vector2.ZERO)
	for i in range(1, polygon.size()):
		aabb = aabb.expand(polygon[i])

	# Map all AABB corners to grid and use min/max to build a robust scan range (handles isometric skew)
	var aabb_corners: Array[Vector2] = [
		aabb.position,
		Vector2(aabb.end.x, aabb.position.y),
		Vector2(aabb.position.x, aabb.end.y),
		aabb.end
	]
	var mapped: Array[Vector2i] = []
	for corner in aabb_corners:
		mapped.append(tile_map.local_to_map(corner))
	var min_x := mapped[0].x
	var max_x := mapped[0].x
	var min_y := mapped[0].y
	var max_y := mapped[0].y
	for cell in mapped:
		min_x = min(min_x, cell.x)
		max_x = max(max_x, cell.x)
		min_y = min(min_y, cell.y)
		max_y = max(max_y, cell.y)

	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var cell := Vector2i(x, y)
			var cell_center := tile_map.map_to_local(cell)
			var cell_pos: Vector2
			if tile_type == TileSet.TILE_SHAPE_SQUARE:
				cell_pos = cell_center - Vector2(tile_size.x / 2.0, tile_size.y / 2.0)
			else:
				# For isometric tiles, use the top-left of the tile's AABB to match PlacementGeometryMath.get_tile_polygon expectations.
				cell_pos = cell_center - Vector2(tile_size.x / 2.0, tile_size.y / 2.0)
			if PlacementGeometryMath.does_polygon_overlap_tile(polygon, cell_pos, tile_size, tile_type, epsilon):
				overlapped.append(cell)
	return overlapped



## Absolute map tiles covered by a subtree's collision at its current seat:
## the collision-calculated footprint (entries never hardcode footprints).
## Unions every CollisionShape2D (via Shape2D.get_rect: rect, circle,
## capsule, segment, convex) and CollisionPolygon2D through the same
## overlap utils the indicator pipeline uses, so counts agree with
## indicator coverage. Non-finite shapes (world boundaries) are skipped.
## Occupancy means physics bodies: shapes owned by an Area2D are sensors
## and queries (the platformer box's BuildableCheck sits a full tile below
## its body), so they are excluded whenever a body owns a measurable shape
## — otherwise stacking neighbors self-conflict through the sensor tile.
## With no body-owned shape (Area2D-rooted pickups and props),
## every shape stays the occupancy proxy, exactly as before.
## Empty when nothing measurable — callers keep the guard inactive then.
static func collision_covered_tiles(p_root: Node2D, p_map: TileMapLayer) -> Array[Vector2i]:
	var covered := {}
	var solid := {}
	if p_root == null or p_map == null or p_map.tile_set == null:
		return []
	var tile_shape: TileSet.TileShape = p_map.tile_set.tile_shape
	var stack: Array[Node] = [p_root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is CollisionShape2D:
			var shape_node := node as CollisionShape2D
			if shape_node.shape != null:
				var local_rect: Rect2 = shape_node.shape.get_rect()
				if _is_finite_rect(local_rect):
					var global_box := _transformed_aabb(shape_node.global_transform, local_rect)
					if _is_finite_rect(global_box):
						var center := global_box.position + global_box.size * 0.5
						var body_owned := _is_body_owned_shape(node)
						for tile: Vector2i in get_overlapped_tiles_for_rect(center, global_box.size, p_map):
							covered[tile] = true
							if body_owned:
								solid[tile] = true
		elif node is CollisionPolygon2D:
			var poly_node := node as CollisionPolygon2D
			if poly_node.polygon.size() >= 3:
				var local_points := PackedVector2Array()
				for p: Vector2 in poly_node.polygon:
					local_points.append(p_map.to_local(poly_node.global_transform * p))
				var body_owned := _is_body_owned_shape(node)
				for tile: Vector2i in get_overlapped_tiles_for_polygon(local_points, p_map, tile_shape):
					covered[tile] = true
					if body_owned:
						solid[tile] = true
		for child in node.get_children():
			stack.append(child)
	var picked: Dictionary = solid if not solid.is_empty() else covered
	var out: Array[Vector2i] = []
	out.assign(picked.keys())
	return out


## True when the nearest CollisionObject2D above [param p_shape_node] is a
## physics body. Shapes under an Area2D are sensors, and shapes with no
## physics owner are inert — neither counts as occupancy.
static func _is_body_owned_shape(p_shape_node: Node) -> bool:
	var owner := p_shape_node.get_parent()
	while owner != null and not (owner is CollisionObject2D):
		owner = owner.get_parent()
	return owner is PhysicsBody2D


static func _is_finite_rect(p_rect: Rect2) -> bool:
	return p_rect.position.is_finite() and p_rect.size.is_finite() \
		and p_rect.size.x > 0.0 and p_rect.size.y > 0.0


static func _transformed_aabb(p_xform: Transform2D, p_rect: Rect2) -> Rect2:
	var box := Rect2(p_xform * p_rect.position, Vector2.ZERO)
	box = box.expand(p_xform * Vector2(p_rect.end.x, p_rect.position.y))
	box = box.expand(p_xform * Vector2(p_rect.position.x, p_rect.end.y))
	box = box.expand(p_xform * p_rect.end)
	return box


## True when [param p_rect] has a positive width and height. Zero or negative
## bounds never overlap anything.
static func has_positive_area(p_rect: Rect2) -> bool:
	return p_rect.size.x > 0.0 and p_rect.size.y > 0.0


## True when [param p_aabb] has a positive size on every axis.
static func has_positive_volume(p_aabb: AABB) -> bool:
	return p_aabb.size.x > 0.0 and p_aabb.size.y > 0.0 and p_aabb.size.z > 0.0


## Positive-area overlap: touching edges do not intersect. The single copy of
## the adjacency policy shared by the world registry and the smooth registries.
static func area_intersects(p_a: Rect2, p_b: Rect2) -> bool:
	if not has_positive_area(p_a) or not has_positive_area(p_b):
		return false
	var a_end := p_a.position + p_a.size
	var b_end := p_b.position + p_b.size
	return (
		p_a.position.x < b_end.x and a_end.x > p_b.position.x
		and p_a.position.y < b_end.y and a_end.y > p_b.position.y)


## Positive-volume overlap: touching faces do not intersect.
static func volume_intersects(p_a: AABB, p_b: AABB) -> bool:
	if not has_positive_volume(p_a) or not has_positive_volume(p_b):
		return false
	var a_end := p_a.position + p_a.size
	var b_end := p_b.position + p_b.size
	return (
		p_a.position.x < b_end.x and a_end.x > p_b.position.x
		and p_a.position.y < b_end.y and a_end.y > p_b.position.y
		and p_a.position.z < b_end.z and a_end.z > p_b.position.z)
