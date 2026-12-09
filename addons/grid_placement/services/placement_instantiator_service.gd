## Scene-free placement instantiator service.
##
## Replaces the old PlacementInstantiator Node class (removed in 6.0).
## 2 add_child calls preserved: the parent is read from
## _placement_state.placed_parent, which the host wires in resolve_dependencies.
##
## Hosted by GridPlacementHost.
class_name PlacementInstantiatorService
extends RefCounted

var _indicator_context: IndicatorContext
var _placement_state: PlacementState
var _placement_settings: PlacementSettings

const DEFAULT_NAME = "PlacementInstantiator"
const WARNING_INVALID_ENTRY = "Invalid scene_entry resource. Can't instantiate. [%s]"
const WARNING_NO_PREVIEW = "No preview instance provided to instantiate from. Returning null."

## Issues from the last [method instantiate_building] whose rules failed to
## apply (for example a spend that came up short). The instance was removed
## again and null returned; the build orchestrator reports these.
var last_apply_issues: Array[String] = []

## Resolves dependencies from the composition container.
func resolve_placement_dependencies(p_container: PlacementSession) -> bool:
	_indicator_context = p_container.get_contexts().indicator
	_placement_state = p_container.get_states().building
	_placement_settings = p_container.grid_placement_bundle.settings.building
	return get_runtime_issues().is_empty()

## Returns runtime validation issues (empty when valid).
func get_runtime_issues() -> Array[String]:
	return PlacementValidation.check_not_null(self, ["_indicator_context", "_placement_state", "_placement_settings"])

## Instantiates a ScenePlacementEntry's scene, sets its properties, and adds it to the world.
func instantiate_building(p_entry: ScenePlacementEntry, p_preview: Node2D) -> Node2D:
	last_apply_issues = []
	if not is_instance_valid(p_entry):
		PlacementLogger.warn(WARNING_INVALID_ENTRY % p_entry)
		return null
	if not is_instance_valid(p_preview):
		PlacementLogger.warn(WARNING_NO_PREVIEW)
		return null
	var instance := p_entry.packed_scene.instantiate()
	# Last hook before the instance enters the tree: a consumer (or the game
	# authority bridge) can configure the node before _ready runs. Purely
	# observational for the plugin; listeners must not decide placement truth.
	if instance is Node2D and _placement_state != null:
		_placement_state.pre_instance_added.emit(instance)
	# Seat BEFORE tree entry so the body registers with the physics server at
	# its final transform. Seating after add_child leaves the server holding
	# the pre-seat transform until the next physics frame, and a synchronous
	# multi-commit loop (object LINE/RECTANGLE drags) validates later cells
	# against those stale positions and phantom-rejects them (#1633).
	instance.transform = _placement_state.placed_parent.global_transform.affine_inverse() * p_preview.global_transform
	_placement_state.placed_parent.add_child(instance)
	instance.owner = _placement_state.placed_parent
	transfer_preview_facing(instance, p_preview)
	instance.name = p_entry.get_packed_root_name()
	if (
		_placement_settings.add_entry_instance
		and not PlacementSearchUtils.find_first(instance, SceneEntryInstance)
	):
		var scene_entry_instance := SceneEntryInstance.new(p_entry.resource_path)
		scene_entry_instance.name = SceneEntryInstance.default_name
		instance.add_child(scene_entry_instance)
	var scene_entry_instance := PlacementSearchUtils.find_first(instance, SceneEntryInstance) as SceneEntryInstance
	if scene_entry_instance != null:
		scene_entry_instance.scene_entry = p_entry
		scene_entry_instance.ensure_placement_instance_id()
	if instance != null and is_instance_valid(_indicator_context):
		# Rules apply after validation passed. A rule can still fail here (a
		# provider that removes less than it reported). Its issues used to be
		# dropped, so the object stayed placed and unpaid; undo the instance
		# and hand the issues to the caller instead.
		var apply_issues := _indicator_context.get_manager().apply_rules()
		if not apply_issues.is_empty():
			last_apply_issues = apply_issues
			PlacementLogger.warn("[PlacementInstantiatorService] rules failed to apply; placement undone: %s" % str(apply_issues))
			if instance.get_parent() != null:
				instance.get_parent().remove_child(instance)
			instance.free()
			return null
	return instance


## Carries the preview's logical facing into the committed copy.
##
## With ManipulatableSettings.disable_rotation_transform, the preview's node
## transform stays identity while the ManipulationParent tracks facing
## logically, so the transform copy above cannot carry it. When the placed
## root opts in via set_facing(CardinalDirection), present the preview's
## logical cardinal from the same source of truth the ghost renders. Roots
## without the hook (today's consumers) are untouched, and the transform
## transfer they rely on is unchanged.
##
## Shared by the build commit above and the MOVE commit in
## [ManipulationService2D]: a move carries a manipulation copy under the
## same parent, and committing only repositions the source transform, so
## without this transfer a rotation applied mid-carry dies with the freed
## copy and the placed object keeps its pre-grab facing.
static func transfer_preview_facing(p_instance: Node, p_preview: Node) -> void:
	if p_instance == null or not p_instance.has_method("set_facing"):
		return
	var cardinal := _preview_logical_cardinal(p_preview)
	if cardinal < 0:
		return
	p_instance.call("set_facing", cardinal)


## Nearest cardinal of the ManipulationParent the preview is parented under,
## or -1 when the preview carries no logical facing (non-manipulated path).
static func _preview_logical_cardinal(p_preview: Node) -> int:
	var ancestor: Node = p_preview.get_parent() if p_preview != null else null
	while ancestor != null:
		if ancestor is ManipulationParent:
			return int((ancestor as ManipulationParent).get_cardinal())
		ancestor = ancestor.get_parent()
	return -1
