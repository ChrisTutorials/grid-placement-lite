class_name ManipulationState
extends PlacementResource
## The manipulation state holds reference
## to the object being manipulated and its temporary
## manipulated copy. It also is the source of signals regarding
## object manipulation like when moving or demolishing an object
## is started, canceled, or stopped.

## Emitted when the active manipulation on an object changes
## Null means there is no manipulation currently active on the state.
signal data_changed(manipulation: ManipulationData)

## The manipulatable that is being hovered over
signal active_manipulatable_changed(active: Manipulatable)

## Signal for when the currently active target node changes
signal active_target_node_changed(active: Node)

## When the node for performing transform adjustments to (rotate, flip, etc)
## during a manipulation changes
signal parent_changed(parent: Node)

## Emitted when any manipulation action is performed (started, finished, failed, or canceled).
## Route on [member ManipulationData.status].
signal action_performed(data: ManipulationData)

## Emitted after demolish validation passes and before [code]queue_free[/code]
## runs. Listeners may call [code]data.veto()[/code] from this callback to
## cancel the demolition; the CANCELED status is then emitted and the
## [Node] is preserved. The data is always a [DemolishData] (the demolish path
## is the only path that fires this signal — move uses [signal pre_move]).
## Additive in 5.1.0-C; existing [code]started[/code] / [code]finished[/code]
## / [code]failed[/code] timing is unchanged.
signal pre_demolish(data: DemolishData)

## Emitted after move validation passes and before the moved node's transform
## is mutated. Listeners may call [code]data.veto()[/code] to cancel the move;
## the plugin leaves the node in place and reports CANCELED. This is the move
## analogue of [signal pre_demolish] and the handoff point for game-owned
## authority that owns the authoritative transform/consequences.
signal pre_move(data: ManipulationData)

## Emitted when a manipulation action is confirmed
signal confirmed(data: ManipulationData)

var _owner_context: PlacementOwnerProvider

## Registered [Refunder] consumers (5.1.0-D). Each is called from the
## [signal pre_demolish] handler with the live target and the [BuildCost]
## stamped at placement time; any refunder returning true vetoes the demolish.
## Consumers append on bootstrap:
## [code]container.get_states().manipulation.refunders.append(MyRefunder.new())[/code]
var refunders: Array[Refunder] = []

func _init(p_owner_context: PlacementOwnerProvider) -> void:
	_owner_context = p_owner_context
	pre_demolish.connect(_on_pre_demolish_refunders)

## Demolish cost/target captured during the pre_demolish veto window and
## handed to [method Refunder.on_demolish_confirmed] only once the demolish
## is FINISHED. Never applied during the veto window itself.
var _pending_demolish_cost: BuildCost = null
var _pending_demolish_target: Manipulatable = null

## Resolves the demolish target's BuildCost (explicit meta stamp first, then
## derived from its SceneEntryInstance — see BuildCost.resolve_for) and gives
## each registered refunder a chance to react / veto. Stops at the first veto.
## Refunders are veto-only here; consequences are applied on FINISHED.
func _on_pre_demolish_refunders(p_data: DemolishData) -> void:
	_pending_demolish_cost = null
	_pending_demolish_target = null
	if refunders.is_empty():
		return
	var cost: BuildCost = BuildCost.resolve_for(p_data.demolish_target)
	# Snapshot: refunder callbacks run arbitrary game code and may register /
	# unregister refunders mid-iteration; a live loop would silently skip
	# siblings (lost veto chance / lost consequences).
	for refunder in refunders.duplicate():
		if refunder != null and refunder.on_pre_demolish(p_data.demolish_target, cost):
			p_data.veto()
			return
	_pending_demolish_cost = cost
	_pending_demolish_target = p_data.demolish_target

## Applies demolish consequences through [method Refunder.on_demolish_confirmed]
## after the world change was committed and every veto window closed.
func _confirm_demolish_consequences() -> void:
	var cost := _pending_demolish_cost
	var target := _pending_demolish_target
	_clear_pending_demolish()
	if cost == null:
		return
	# Snapshot (see _on_pre_demolish_refunders): mid-iteration pool edits
	# must not silently skip consequences.
	for refunder in refunders.duplicate():
		if refunder != null:
			refunder.on_demolish_confirmed(target, cost)

