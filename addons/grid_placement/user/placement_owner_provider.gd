## The owner provider for a PlacementSession
## All systems, settings, templates, etc contained within correlated with the owners setup.
## You can have multiple PlacementSessions and PlacementOwners within a game if you need multiple full systems running at the same time (multiplayer etc)
##
## 6.3: [PlacementSession] is the single authority. This provider stores the
## session's placer root as a plain [Node]; the legacy [PlacementOwner] node is
## kept only as a scene-authored adapter for that same value.
class_name PlacementOwnerProvider
extends RefCounted

signal owner_changed(owner: PlacementOwner)

## Emitted when the session-bound placer root changes.
signal owner_root_changed(owner_root: Node)

var _owner: PlacementOwner = null

## The session's placer root. Null is valid: placement may run actor-free when
## no enabled rule requires a player.
var _owner_root: Node = null

func _init(p_owner: PlacementOwner = null) -> void:
	if p_owner:
		set_owner(p_owner)
## Sets the owner for this context.[br][br]
## [code]value[/code]: [i]PlacementOwner[/i] - The new owner to set for this context
# @leaky-allowlist: state resource whose setter is the public mutation API; owner_changed is that contract
func set_owner(value: PlacementOwner) -> void:
	if _owner == value:
		return

	_owner = value
	owner_changed.emit(_owner)

## Returns the current owner of this context, or null when none is set or the
## node it pointed at was freed. A freed legacy owner reads as absent, like the
## placer root does: callers that build action data from it must never receive a
## dead reference.
##
## The validity check is the whole test: a freed object already compares equal
## to null, so `_owner != null and not is_instance_valid(_owner)` never fires.
func get_owner() -> PlacementOwner:
	if not is_instance_valid(_owner):
		_owner = null
	return _owner

## Binds the session's authoritative placer root. Null clears it.
func set_owner_root(p_owner_root: Node) -> void:
	var root: Node = p_owner_root if is_instance_valid(p_owner_root) else null
	if _owner_root == root:
		return

	_owner_root = root
	owner_root_changed.emit(root)

## Returns the placer root, or null when placement is actor-free.
## A freed placer reads as null: no caller ever gets a dead reference. The
## validity check is the whole test, for the reason in [method get_owner].
func get_owner_root() -> Node:
	if not is_instance_valid(_owner_root):
		_owner_root = null
	if _owner_root != null:
		return _owner_root
	if not is_instance_valid(_owner):
		return null
	# A freed legacy root reads as no placer, same as a freed session binding.
	return _owner.owner_root if is_instance_valid(_owner.owner_root) else null

## The node consumers act through: the session's placer root when one is bound,
## otherwise the legacy adapter node itself. One resolution, so a scene that
## still carries [PlacementOwner] keeps its old answer and a 6.3 scene with only
## a placer root answers with the actor. Null means genuinely actor-free.
func get_effective_owner() -> Node:
	var root := get_owner_root()
	if root != null:
		return root
	return get_owner()

## Validates the editor configuration before nodes are set up.
## [code]@return[/code]: [i]Array[String][/i] - List of editor validation issues.
func get_editor_issues() -> Array[String]:
	return []

## Validates the runtime configuration after nodes are set up.
## [code]@return[/code]: [i]Array[String][/i] - List of runtime validation issues.
func get_runtime_issues() -> Array[String]:
	var issues : Array[String] = []

	issues.append_array(get_editor_issues())

	# 6.3: an unassigned placer is not an issue by itself. Only the legacy node
	# and the session binding disagreeing is ambiguous, because the session wins.
	if _owner != null and is_instance_valid(_owner) and _owner.owner_root != null \
			and _owner_root != null and _owner.owner_root != _owner_root:
		issues.append("PlacementOwner '%s'.owner_root differs from the session placer root '%s'; the session binding wins. Remove the legacy PlacementOwner node or clear one of the two." % [_owner.name, _owner_root.name])

	return issues
