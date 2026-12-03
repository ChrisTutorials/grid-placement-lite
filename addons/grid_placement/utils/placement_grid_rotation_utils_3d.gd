class_name PlacementGridRotationUtils3D
extends RefCounted

## GridMap orthogonal indices whose basis is a pure yaw (Y-axis) rotation,
## ordered as successive 90° clockwise steps viewed from above:
## 0° → -90° → 180° → 90°. The other 20 indices carry pitch/roll and are
## out of scope for yaw-only manipulation.
const YAW_ORIENTATIONS: Array[int] = [0, 22, 10, 16]

static func rotate_node_clockwise(node: Node3D, grid: GridMap, increment: int = 1, snap_to_grid: bool = true) -> int:
	if node == null or grid == null:
		return -1
	var current_idx: int = grid.get_orthogonal_index_from_basis(node.basis)
	var yaw_pos: int = YAW_ORIENTATIONS.find(current_idx)
	if yaw_pos == -1:
		# Non-yaw basis (pitch/roll): re-enter the yaw cycle from identity.
		yaw_pos = 0
	var new_idx: int = YAW_ORIENTATIONS[posmod(yaw_pos + increment, YAW_ORIENTATIONS.size())]
	node.basis = grid.get_basis_with_orthogonal_index(new_idx)
	if snap_to_grid:
		_snap_node_to_grid(node, grid)
	return new_idx

## Converts a yaw angle to whole 90° yaw steps for the rotate functions.
static func degrees_to_increment(degrees: float) -> int:
	return int(round(degrees / 90.0)) % YAW_ORIENTATIONS.size()


static func _snap_node_to_grid(node: Node3D, grid: GridMap) -> void:
	if node == null or grid == null:
		return
	var global_pos: Vector3 = node.global_position
	var local: Vector3 = grid.to_local(global_pos)
	var cell: Vector3i = grid.local_to_map(local)
	var cell_local_center: Vector3 = grid.map_to_local(cell)
	node.global_position = grid.to_global(cell_local_center)
