class_name PlacementState
extends RefCounted
## Holds shared placement/build state and emits signals for object actions,
## terrain actions, preview changes, and the parent that receives placed objects.

## Emitted when a placement action is performed (success or failure).
## Read success/failure from [member PlacementActionData.report].
signal action_performed(data: PlacementActionData)

## A flood-fill region is previewed and awaits a second confirm; no paint occurred.
signal terrain_fill_pending(terrain_name: StringName, cell: Vector2i, cell_count: int)

## Emitted when the build preview instance changes.
signal preview_changed(preview: Node)

## Emitted when the parent node for placed objects changes.
signal placed_parent_changed(placed_parent: Node)

## Emitted after the scene is instantiated but before it is added to the scene tree.
## Allows external code to configure the instance (set properties, attach scripts, etc.)
## before _ready() runs.
signal pre_instance_added(node: Node2D)

## Emitted before a terrain tile is painted. Listeners can inspect the paint data or call veto().
signal pre_terrain_paint(data: TerrainPaintData)

## Emitted after a terrain tile is painted successfully.
signal post_terrain_paint(data: TerrainPaintData)

## Emitted after a terrain tile is erased. Listeners (like refunders) can inspect the
## paint data which carries the terrain name that was removed.
signal post_terrain_removed(data: TerrainPaintData)

## Emitted before terrain is demolished (5.1.0-P). Listeners can inspect the
## [TerrainDemolishData] or call [method TerrainDemolishData.veto] to cancel.
## This is the terrain analogue of [signal ManipulationState.pre_demolish].
signal pre_terrain_demolish(data: TerrainDemolishData)

## Emitted after terrain is demolished successfully (5.1.0-P).
signal post_terrain_demolish(data: TerrainDemolishData)


## Shared reference to the user controlling the placement system.
var _owner_context: PlacementOwnerProvider

## Reference to [ManipulationState] so [signal pre_terrain_demolish] can
## delegate to the shared [member ManipulationState.refunders] pool.
var _manipulation_state: ManipulationState

## The parent node where objects are placed during build mode.
var placed_parent: Node:
	set(value):
		if placed_parent == value:
			return
		if placed_parent:
			placed_parent.tree_exited.disconnect(_on_placed_parent_tree_exited)
		placed_parent = value
		placed_parent_changed.emit(placed_parent)
		if placed_parent:
			placed_parent.tree_exited.connect(_on_placed_parent_tree_exited)

## The current preview object in build mode, moving with the mouse until placed.
var preview: Node:
	set(value):
		if preview == value:
			return
		if preview:
			preview.tree_exited.disconnect(_on_preview_tree_exited)
		preview = value
		preview_changed.emit(preview)
		if preview:
			preview.tree_exited.connect(_on_preview_tree_exited)

func _init(p_owner_context : PlacementOwnerProvider) -> void:
	_owner_context = p_owner_context
	pre_terrain_demolish.connect(_on_pre_terrain_demolish_refunders)

## Injects a reference to [ManipulationState] so terrain demolish refunders
## can delegate to the shared refunder pool.
func set_manipulation_state(p_state: ManipulationState) -> void:
	_manipulation_state = p_state


## Emits [signal post_terrain_demolish] on FINISHED and always forwards the
## demolish payload to [signal ManipulationState.action_performed] when a
## manipulation state is wired, so the action log can record terrain demolish.
func notify_terrain_demolish(p_data: TerrainDemolishData) -> void:
	if p_data == null:
		return
	if p_data.status == PlacementEnums.Status.FINISHED:
		post_terrain_demolish.emit(p_data)
		# Confirm what was actually erased: the service re-prices the plan
		# just before the erase, after listeners ran (#2091).
		if _pending_terrain_demolish_cost != null:
			_pending_terrain_demolish_cost = p_data.planned_cost()
		_confirm_terrain_demolish_consequences()
	else:
		_pending_terrain_demolish_cost = null
	if _manipulation_state != null:
		_manipulation_state.action_performed.emit(p_data)

## Delegates to [member ManipulationState.refunders] when terrain is demolished.
## Resolves [BuildCost] from the terrain entry when available; passes null otherwise.
##
## [b]Warning for refunder authors:[/b] [param p_data] is a [TerrainDemolishData],
## NOT a [DemolishData]. The [Manipulatable] target passed to
## [method Refunder.on_pre_demolish] is always [code]null[/code] for terrain demolish.
## Refunders MUST null-check the target before accessing its properties.
func _on_pre_terrain_demolish_refunders(p_data: TerrainDemolishData) -> void:
	_pending_terrain_demolish_cost = null
	if _manipulation_state == null or _manipulation_state.refunders.is_empty():
		return
	# Terrain doesn't have a Manipulatable, so BuildCost.resolve_for(target) won't work.
	# Skip the object refunder pool when no terrain cost is available; otherwise
	# generic object refunders may veto removable terrain such as fences.
	# planned_cost(): the services price the exact erase plan (#2091), so
	# empty, duplicate and mixed-cost brush cells refund what is erased.
	var cost: BuildCost = p_data.planned_cost() if p_data != null else null
	if cost == null:
		return
	# Snapshot: refunder callbacks may edit the pool mid-iteration; a live
	# loop would silently skip siblings (lost veto chance).
	for refunder in _manipulation_state.refunders.duplicate():
		if refunder != null and refunder.on_pre_demolish(null, cost):
			p_data.veto()
			return
	_pending_terrain_demolish_cost = cost

## Terrain demolish cost captured during the veto window; consequences run
## only after the erase is FINISHED, through [method Refunder.on_demolish_confirmed].
var _pending_terrain_demolish_cost: BuildCost = null

func _confirm_terrain_demolish_consequences() -> void:
	var cost := _pending_terrain_demolish_cost
	_pending_terrain_demolish_cost = null
	if cost == null or _manipulation_state == null:
		return
	# Snapshot (see _on_pre_terrain_demolish_refunders): mid-iteration pool
	# edits must not silently skip consequences.
	for refunder in _manipulation_state.refunders.duplicate():
		if refunder != null:
			refunder.on_demolish_confirmed(null, cost)

## Returns the placer node, or null when placement is actor-free.
##
## 6.3: the session's placer root is the authority, so a scene with no
## [PlacementOwner] node answers with the actor it bound instead of nothing.
func get_owner() -> Node:
	if _owner_context == null:
		return null
	return _owner_context.get_effective_owner()

## Checks properties that should be set at runtime before building system operations
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	issues.append_array(PlacementValidation.check_not_null(self, ["_owner_context"]))

	# The placer is optional in 6.3: [PlacementSession] reports a missing one only
	# when an enabled rule requires it. Do not duplicate that verdict here.

	if placed_parent == null:
		issues.append("No placed parent set. There is no parent for built objects. It should generally be set by a PlacementLevelContext node under your game level.")

	return issues

## Resets placed_parent when it exits the scene tree.
func _on_placed_parent_tree_exited() -> void:
	placed_parent = null

## Resets preview when it exits the scene tree.
func _on_preview_tree_exited() -> void:
	preview = null
