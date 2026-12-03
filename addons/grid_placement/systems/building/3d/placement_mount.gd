class_name PlacementMount
extends RefCounted

## Typed value object for how a placed 3D object is mounted.
##
## Replaces the untyped mount sub-dictionary that passed between
## [ObjectPlacementService3D] (save side) and [code]Demo3DPlacement
## ._on_placed_objects_restored[/code] (restore side). The mount type, cell,
## and edge/face keys now live on a typed object with a single
## [method apply_to] dispatch entry point, so adding a mount type (e.g. a
## corner socket) is a one-file change instead of editing the service, the
## persistence layer, and the demo reader.
##
## The placed [ScenePlacementEntry] is carried on [member entry] for the
## in-memory SAVE path ([method ObjectPlacementService3D.get_save_metadata]
## reads it), but it is intentionally EXCLUDED from [method to_dict] — a
## [Resource] does not survive a JSON round-trip, so on LOAD the entry is
## NOT in the saved dict and [method from_dict] leaves it null. The restore
## side therefore supplies the entry explicitly: the demo reads it from
## [member SceneEntryInstance.scene_entry] and passes it to [method apply_to],
## exactly as the earlier restore did. The on-disk / cross-boundary
## representation stays a [Dictionary] (the save contract + its
## contract test are preserved): [method to_dict] / [method from_dict] own
## the string-key serialization, and [method get_save_metadata] still
## returns the [code]{ "mount": {...}, "entry": ... }[/code] shape.

enum Type { CELL, EDGE, FACE, CORNER, TOP }

## String keys used by [method to_dict] / [method from_dict]. Centralized
## so the service, persistence layer, and demo never spell them inline.
const KEY_TYPE := "type"
const KEY_CELL := "cell"
const KEY_EDGE := "edge"
const KEY_FACE_NORMAL := "face_normal"
const KEY_CORNER := "corner"
const KEY_YAW_STEPS := "yaw_steps"

const _TYPE_NAMES := {
	Type.CELL: "cell", Type.EDGE: "edge", Type.FACE: "face", Type.CORNER: "corner", Type.TOP: "top"
}

var type: int = Type.CELL
var cell: Vector3i = Vector3i.ZERO
var edge: Vector3i = Vector3i.ZERO
var face_normal: Vector3i = Vector3i.ZERO
var corner: Vector3i = Vector3i.ZERO
## Fixed 90-degree yaw steps for cell mounts. A negative value means the
## source save predates yaw metadata and must recover it from the transform.
var yaw_steps: int = 0
## In-memory only (save path). Null after a JSON [method from_dict].
var entry: ScenePlacementEntry = null


static func for_cell(p_cell: Vector3i, p_entry: ScenePlacementEntry, p_yaw_steps: int = 0) -> PlacementMount:
	var m := PlacementMount.new()
	m.type = Type.CELL
	m.cell = p_cell
	m.yaw_steps = posmod(p_yaw_steps, 4)
	m.entry = p_entry
	return m