func _clear_pending_demolish() -> void:
	_pending_demolish_cost = null
	_pending_demolish_target = null

## Nested suspension of [signal action_performed] for batch gestures (the
## demolish box): per-victim FINISHED lines collapse into one kind-grouped
## summary instead of spamming the log. Status consequences (refunds)
## still run per victim under suspension; only the fan-out emission is
## held. Always balanced: every suspend needs its resume.
var _action_emit_suspended: int = 0


func suspend_action_emission() -> void:
	_action_emit_suspended += 1


func resume_action_emission() -> void:
	_action_emit_suspended = maxi(0, _action_emit_suspended - 1)


## Data of the active manipulation
var data: ManipulationData:
	set(value):
		if data == value:
			return

		if data != null:
			data.status_changed.disconnect(_on_data_status_changed)

		data = value
		data_changed.emit(data)

		if data != null:
			data.status_changed.connect(_on_data_status_changed)

## The current targeted (hovered, etc) manipulatable component, if any
var active_manipulatable : Manipulatable:
	set(value):
		if active_manipulatable == value:
			return

		active_manipulatable = value
		active_manipulatable_changed.emit(active_manipulatable)

## Internal backing field for active_target_node property
var _active_target_node: Node

## The targeted node that owns the active Manipulatable.
## Accepts either a Manipulatable directly or a Node/Node2D whose descendant has a Manipulatable.
var active_target_node: Node:
	set(value):
		if value == _active_target_node:
			return

		if value == null:
			_active_target_node = null
			active_manipulatable = null
			active_target_node_changed.emit(null)
			return
		if value is Manipulatable:
			_active_target_node = value.root if value.root else value
			active_manipulatable = value
			active_target_node_changed.emit(value)
			return
		# Try to resolve a Manipulatable from a Node/Node2D container
		if value is Node:
			var m: Manipulatable = PlacementSearchUtils.find_first(value, Manipulatable)
			if m:
				_active_target_node = value
				active_manipulatable = m
				active_target_node_changed.emit(m)
				return
		PlacementLogger.warn("Assigned active_target_node without a Manipulatable component. Ignoring.")
	get:
		return _active_target_node

## Node which is actually manipulated to effect all children including the active target node
## and any other nodes that need to move to be updated with the base
## The ManipulationParent node responsible for coordinating transforms during manipulation.
## Enforces ManipulationParent class to ensure proper transform coordination methods are available.
## This ensures indicators rotate/flip with manipulated objects via transform inheritance.
var parent: ManipulationParent:
	set(value):
		if parent == value:
			return

		parent = value
		parent_changed.emit(parent)

## 3D mirror of [member parent].
var parent_3d: ManipulationParent3D:
	set(value):
		if parent_3d == value:
			return

		parent_3d = value
		parent_changed.emit(parent_3d)

## The node acting on the selection: the session's placer root, which may be a
## plain actor node (6.3) or a legacy [PlacementOwner] adapter's root.
func get_manipulator() -> Node:
	if _owner_context:
		return _owner_context.get_effective_owner()
	else:
		return null

## Sets the target node. Either takes a regular node or a manipulatable.
## Will set both the active_target_node and the active_manipulatable if possible
func set_targeted(p_node : Node) -> void:
	if p_node is Manipulatable:
		active_manipulatable = p_node
		active_target_node = active_manipulatable.root
		return

	active_target_node = p_node
	active_manipulatable = PlacementSearchUtils.find_first(active_target_node, Manipulatable)


## Returns whether either dimension-specific manipulation parent is wired.
func has_manipulation_parent() -> bool:
	return parent != null or parent_3d != null


