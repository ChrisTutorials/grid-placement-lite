## ManipulationParent3D - Transform container for preview objects during 3D manipulation.
class_name ManipulationParent3D
extends PlacementNode3D

## Emitted after a rotation transform is applied to this node (and inherited by
## all children, including the preview mesh). Fires for every rotation path:
## grid-aware clockwise/counter-clockwise and the free-axis [method apply_rotation],
## from both input-driven and programmatic ([ManipulationService3D]) callers.
##
## The 2D analogue ([signal ManipulationParent.rotated]) also reports a cardinal
## facing; in 3D the consumer decides the facing from the yaw, so only the yaw
## angle is reported here.
##
## [param new_rotation_degrees] This node's resulting yaw ([member Node3D.rotation_degrees].y).
signal rotated(new_rotation_degrees: float)

var _manipulation_state: ManipulationState:
	set(value):
		if _manipulation_state:
			# Clear the dimensional slot this node owns — and only when it
			# still points here, so unbinding never breaks a rig that has
			# since been rebound to a different parent.
			if _manipulation_state.parent_3d == self:
				_manipulation_state.parent_3d = null
			if _manipulation_state.action_performed.is_connected(_on_manipulation_action_performed):
				_manipulation_state.action_performed.disconnect(_on_manipulation_action_performed)

		_manipulation_state = value

		if _manipulation_state:
			_manipulation_state.parent_3d = self
			_manipulation_state.action_performed.connect(_on_manipulation_action_performed)

var _manipulation_settings: ManipulationSettings
var _container: PlacementSession

## Tracks yaw independent of the node transform for [member ManipulatableSettings.disable_rotation_transform]
## sprite-swap workflows (3D mirror).
var _logical_rotation_degrees: float = 0.0

## Ground-carry state for lenient 3D moves (see [method begin_ground_carry]).
## While active, [_process] counter-moves this node's local Y so the carried
## ghost holds ground height under the cursor instead of riding elevated
## hover cells (canopies). Strict (attached/socket) mounts never arm it and
## keep riding the cursor.
var _ground_carry_active: bool = false
var _ground_carry_host: GridPlacementHost = null
var _ground_carry_ghost: Node3D = null
var _ground_carry_offset: float = 0.0
var _ground_carry_ghost_local_y: float = 0.0
var _ground_carry_last_y: float = 0.0

## Mirror of the 2D helper. Returns [code]true[/code] when the active target's
## [member ManipulatableSettings.disable_rotation_transform] is enabled.
func _should_disable_rotation_transform() -> bool:
	if _manipulation_state and _manipulation_state.data and _manipulation_state.data.target:
		var settings: ManipulatableSettings = _manipulation_state.data.target.settings
		if settings:
			return settings.disable_rotation_transform
	return false

func reset() -> void:
	end_ground_carry()
	transform = Transform3D.IDENTITY
	_logical_rotation_degrees = 0.0


func _ready() -> void:
	set_process(false)


## Arms ground-follow for the carried ghost: the ghost keeps
## [param p_offset] above the grid surface under the cursor while the
## positioner (or any ride parent) moves freely in XZ. Disarms on
## [method reset] (manipulation finished/canceled) or [method end_ground_carry].
func begin_ground_carry(p_host: GridPlacementHost, p_ghost: Node3D, p_offset: float) -> void:
	if p_host == null or not is_instance_valid(p_host):
		return
	if p_ghost == null or not is_instance_valid(p_ghost):
		return
	_ground_carry_host = p_host
	_ground_carry_ghost = p_ghost
	_ground_carry_offset = p_offset
	_ground_carry_ghost_local_y = p_ghost.position.y
	_ground_carry_last_y = p_ghost.global_position.y
	_ground_carry_active = true
	set_process(true)


func end_ground_carry() -> void:
	_ground_carry_active = false
	_ground_carry_host = null
	_ground_carry_ghost = null
	if is_node_ready():
		set_process(false)