static func for_edge(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> PlacementMount:
	var m := PlacementMount.new()
	m.type = Type.EDGE
	m.cell = p_cell
	m.edge = p_edge
	m.entry = p_entry
	return m


static func for_face(p_cell: Vector3i, p_face_normal: Vector3i, p_entry: ScenePlacementEntry) -> PlacementMount:
	var m := PlacementMount.new()
	m.type = Type.FACE
	m.cell = p_cell
	m.face_normal = p_face_normal
	m.entry = p_entry
	return m


static func for_top(p_cell: Vector3i, p_edge: Vector3i, p_entry: ScenePlacementEntry) -> PlacementMount:
	var m := PlacementMount.new()
	m.type = Type.TOP
	m.cell = p_cell
	m.edge = p_edge
	m.entry = p_entry
	return m


static func for_corner(p_cell: Vector3i, p_corner: Vector3i, p_entry: ScenePlacementEntry) -> PlacementMount:
	var m := PlacementMount.new()
	m.type = Type.CORNER
	m.cell = p_cell
	m.corner = p_corner
	m.entry = p_entry
	return m


## Serializes to the legacy string-keyed dict (cell/edge/face_normal stored
## via [method var_to_str] for round-trip fidelity with existing saves).
## NOTE: [member entry] is deliberately NOT serialized (see class doc).
func to_dict() -> Dictionary:
	var d := {KEY_TYPE: _TYPE_NAMES[type], KEY_CELL: _as_cell_str(cell)}
	match type:
		Type.CELL:
			d[KEY_YAW_STEPS] = yaw_steps
		Type.EDGE:
			d[KEY_EDGE] = _as_cell_str(edge)
		Type.FACE:
			d[KEY_FACE_NORMAL] = _as_cell_str(face_normal)
		Type.TOP:
			d[KEY_EDGE] = _as_cell_str(edge)
		Type.CORNER:
			d[KEY_CORNER] = _as_cell_str(corner)
	return d


## Reconstructs a mount from a saved dict. Returns [code]null[/code] for an
## empty/missing record so the caller can fall back to legacy
## cell-from-world-position reconstruction. [member entry] is left null —
## the restore side supplies the entry to [method apply_to].
static func from_dict(p_dict: Dictionary) -> PlacementMount:
	if p_dict.is_empty():
		return null
	if not is_valid_dict(p_dict):
		return null
	var m := PlacementMount.new()
	match str(p_dict.get(KEY_TYPE, "cell")):
		"edge":
			m.type = Type.EDGE
		"face":
			m.type = Type.FACE
		"top":
			m.type = Type.TOP
		"corner":
			m.type = Type.CORNER
		_:
			m.type = Type.CELL
	m.cell = _read_vec3i(p_dict.get(KEY_CELL))
	m.edge = _read_vec3i(p_dict.get(KEY_EDGE))
	m.face_normal = _read_vec3i(p_dict.get(KEY_FACE_NORMAL))
	m.corner = _read_vec3i(p_dict.get(KEY_CORNER))
	m.yaw_steps = int(p_dict[KEY_YAW_STEPS]) if p_dict.has(KEY_YAW_STEPS) else -1
	return m


## Validates the serialized mount shape before a restore stages a node. Empty
## dictionaries remain the legacy "derive CELL from transform" marker.
static func is_valid_dict(p_value: Variant) -> bool:
	if not p_value is Dictionary:
		return false
	var p_dict := p_value as Dictionary
	if p_dict.is_empty():
		return true
	var type_name := str(p_dict.get(KEY_TYPE, "cell"))
	if type_name != "cell" and type_name != "edge" and type_name != "face" \
		and type_name != "top" and type_name != "corner":
		return false
	if not p_dict.has(KEY_CELL) or not _is_vec3i_value(p_dict[KEY_CELL]):
		return false
	match type_name:
		"cell":
			if p_dict.has(KEY_YAW_STEPS) and not _is_yaw_value(p_dict[KEY_YAW_STEPS]):
				return false
		"edge":
			if not p_dict.has(KEY_EDGE) or not _is_vec3i_value(p_dict[KEY_EDGE]):
				return false
			var edge_value := _read_vec3i(p_dict[KEY_EDGE])
			if absi(edge_value.x) + absi(edge_value.z) != 1 or edge_value.y != 0:
				return false
		"face":
			if not p_dict.has(KEY_FACE_NORMAL) or not _is_vec3i_value(p_dict[KEY_FACE_NORMAL]):
				return false
			if not ObjectPlacementGeometry3D.is_cardinal_face_normal(
				_read_vec3i(p_dict[KEY_FACE_NORMAL])):
				return false
		"top":
			if not p_dict.has(KEY_EDGE) or not _is_vec3i_value(p_dict[KEY_EDGE]):
				return false
			if not ObjectPlacementGeometry3D.is_top_edge(_read_vec3i(p_dict[KEY_EDGE])):
				return false
		"corner":
			if not p_dict.has(KEY_CORNER) or not _is_vec3i_value(p_dict[KEY_CORNER]):
				return false
			if not ObjectPlacementGeometry3D.is_cell_corner(_read_vec3i(p_dict[KEY_CORNER])):
				return false
	return true


## Re-registers this mount on [param p_service] for [param p_node], using
## [param p_entry] for the per-entry snap/height data — the single dispatch
## point that replaces the demo's string-keyed [code]match[/code].
func apply_to(
	p_service: ObjectPlacementService3D,
	p_node: Node3D,
	p_entry: ScenePlacementEntry,
) -> bool:
	if p_service == null or p_node == null or p_entry == null:
		return false
	match type:
		Type.EDGE:
			return p_service.rehydrate_edge_object(p_node, cell, edge, p_entry)
		Type.FACE:
			return p_service.rehydrate_face_object(p_node, cell, face_normal, p_entry)
		Type.TOP:
			return p_service.rehydrate_top_object(p_node, cell, edge, p_entry)
		Type.CORNER:
			return p_service.rehydrate_corner_object(p_node, cell, corner, p_entry)
		_:
			return p_service.rehydrate_cell_object(p_node, cell, p_entry, yaw_steps)
	return false


## Local projection staging used only by the coordinated 3D restore boundary.
## It deliberately has no public switch that can bypass world authority.
func _apply_to_local(
	p_service: ObjectPlacementService3D,
	p_node: Node3D,
	p_entry: ScenePlacementEntry,
) -> bool:
	if p_service == null or p_node == null or p_entry == null:
		return false
	return p_service._rehydrate_mount_local(p_node, self, p_entry)


## Stores a cell as a [method var_to_str] string for the legacy dict form,
## but passes an already-string value through unchanged so an in-memory
## dict (which may carry a live Vector3i) serializes identically to a
## JSON-parsed one.
static func _as_cell_str(p_value: Variant) -> String:
	if p_value is String:
		return p_value as String
	return var_to_str(p_value)


## Reads a Vector3i that may arrive either as a real [Vector3i] (in-memory
## save dict) or as a [method var_to_str] string (JSON round-trip), so the
## mount reconstructs identically through both persistence paths.
static func _read_vec3i(p_value: Variant) -> Vector3i:
	if p_value is Vector3i:
		return p_value as Vector3i
	if p_value is String and not (p_value as String).is_empty():
		var parsed: Variant = str_to_var(p_value as String)
		if parsed is Vector3i:
			return parsed as Vector3i
	return Vector3i.ZERO


static func _is_vec3i_value(p_value: Variant) -> bool:
	if p_value is Vector3i:
		return true
	if p_value is String and not (p_value as String).is_empty():
		return str_to_var(p_value as String) is Vector3i
	return false


static func _is_yaw_value(p_value: Variant) -> bool:
	if not p_value is int and not p_value is float:
		return false
	var numeric_yaw := float(p_value)
	if not is_equal_approx(numeric_yaw, roundf(numeric_yaw)):
		return false
	var yaw := int(numeric_yaw)
	return yaw >= -1 and yaw < 4
