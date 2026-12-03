extends RefCounted

var ghosts: Array[Node3D] = []
var valids: Array[bool] = []
var cells: Array[Vector3i] = []
var all_valid: bool = true

func disable_collisions(p_root: Node) -> void:
	if p_root is CollisionObject3D:
		var body := p_root as CollisionObject3D
		body.collision_layer = 0
		body.collision_mask = 0
	for child: Node in p_root.get_children():
		disable_collisions(child)

func prepare(p_count: int, p_entry: ScenePlacementEntry, p_parent: Node3D) -> bool:
	if p_entry == null or p_entry.packed_scene == null or p_parent == null:
		return false
	while ghosts.size() < p_count:
		var ghost := p_entry.packed_scene.instantiate() as Node3D
		if ghost == null:
			return false
		disable_collisions(ghost)
		p_parent.add_child(ghost)
		ghost.visible = false
		ghosts.append(ghost)
		valids.append(false)
	hide_from(p_count)
	return true

func hide_from(p_start: int) -> void:
	for i: int in range(maxi(0, p_start), ghosts.size()):
		ghosts[i].visible = false
		valids[i] = false

func hide() -> void:
	cells.clear()
	hide_from(0)

func clear() -> void:
	for ghost: Node3D in ghosts:
		if is_instance_valid(ghost):
			ghost.queue_free()
	ghosts.clear()
	valids.clear()
	cells.clear()

## Adopts parked [param p_ghosts] and their [param p_valids] verdicts,
## dropping ghosts freed while parked.
func restore(p_ghosts: Array[Node3D], p_valids: Array[bool], p_cells: Array[Vector3i] = []) -> void:
	ghosts.clear()
	valids.clear()
	cells.clear()
	for i: int in p_ghosts.size():
		if is_instance_valid(p_ghosts[i]):
			ghosts.append(p_ghosts[i])
			valids.append(p_valids[i] if i < p_valids.size() else false)
			if i < p_cells.size():
				cells.append(p_cells[i])