func _process(_delta: float) -> void:
	if not _ground_carry_active:
		return
	var ride := get_parent() as Node3D
	if ride == null or not is_instance_valid(ride):
		end_ground_carry()
		return
	if _ground_carry_host == null or not is_instance_valid(_ground_carry_host):
		end_ground_carry()
		return
	if _ground_carry_ghost == null or not is_instance_valid(_ground_carry_ghost):
		end_ground_carry()
		return
	# Ground height under the cursor; the host resolves it from the grid
	# column, so scene props never lift the carry.
	var surface: float = _ground_carry_host.move_carry_ground_height(_ground_carry_ghost.global_position)
	if surface == ObjectPlacementGeometry3D.NO_GROUND:
		# No ground under the cursor: hold height; the drop preview red-lights.
		surface = _ground_carry_last_y - _ground_carry_offset
	var carry_y: float = surface + _ground_carry_offset
	_ground_carry_last_y = carry_y
	# Cancel the ride node's Y exactly (yaw-only rotations keep Y decoupled).
	position.y = carry_y - ride.global_position.y - _ground_carry_ghost_local_y

func apply_rotation_clockwise(increment: int = 1) -> int:
	if _container == null:
		return -1
	var grid: GridMap = _get_target_grid()
	if grid == null:
		return -1
	var result: int = PlacementGridRotationUtils3D.rotate_node_clockwise(self, grid, increment)
	rotated.emit(rotation_degrees.y)
	return result


## Applies a free-angle rotation. The first public 3D release is YAW-ONLY
## [param axis] other than [constant Vector3.UP] is explicitly
## rejected (warning + [code]false[/code]) rather than silently applied —
## pitch/roll placement is out of scope until footprint/validation can
## reason about tilted volumes. Returns whether the rotation was applied.
func apply_rotation(degrees: float, axis: Vector3 = Vector3.UP) -> bool:
	if not axis.normalized().is_equal_approx(Vector3.UP):
		PlacementLogger.warn(
			"ManipulationParent3D.apply_rotation: yaw-only in this release; rejected axis %s (use Vector3.UP)" % str(axis))
		return false
	if _should_disable_rotation_transform():
		_logical_rotation_degrees = wrapf(_logical_rotation_degrees + degrees, 0.0, 360.0)
		rotated.emit(_logical_rotation_degrees)
		return true
	var basis_delta: Basis = Basis(axis, deg_to_rad(degrees))
	basis = basis_delta * basis
	_logical_rotation_degrees = rotation_degrees.y
	rotated.emit(rotation_degrees.y)
	return true


func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if _container == null:
		issues.append("ManipulationParent3D has no PlacementSession (call resolve_placement_dependencies first)")
	if _manipulation_state == null:
		issues.append("ManipulationParent3D has no ManipulationState")
	return issues

func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	if p_container == null or p_container.get_states() == null \
		or p_container.get_states().manipulation == null:
		return
	# No-steal bind: a late-arriving parent (split-screen rig, loaded
	# level) must not hijack a session whose slot already holds a live
	# parent — the scene binder calls this for every newcomer. Takeover
	# is allowed only for an empty, freed, or already-self slot; an
	# explicit rig swap clears the slot first.
	var states := p_container.get_states()
	# Untyped fetch: the bound slot may hold a freed rig (teardown frees
	# it under the live session), and a typed fetch can script-error.
	var current_raw := states.manipulation.parent_3d
	if current_raw != null and current_raw != self and is_instance_valid(current_raw):
		PlacementLogger.warn(
			"ManipulationParent3D: refusing to steal the manipulation parent binding; the session already has a live parent.")
		return
	_container = p_container
	if p_container.grid_placement_bundle != null and p_container.grid_placement_bundle.settings != null:
		_manipulation_settings = p_container.grid_placement_bundle.settings.manipulation
	_manipulation_state = states.manipulation

func _get_target_grid() -> GridMap:
	if _container == null:
		return null
	var states: PlacementStates = _container.get_states()
	if states == null or states.targeting == null:
		return null
	return states.targeting.target_map_3d

## Resets on start, finish, and cancel unless settings opt out of
## [member ManipulationSettings.reset_transform_on_manipulation]; an
## unconfigured rig always resets.
func _on_manipulation_action_performed(p_data: ManipulationData) -> void:
	if p_data == null:
		return
	# Transform telemetry shares this channel but owns no lifecycle: a
	# FINISHED rotate must not reset the carry rig it belongs to.
	if not p_data.is_lifecycle_action():
		return
	match p_data.status:
		PlacementEnums.Status.STARTED, PlacementEnums.Status.FINISHED, PlacementEnums.Status.CANCELED:
			if _manipulation_settings == null or _manipulation_settings.reset_transform_on_manipulation:
				reset()