## Host-owned single terminalization point for a MOVE attempt.
##
## [method ManipulationService2D.try_placement] and
## [method ManipulationService3D.try_placement] apply the move transforms but
## deliberately stop short of FINISHED: the host still has to advance the world
## record and the coordinate-mode-specific occupancy projection, and that work
## can fail or roll back. The host calls this exactly once, after that work has
## committed ([param p_success] true) or been compensated (false), so the
## single user-facing MOVE event can never disagree with the final
## [HostDispatchResult].
##
## Idempotent per attempt: a terminal status short-circuits, so an
## already-terminalized MOVE is never logged twice.
func finalize_move(p_data: ManipulationData, p_success: bool) -> void:
	if p_data == null or p_data.action != PlacementEnums.Action.MOVE:
		return
	if p_data.status == PlacementEnums.Status.FINISHED \
		or p_data.status == PlacementEnums.Status.FAILED \
		or p_data.status == PlacementEnums.Status.CANCELED:
		return
	# The service already retired the carry and cleared the data slot, so this
	# attempt is no longer wired to _on_data_status_changed and setting the
	# status would fan out to nobody. Emit through the same guarded seam
	# instead, and only when the status write could not do it — one event,
	# never a success-then-failure double line.
	var wired: bool = data == p_data
	p_data.status = PlacementEnums.Status.FINISHED if p_success \
		else PlacementEnums.Status.FAILED
	if not wired:
		_emit_action_performed(p_data)
	# A rolled-back or committed carry leaves the rig holding the carried
	# rotation/scale; the manipulation parents only reset on STARTED-styled
	# statuses they observe, so the terminal event is the reset trigger.
	_reset_move_parents()


## Terminalizes a host-owned MOVE failure with the real reason, so a rolled
## back transaction reports why it was rolled back.
##
## The world rollback itself is host-owned (each projection service restores
## the source transform as part of its own compensation); what the service
## cannot do is report the failure, because it has already released the carry.
## Terminalizing here guarantees the reader sees one terminal failure carrying
## the actual message, never a success line a later failure contradicts.
func fail_move(p_data: ManipulationData, p_message: String) -> void:
	if p_data == null or p_data.action != PlacementEnums.Action.MOVE:
		return
	if p_message.is_empty():
		return
	p_data.message = p_message
	# Fail the results too: the action log and the dispatch result both read
	# the verdict, and a leftover successful ValidationResults would let a
	# FAILED event still render as a success (PlacementActionLog decides the
	# line's color from the results payload).
	finalize_move(p_data, false)


## Emits [signal action_performed] for [param p_data] without going through
## the data slot's status handler. Used only by [method finalize_move], where
## the slot was already cleared and the status write is silent. Respects the
## batch-gesture suspension so a MOVE nested in a suspended batch stays quiet.
func _emit_action_performed(p_data: ManipulationData) -> void:
	if _action_emit_suspended > 0:
		return
	action_performed.emit(p_data)


## Resets whichever dimension-specific manipulation parent is wired, so a
## terminalized move never leaves a carried rotation/scale on the rig.
func _reset_move_parents() -> void:
	if is_instance_valid(parent):
		parent.reset()
	if is_instance_valid(parent_3d):
		parent_3d.reset()


## Checks if the state is ready for manipulation.
func validate_setup() -> bool:
	var passing := true

	if not has_manipulation_parent():
		PlacementLogger.warn(
			(
				"[parent] There is no manipulation parent target set in the manipulation_state %s"
				% resource_path
			)
		)
		passing = false

	return passing


## Private handler for status changes in manipulation data.
## Emits [signal action_performed] for every status so consumers route on
## [member ManipulationData.status].[br][br]
## [code]p_status[/code]: [i]PlacementEnums.Status[/i] - New status of the manipulation data
func _on_data_status_changed(p_status: PlacementEnums.Status) -> void:
	if data != null and data.action == PlacementEnums.Action.DEMOLISH:
		if data.status == PlacementEnums.Status.FINISHED:
			_confirm_demolish_consequences()
		elif data.status == PlacementEnums.Status.CANCELED or data.status == PlacementEnums.Status.FAILED:
			_clear_pending_demolish()
	if _action_emit_suspended > 0:
		return
	action_performed.emit(data)


## Returns an array of editor-time validation issues for this resource
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	if _owner_context == null:
		issues.append("ManipulationState: No owner context provided")

	return issues


## Returns an array of runtime validation issues for this resource
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	if not has_manipulation_parent():
		issues.append("ManipulationState: No parent node set for manipulation operations")

	if active_manipulatable != null and active_manipulatable.settings == null:
		issues.append("ManipulationState: Active manipulatable has no settings configured")

	return issues
