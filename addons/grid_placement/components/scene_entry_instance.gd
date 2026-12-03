## Remembers which placement entry a placed object was created from.
##
## Added automatically to placed objects when
## [member PlacementSettings.add_entry_instance] is on. Used to rebuild
## objects on load and to look up their build cost.
class_name SceneEntryInstance
extends PlacementSystemsComponent

## Emitted when [member entry_path] changes.
signal entry_path_changed(entry_path: String)

## Path to the placement entry resource ([code].tres[/code] or
## [code].res[/code]) this object was created from.
@export_file("*.tres", "*.res") var entry_path: String:
	set(value):
		if entry_path == value:
			return

		entry_path = value
		entry_path_changed.emit(entry_path)

		if not entry_path.is_empty():
			scene_entry = load(entry_path)

const default_name = "SceneEntryInstance"
const group_name = "SceneEntryInstance"
const _UUID_HEX := "0123456789abcdefABCDEF"
const _UUID_DASH_POSITIONS := [8, 13, 18, 23]

var scene_entry: ScenePlacementEntry

## Stable, persisted instance identifier for this placed object.
## Generated once at first commit; survives save/load, move, rotate,
## flip, demolish preparation, and scene reparenting.
## Uses a UUID-style random ID. Never derived from Object.get_instance_id(),
## node path, transform, or session identity.
## Empty until [method ensure_placement_instance_id] is called.
var placement_instance_id: StringName = &""


## Idempotent: generates a stable UUID-style ID on first call.
## Returns the existing ID if already set. Call this from the
## committed-placement path (grid or smooth, 2D or 3D) exactly once
## per object.
func ensure_placement_instance_id() -> StringName:
	if not is_valid_placement_instance_id(placement_instance_id):
		placement_instance_id = _generate_uuid()
	return placement_instance_id


## First SceneEntryInstance under [param p_node] (recursive), or null.
## Centralizes the identity-child lookup services and tests repeat, so the
## search shape (owned=false, recursive) stays consistent everywhere.
static func find_in(p_node: Node) -> SceneEntryInstance:
	if p_node == null:
		return null
	var found: Array[Node] = p_node.find_children("", "SceneEntryInstance", true, false)
	if found.is_empty():
		return null
	return found[0] as SceneEntryInstance


## Gives a committed root [param p_node] its stable identity: reuses the
## first SceneEntryInstance under it (or [param p_node] itself), otherwise
## adds one, then binds [param p_entry] and ensures the instance id.
static func ensure_on(p_node: Node, p_entry: ScenePlacementEntry) -> SceneEntryInstance:
	var instance := find_in(p_node)
	if instance == null and p_node is SceneEntryInstance:
		instance = p_node as SceneEntryInstance
	if instance == null:
		instance = SceneEntryInstance.new(p_entry.resource_path if p_entry != null else "")
		p_node.add_child(instance)
	if p_entry != null:
		instance.scene_entry = p_entry
	instance.ensure_placement_instance_id()
	return instance


## Returns true only for the persisted 8-4-4-4-12 hexadecimal identity form.
static func is_valid_placement_instance_id(p_id: Variant) -> bool:
	if p_id == null:
		return false
	var value := str(p_id)
	if value.length() != 36:
		return false
	for index: int in range(value.length()):
		if index in _UUID_DASH_POSITIONS:
			if value[index] != "-":
				return false
		elif _UUID_HEX.find(value[index]) < 0:
			return false
	return true


## Generates a UUID-v4-style random string using Godot's cryptographic random
## byte source, with the version and variant bits set explicitly.
static func _generate_uuid() -> StringName:
	var bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
	if bytes.size() != 16:
		return &""
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	var hex := bytes.hex_encode()
	return StringName("%s-%s-%s-%s-%s" % [
		hex.substr(0, 8),
		hex.substr(8, 4),
		hex.substr(12, 4),
		hex.substr(16, 4),
		hex.substr(20, 12),
	])


## Opaque, dimension-neutral restore metadata carried through a save/load round
## trip. The shared component preserves this dictionary exactly as the
## demo's save path merged it in; the internal 3D persistence layer reconstructs
## a typed mount from it and dispatches via the 3D mount service. Empty for
## legacy saves and for purely 2D placements — the 3D subscriber falls back to
## deterministic cell reconstruction from the transform. Kept as a plain
## [Dictionary] so this shipped component does not depend on any 3D type.
var saved_mount_data: Dictionary = {}

