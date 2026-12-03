class_name Manipulatable
extends PlacementSystemsComponent
## Makes a placed object movable, rotatable, flippable, and demolishable.
##
## Add it as a child of the object and point [member root] at the object.
## [member settings] decides which actions are allowed.

## Marks this script to be kept on preview instances during placement.
const keep_during_preview = true

## Emitted when a move or other manipulation of this 2D object finishes, so
## the object can react. Passes the transform before and after.
signal manipulation_finished(old_transform: Transform2D, new_transform: Transform2D)
## 3D version of [signal manipulation_finished].
signal manipulation_finished_3d(old_transform: Transform3D, new_transform: Transform3D)

## Which actions are allowed on this object (move, rotate, flip, demolish)
## and the extra rules a move must pass.
@export var settings : ManipulatableSettings

## Optional. The cost rule used to work out the refund when this object is
## demolished. Point it at the same [SpendMaterialsRuleById] resource used to
## build the object so the cost is defined in one place.[br][br]
## Objects placed from a [ScenePlacementEntry] can leave this empty; their cost
## is found through [SceneEntryInstance]. See [method BuildCost.resolve_for].
@export var build_cost_rule: SpendMaterialsRuleById

## The object that gets moved, rotated, flipped, or demolished. Usually the
## parent of this node.
@export var root : Node :
	set(value):
		if root != null:
			root.tree_exiting.disconnect(_on_root_exiting)

		root = value

		if root != null:
			root.tree_exiting.connect(_on_root_exiting)


func resolve_placement_dependencies(p_container : PlacementSession) -> void:
	pass

## Returns true if the configured root is an ancestor (direct or indirect) of this Manipulatable node.
func is_root_hierarchy_valid() -> bool:
	if root == null:
		return false
	var current: Node = self
	while current != null:
		if current == root:
			return true
		current = current.get_parent()
	return false

## Creates a copy of the manipulatable root with the specified name postfix.
## This does NOT set the parent of the root and returns the copied manipulatable.[br][br]
## [code]p_name_postfix[/code]: [i]String[/i] - Name postfix to append to the duplicated root's name
func create_copy(p_name_postfix : String) -> Manipulatable:
	if root == null or not is_instance_valid(root):
		PlacementLogger.error("Manipulatable: create_copy() with no root; object is not configured for manipulation.")
		return null
	var copy := root.duplicate()
	copy.name = "%s%s" % [root.name, p_name_postfix]
	var copy_manipulatable : Manipulatable = PlacementSearchUtils.find_first(copy, Manipulatable)
	if copy_manipulatable == null:
		PlacementLogger.error("Manipulatable: create_copy() duplicated root '%s' has no Manipulatable; freeing copy." % root.name)
		copy.free()
		return null
	copy_manipulatable.root = copy
	return copy_manipulatable

## Returns the tile check rules that apply when moving this object.
## Gets move rules from the manipulatable settings, or empty array if no settings.
func get_move_rules() -> Array[TileCheckRule]:
	if settings:
		return settings.move_rules
	else:
		return []

## Returns true if this object can be demolished based on its settings.
## Checks the demolishable flag in the manipulatable settings.
func is_demolishable() -> bool:
	if settings && settings.demolishable:
		return true
	else:
		return false

## Returns true if this object can be moved based on its settings.
## Checks the movable flag in the manipulatable settings.
func is_movable() -> bool:
	if settings && settings.movable:
		return true
	else:
		return false

## Validates that the manipulatable component is properly configured.
## Returns true if setup is valid, false if required properties are missing.
func validate_setup() -> bool:
	var issues := get_issues()
	for issue in issues:
		PlacementLogger.warn(issue)
	return issues.size() == 0

func get_issues() -> Array[String]:
	var issues : Array[String] = []
	var null_issues : Array[String] = PlacementValidation.check_not_null(self, ["root"])
	issues.append_array(null_issues)

	if null_issues.is_empty() && not is_root_hierarchy_valid():
		issues.append("Root '%s' is not an ancestor of '%s'." % [root, self])

	return issues

## SIMPLIFIED API: Completes a manipulation in a single call with proper ordering.
## This method handles transform application, calculates before/after states, and emits completion signals.
## Replaces the complex multi-step process with proper ordering guarantees.
##
## [param p_position] Final world position for the root object
## [param p_rotation] Accumulated rotation in radians from ManipulationParent
## [param p_scale] Accumulated scale (may include negative values for flips)
## [param p_old_transform] Transform2D before manipulation (for signal)
## [param p_move_data] ManipulationData for context (optional, for future extensibility)
func complete_manipulation(
	p_position: Vector2,
	p_rotation: float,
	p_scale: Vector2,
	p_old_transform: Transform2D,
	p_move_data: ManipulationData = null
) -> void:
	# Step 1: Apply transforms (preserves flip semantics)
	_apply_manipulation_transforms(p_position, p_rotation, p_scale)

	# Step 2: Calculate new transform AFTER applying changes
	var new_transform: Transform2D = root.global_transform if root else Transform2D.IDENTITY

	# Step 3: Emit completion signal with before/after transforms
	manipulation_finished.emit(p_old_transform, new_transform)


## 3D counterpart used by [ManipulationService3D]. Kept separate from the
## legacy 2D method so existing 2D signal and transform types remain strict.
func complete_manipulation_3d(
	p_position: Vector3,
	p_basis: Basis,
	p_scale: Vector3,
	p_old_transform: Transform3D,
	_p_move_data: ManipulationData = null,
) -> void:
	var root_3d := root as Node3D
	if root_3d == null or not is_instance_valid(root_3d):
		PlacementLogger.error("[Manipulatable.complete_manipulation_3d] Root must be a valid Node3D")
		return
	root_3d.global_transform = Transform3D(p_basis.scaled(p_scale), p_position)
	manipulation_finished_3d.emit(p_old_transform, root_3d.global_transform)

func _on_root_exiting() -> void:
	root = null

## Applies manipulation transforms (position, rotation, scale) to the root object.
## This method preserves flip semantics by applying rotation and scale separately,
## preventing Godot's Transform2D normalization from converting negative scale to rotation.
##
## CRITICAL: This must be called BEFORE ManipulationParent.reset() is called,
## because reset() clears the accumulated transforms.
##
## [param p_position] Final world position for the root object
## [param p_rotation] Accumulated rotation in radians from ManipulationParent
## [param p_scale] Accumulated scale (may include negative values for flips)
func _apply_manipulation_transforms(p_position: Vector2, p_rotation: float, p_scale: Vector2) -> void:
	if root == null or not is_instance_valid(root):
		PlacementLogger.error("[Manipulatable.apply_manipulation_transforms] Cannot apply transforms: root is null or invalid")
		return

	if not root is Node2D:
		PlacementLogger.error("[Manipulatable.apply_manipulation_transforms] Root must be Node2D, got: %s" % root.get_class())
		return

	var root_2d := root as Node2D

	# Apply transforms in specific order to preserve flip semantics:
	# 1. Position (world space)
	# 2. Rotation (local)
	# 3. Scale (local, preserves negative values for flips)
	root_2d.global_position = p_position
	root_2d.rotation = p_rotation
	root_2d.scale = p_scale
