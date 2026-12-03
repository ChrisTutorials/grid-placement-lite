## Marks one 3D grid cell as valid or invalid for the current placement.
##
## Assign [member validity_mesh] and the two materials. Read
## [method is_valid] or connect to [signal valid_changed].
class_name RuleCheckIndicator3D
extends ShapeCast3D

## Emitted when the cell changes between valid and invalid.
signal valid_changed(is_valid: bool)

## Mesh that shows the valid or invalid material. One is created when empty.
@export var validity_mesh: MeshInstance3D:
	set(value):
		validity_mesh = value
		_apply_mesh_visibility()
## Whether [member validity_mesh] is visible. The cell is still checked
## while hidden.
@export var show_indicators: bool = true:
	set(value):
		show_indicators = value
		_apply_mesh_visibility()
## Material shown when the cell is valid.
@export var valid_material: Material
## Material shown when the cell is invalid.
@export var invalid_material: Material

const DEFAULT_TARGET_HEIGHT: float = 2.0

var _valid: bool = true

func _ready() -> void:
	target_position = Vector3(0, -DEFAULT_TARGET_HEIGHT, 0)
	collision_mask = 1
	exclude_parent = true
	if validity_mesh == null:
		validity_mesh = MeshInstance3D.new()
		add_child(validity_mesh)
	_apply_mesh_visibility()

func _apply_mesh_visibility() -> void:
	if is_instance_valid(validity_mesh):
		validity_mesh.visible = show_indicators

func force_shapecast_update() -> void:
	var current := target_position
	target_position = Vector3.ZERO
	target_position = current
# @leaky-allowlist: state node whose setter is the public mutation API; valid_changed is that contract
func set_valid(p_valid: bool) -> void:
	if _valid == p_valid:
		return
	_valid = p_valid
	# The pooled mesh is scene content; an externally freed mesh
	# must read as absent instead of faulting on member access.
	if is_instance_valid(validity_mesh):
		if _valid and valid_material:
			validity_mesh.material_override = valid_material
		elif not _valid and invalid_material:
			validity_mesh.material_override = invalid_material
	valid_changed.emit(_valid)

func is_valid() -> bool:
	return _valid