## Game-owned save fields carried through a restore/re-save cycle. Plugin-owned
## fields are written after this dictionary and therefore always win conflicts.
var saved_game_data: Dictionary = {}



func _init(p_entry_path: String = "") -> void:
	entry_path = p_entry_path
	add_to_group(group_name)


func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	pass

func validate_setup() -> bool:
	var passing := true

	if not PlacementValidation.check_not_null(self, ["scene_entry"]):
		passing = false

	if not is_in_group(group_name):
		PlacementLogger.warn(
			"SceneEntryInstance is not in group %s even though expected to be so." % group_name
		)
		passing = false

	return passing


## Returns the dictionary used to recreate this object: its name, parent-local
## transform, scene-entry load data, stable ID, and any extra saved_game_data.
## It does not save full scene state or placement-world occupancy; add those
## records in the owning save integration.
## [param p_include_uid] controls whether the scene-entry load data includes a UID.
func save(p_include_uid: bool) -> Dictionary:
	var parent := get_parent()
	var save: Dictionary = saved_game_data.duplicate(true)
	save[Names.INSTANCE_NAME] = parent.name
	save[Names.TRANSFORM] = var_to_str(parent.transform)
	save[Names.ENTRY] = scene_entry.get_load_data(p_include_uid)
	# Persist the stable instance ID.
	if not placement_instance_id.is_empty():
		save[Names.PLACEMENT_INSTANCE_ID] = placement_instance_id
	return save


