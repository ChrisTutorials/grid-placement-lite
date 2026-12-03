## @deprecated 6.3: bind [member GridPositioner2D.placer_root] (or call
## [method PlacementSession.set_placer_root]) instead of adding this node.
##
## Legacy adapter that marked which character is doing the placing. The session
## owns the placer now, and placement is actor-free until an enabled rule needs
## a player, so no scene node is required.[br][br]
## Kept so 6.2-authored scenes (and serialized [code].tscn[/code] files) keep
## loading and behaving: adding one still binds its [member owner_root] to the
## session, and the session prefers an explicit placer binding over it.
## New scenes should not add this node; the shipped demos no longer do.
class_name PlacementOwner
extends PlacementSystemsComponent

## Emitted when [member owner_root] changes.
signal root_changed(new_root: Node)

#region Properties
## The character doing the placing, such as the player, an NPC, or an AI
## agent.
@export var owner_root: Node :
	set(value):
		if owner_root == value:
			return

		owner_root = value
		root_changed.emit(owner_root)
#endregion

#region Internal
var _context: PlacementOwnerProvider
#endregion

## Editor hint for scenes that still carry the legacy node.
func _get_configuration_warnings() -> PackedStringArray:
	return PackedStringArray([
		"PlacementOwner is deprecated in 6.3: set GridPositioner2D/3D.placer_root "
		+ "(or call PlacementSession.set_placer_root) and remove this node.",
	])

## Initialize with an optional owner root node.[br][br]
## [code]p_owner_root[/code]: [i]Node[/i] - Root node that owns this building context (optional)
func _init(p_owner_root : Node = null) -> void:
	if p_owner_root:
		owner_root = p_owner_root

## Resolve dependencies from the composition container.[br][br]
## [code]p_container[/code]: [i]PlacementSession[/i] - Container with system dependencies and context
func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	_context = p_container.get_contexts().owner
	_context.set_owner(self)

	var validation_issues := get_runtime_issues()
	if not validation_issues.is_empty():
		for issue in validation_issues:
			PlacementLogger.warn("PlacementOwner validation: " + issue)

## Validates that all required dependencies and properties are properly set.
## Returns validation issues if dependencies are missing, empty array if valid.[br][br]
## [code]return[/code]: [i]Array[String][/i] - List of validation issues (empty if valid)
func get_runtime_issues() -> Array[String]:
	return PlacementValidation.check_not_null(self, ["_context", "owner_root"])
