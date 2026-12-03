## Shared staging and commit bookkeeping for the placement-world restore
## coordinators.
##
## [PlacementWorldRestoreCoordinator2D] and [PlacementWorldRestoreCoordinator3D]
## stage every saved root off-tree, build one [Plan] per root, validate the
## batch, swap generations, and roll back on failure. This base owns the parts
## both share: staging the saved states, collecting the roots the new
## generation replaces, and the typed [Result]. Dimensions own plan
## preparation, projection commits, and rollback.
@abstract
class_name PlacementWorldRestoreCoordinator
extends RefCounted


## One staged root and the world record it commits.
class Plan:
	extends RefCounted

	var node: Node
	var entry: ScenePlacementEntry
	var record: PlacementWorldRecord
	## GRID mount; null for SMOOTH plans and for 2D.
	var mount: PlacementMount

	func _init(
		p_node: Node,
		p_entry: ScenePlacementEntry,
		p_record: PlacementWorldRecord,
		p_mount: PlacementMount = null,
	) -> void:
		node = p_node
		entry = p_entry
		record = p_record
		mount = p_mount

	func is_smooth() -> bool:
		return record.coordinate_mode == PlacementWorldRecord.CoordinateMode.SMOOTH


## Outcome of a restore: [member ok] and the restored roots, in commit order.
## [member nodes] is empty when the restore failed.
class Result:
	extends RefCounted

	var ok: bool = false
	var nodes: Array[Node] = []


var world_registry: PlacementWorldRegistry


## Instances every state under [param p_staging] and prepares its plan into
## [param p_plans]. Returns false (plans incomplete) on the first state that
## fails to instance or plan.
func _stage_plans(p_states: Array, p_staging: Node, p_plans: Array[Plan]) -> bool:
	var duplicate_detector: Dictionary = {}
	for raw_state: Variant in p_states:
		var state := (raw_state as Dictionary).duplicate(true)
		var world_data := state.get(SceneEntryInstance.Names.WORLD_RECORD, {}) as Dictionary
		if not _accepts_world_data(world_data):
			return false
		# Provider-only records carry their identity inside the world record.
		# Copy it into the component input before staging so the root and the
		# authority use exactly one stable id.
		if not state.has(SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID) \
			and world_data.has(SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID):
			state[SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID] = world_data[SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID]
		var node := SceneEntryInstance.instance_from_save(state, p_staging, duplicate_detector)
		if node == null:
			return false
		var plan := _prepare_plan(state, node)
		if plan == null:
			return false
		p_plans.append(plan)
	return true


## Whether this dimension can restore a state with [param p_world_data].
func _accepts_world_data(_p_world_data: Dictionary) -> bool:
	return true


## Builds the plan for one staged root, or null when its save data is invalid.
@abstract func _prepare_plan(p_state: Dictionary, p_node: Node) -> Plan


## The staged roots' world records, in plan order.
static func _plan_records(p_plans: Array[Plan]) -> Array[PlacementWorldRecord]:
	var records: Array[PlacementWorldRecord] = []
	for plan in p_plans:
		records.append(plan.record)
	return records


## Roots the new generation replaces: the caller's [param p_old_roots] plus
## every live root in [param p_live_roots], without duplicates.
static func _collect_old_roots(p_old_roots: Array, p_live_roots: Array) -> Array[Node]:
	var old_roots: Array[Node] = []
	for root_variant: Variant in p_old_roots + p_live_roots:
		var root := root_variant as Node
		if root != null and not old_roots.has(root):
			old_roots.append(root)
	return old_roots


## Completes a committed restore: frees the staging node and the replaced
## roots, and reports the restored roots.
static func _finish(p_plans: Array[Plan], p_staging: Node, p_old_roots: Array[Node]) -> Result:
	p_staging.free()
	for root in p_old_roots:
		if is_instance_valid(root):
			root.free()
	var result := Result.new()
	result.ok = true
	for plan in p_plans:
		result.nodes.append(plan.node)
	return result


## Frees the staged roots and the staging node after a failed commit.
static func _free_staged(p_plans: Array[Plan], p_staging: Node) -> void:
	for plan in p_plans:
		if is_instance_valid(plan.node):
			plan.node.free()
	if is_instance_valid(p_staging):
		p_staging.free()