## Instantiates the saved entry under [param p_instance_parent], restores its
## name, transform, stable ID, and saved extra data, then returns the new root.
## Returns null when required save data is invalid or its ID is duplicated.
## This does not restore placement-world occupancy; use a restore coordinator
## for that. Add game-specific save data through your save integration.
## [param p_duplicate_detector] rejects duplicate IDs in one load batch. Pass an
## empty Dictionary on the first call and reuse it for the rest of that batch.
static func instance_from_save(p_save: Dictionary, p_instance_parent: Node, p_duplicate_detector: Dictionary = {}) -> Node:
	if p_save == null or p_instance_parent == null:
		PlacementLogger.error("SceneEntryInstance.instance_from_save: save data and instance parent are required.")
		return null
	if not p_save.has(Names.INSTANCE_NAME) or not p_save.has(Names.TRANSFORM):
		PlacementLogger.error("SceneEntryInstance.instance_from_save: instance name and transform are required.")
		return null
	if not p_save.has(Names.ENTRY) or not p_save[Names.ENTRY] is Dictionary:
		PlacementLogger.error("SceneEntryInstance.instance_from_save: scene_entry save data must be a Dictionary.")
		return null
	if p_save.has(Names.MOUNT) and not p_save[Names.MOUNT] is Dictionary:
		PlacementLogger.error("SceneEntryInstance.instance_from_save: mount data must be a Dictionary.")
		return null
	var saved_transform: Variant = str_to_var(str(p_save[Names.TRANSFORM]))
	if not saved_transform is Transform3D and not saved_transform is Transform2D:
		PlacementLogger.error("SceneEntryInstance.instance_from_save: transform data is malformed.")
		return null

	var scene_entry: ScenePlacementEntry

	var entry_data := p_save[Names.ENTRY] as Dictionary
	if not entry_data.has(ScenePlacementEntry.Names.FILE_PATH) \
		or not entry_data[ScenePlacementEntry.Names.FILE_PATH] is String \
		or str(entry_data[ScenePlacementEntry.Names.FILE_PATH]).is_empty():
		PlacementLogger.error("SceneEntryInstance.instance_from_save: scene_entry file path is missing.")
		return null
	scene_entry = ScenePlacementEntry.load_resource(entry_data)

	if not is_instance_valid(scene_entry) or scene_entry.packed_scene == null:
		PlacementLogger.error(
			(
				"ScenePlacementEntry resource could not be located or has no packed scene. Instancing of %s failed!"
				% "SceneEntryInstance"
			)
		)
		return null

	# Resolve the final identity before instantiation. This makes duplicate
	# rejection transactional and includes IDs generated for legacy saves.
	#
	# Save-format contract (lifecycle identity):
	#   * Legacy save (no placement_instance_id key, or an empty id that the
	#     save path omitted): restore successfully and generate a fresh, stable
	#     UUID-style ID. Legacy migration must not be blocked by missing identity.
	#   * Current-format save with an empty or malformed placement_instance_id:
	#     fail closed; never silently regenerate. Malformed identity is not
	#     silently regenerated (and a duplicate restored ID fails the same way).
	var restored_id: StringName = &""
	var raw_id: Variant = p_save.get(Names.PLACEMENT_INSTANCE_ID, "")
	var raw_id_text := "" if raw_id == null else str(raw_id)
	var is_current_format: bool = p_save.has(Names.PLACEMENT_INSTANCE_ID)
	if is_current_format and raw_id_text.is_empty():
		# Current-format save that explicitly carried an empty id: malformed.
		PlacementLogger.error("SceneEntryInstance.instance_from_save: empty placement_instance_id is malformed.")
		return null
	if not is_current_format:
		# Legacy save without identity: assign a fresh stable id on restore.
		restored_id = _generate_uuid()
	else:
		if not is_valid_placement_instance_id(raw_id_text):
			PlacementLogger.error((
				"SceneEntryInstance.instance_from_save: malformed placement_instance_id '%s'. "
				+ "Expected 8-4-4-4-12 hexadecimal UUID format.") % [raw_id_text])
			return null
		restored_id = StringName(raw_id_text)
	if not is_valid_placement_instance_id(restored_id):
		PlacementLogger.error("SceneEntryInstance.instance_from_save: failed to create a valid placement identity.")
		return null
	var duplicate_detector: Dictionary = p_duplicate_detector if p_duplicate_detector != null else {}
	if duplicate_detector.has(restored_id):
		PlacementLogger.error((
			"SceneEntryInstance.instance_from_save: duplicate ID '%s' detected. "
			+ "Two placed objects claim the same identity. "
			+ "Check save data integrity or clear the saved state."
		) % [restored_id])
		return null
	duplicate_detector[restored_id] = true

	var instance: Node = scene_entry.packed_scene.instantiate()
	if instance == null:
		duplicate_detector.erase(restored_id)
		PlacementLogger.error("SceneEntryInstance.instance_from_save: packed scene instantiation failed.")
		return null
	if (instance is Node3D and not saved_transform is Transform3D) \
		or (instance is Node2D and not saved_transform is Transform2D) \
		or (not instance is Node3D and not instance is Node2D):
		duplicate_detector.erase(restored_id)
		instance.free()
		PlacementLogger.error("SceneEntryInstance.instance_from_save: saved transform dimension does not match the packed root.")
		return null
	p_instance_parent.add_child(instance)
	instance.name = p_save[Names.INSTANCE_NAME]
	instance.transform = saved_transform

	var mount_dict: Dictionary = p_save.get(Names.MOUNT, {}) as Dictionary
	var game_data := _unknown_save_data(p_save)
	var existing: Array[Node] = instance.find_children("", "SceneEntryInstance", true, false)
	if existing.is_empty():
		var scene_entry_instance := SceneEntryInstance.new(scene_entry.resource_path)
		scene_entry_instance.scene_entry = scene_entry
		scene_entry_instance.placement_instance_id = restored_id
		scene_entry_instance.saved_mount_data = mount_dict.duplicate(true)
		scene_entry_instance.saved_game_data = game_data.duplicate(true)
		instance.add_child(scene_entry_instance)
	else:
		for node: Node in existing:
			var pi := node as SceneEntryInstance
			pi.scene_entry = scene_entry
			pi.placement_instance_id = restored_id
			pi.saved_mount_data = mount_dict.duplicate(true)
			pi.saved_game_data = game_data.duplicate(true)

	return instance


static func _unknown_save_data(p_save: Dictionary) -> Dictionary:
	var data: Dictionary = p_save.duplicate(true)
	for key: String in [
		Names.INSTANCE_NAME,
		Names.TRANSFORM,
		Names.ENTRY,
		Names.MOUNT,
		Names.PLACEMENT_INSTANCE_ID,
	]:
		data.erase(key)
	return data


## Shared name constants
##
## Be very careful about changing these because game saves do not know
## if you change the string key of loaded properties.
class Names:
	const INSTANCE_NAME = "instance_name"
	const ENTRY = "scene_entry"
	const TRANSFORM = "transform"
	## Authoritative placement-registration record (mount type, cell, edge/face
	## keys) merged in by the demo's save path.
	const MOUNT = "mount"
	## Stable persisted instance identifier.
	const PLACEMENT_INSTANCE_ID = "placement_instance_id"
	## Complete dimension/mode/mount/transform authority record.
	const WORLD_RECORD = "placement_world"
	## Keys of the world record itself.
	const DIMENSION = "dimension"
	const COORDINATE_MODE = "coordinate_mode"
	const ORIENTATION = "orientation"
	const SMOOTH_CONSUMED = "smooth_consumed"
