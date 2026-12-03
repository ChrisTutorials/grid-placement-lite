## Typed projection bundle for one committed Grid Placement record.
##
## Replaces the internal `Dictionary` that carried every projection payload
## under opaque `StringName` keys. Known projections are statically typed
## fields; unknown names (test hooks, future adapters) ride in `_extra` so
## the registry stays open without losing type safety on the hot paths.
##
## Save boundary note: only `smooth_consumed` (via `to_save_data`) and
## `mount_socket` (via `mount.to_dict()`) cross the save boundary. Runtime
## objects (`smooth_occupancy`, `grid_occupancy` entries) are rebuilt on
## restore and never serialized here.
class_name PlacementWorldProjections
extends RefCounted

var identity_lookup: StringName = &""
var mount_socket: Dictionary = {}
## 3D GRID cells, or a 2D Entry2D when the record is 2D GRID. Variant by
## contract: the registry never inspects it, adapters own the payload.
var grid_occupancy: Variant = null
## SMOOTH occupancy entry (Entry3D / Entry2D) or null. Variant by contract.
var smooth_occupancy: Variant = null
## Presence is tracked separately: writers store the key even when no socket
## is consumed, mirroring the legacy Dictionary, so counts stay stable.
var has_smooth_consumed: bool = false
var smooth_consumed: String = ""
var mount_provider_faces: Array[Vector3i] = []

var has_edge_socket: bool = false
var edge_socket: Vector3i
var has_face_socket: bool = false
var face_socket: Vector4i
var has_top_socket: bool = false
var top_socket: Vector3i
var has_corner_socket: bool = false
var corner_socket: Vector3i
var has_surface_socket: bool = false
var surface_socket: String = ""

var has_generation_callback: bool = false
var generation_callback: int = 0

## Opaque overflow for test hooks and future adapters. Never read on hot
## paths; prefer the typed fields above.
var _extra: Dictionary = {}


static func empty() -> PlacementWorldProjections:
	return PlacementWorldProjections.new()


## Normalizes the legacy `Dictionary` payload (or an existing bundle) into a
## typed bundle. Unknown keys land in `_extra` instead of being dropped, so
## projection hooks keep working during the migration.
static func from_variant(p_value: Variant) -> PlacementWorldProjections:
	if p_value is PlacementWorldProjections:
		return (p_value as PlacementWorldProjections).duplicate()
	var bundle := PlacementWorldProjections.new()
	if p_value is Dictionary:
		for key: Variant in (p_value as Dictionary).keys():
			bundle.set_projection(StringName(str(key)), (p_value as Dictionary)[key])
	return bundle


func duplicate() -> PlacementWorldProjections:
	var copy := PlacementWorldProjections.new()
	copy.identity_lookup = identity_lookup
	copy.mount_socket = mount_socket.duplicate(true)
	copy.grid_occupancy = _duplicate_payload(grid_occupancy)
	copy.smooth_occupancy = _duplicate_payload(smooth_occupancy)
	copy.has_smooth_consumed = has_smooth_consumed
	copy.smooth_consumed = smooth_consumed
	copy.mount_provider_faces = mount_provider_faces.duplicate()
	copy.has_edge_socket = has_edge_socket
	copy.edge_socket = edge_socket
	copy.has_face_socket = has_face_socket
	copy.face_socket = face_socket
	copy.has_top_socket = has_top_socket
	copy.top_socket = top_socket
	copy.has_corner_socket = has_corner_socket
	copy.corner_socket = corner_socket
	copy.has_surface_socket = has_surface_socket
	copy.surface_socket = surface_socket
	copy.has_generation_callback = has_generation_callback
	copy.generation_callback = generation_callback
	copy._extra = _extra.duplicate(true)
	return copy


static func _duplicate_payload(p_value: Variant) -> Variant:
	if p_value is Array:
		return (p_value as Array).duplicate(true)
	if p_value is Dictionary:
		return (p_value as Dictionary).duplicate(true)
	return p_value


func has_projection(p_name: StringName) -> bool:
	match p_name:
		&"identity_lookup":
			return not identity_lookup.is_empty()
		&"mount_socket":
			return not mount_socket.is_empty()
		&"grid_occupancy":
			return grid_occupancy != null
		&"smooth_occupancy":
			return smooth_occupancy != null
		&"smooth_consumed":
			return has_smooth_consumed
		&"mount_provider_faces":
			return not mount_provider_faces.is_empty()
		&"edge_socket":
			return has_edge_socket
		&"face_socket":
			return has_face_socket
		&"top_socket":
			return has_top_socket
		&"corner_socket":
			return has_corner_socket
		&"surface_socket":
			return has_surface_socket
		&"generation_callback":
			return has_generation_callback
	return _extra.has(p_name)


func get_projection(p_name: StringName, p_default: Variant = null) -> Variant:
	# Typed fields win; a mistyped legacy payload stashed in _extra still
	# reads back so hooks and old tests see exactly what was registered.
	var fallback: Variant = _extra.get(p_name, p_default)
	match p_name:
		&"identity_lookup":
			return identity_lookup if not identity_lookup.is_empty() else fallback
		&"mount_socket":
			return mount_socket if not mount_socket.is_empty() else fallback
		&"grid_occupancy":
			return grid_occupancy if grid_occupancy != null else fallback
		&"smooth_occupancy":
			return smooth_occupancy if smooth_occupancy != null else fallback
		&"smooth_consumed":
			if has_smooth_consumed:
				return smooth_consumed
			return fallback if fallback != null else ""
		&"mount_provider_faces":
			return mount_provider_faces if not mount_provider_faces.is_empty() else fallback
		&"edge_socket":
			return edge_socket if has_edge_socket else fallback
		&"face_socket":
			return face_socket if has_face_socket else fallback
		&"top_socket":
			return top_socket if has_top_socket else fallback
		&"corner_socket":
			return corner_socket if has_corner_socket else fallback
		&"surface_socket":
			return surface_socket if has_surface_socket else fallback
		&"generation_callback":
			return generation_callback if has_generation_callback else fallback
	return _extra.get(p_name, p_default)


func set_projection(p_name: StringName, p_value: Variant) -> void:
	match p_name:
		&"identity_lookup":
			identity_lookup = StringName(str(p_value))
		&"mount_socket":
			if p_value is Dictionary:
				mount_socket = (p_value as Dictionary).duplicate(true)
				_extra.erase(p_name)
			else:
				mount_socket = {}
				_extra[p_name] = p_value
		&"grid_occupancy":
			grid_occupancy = p_value
		&"smooth_occupancy":
			smooth_occupancy = p_value
		&"smooth_consumed":
			smooth_consumed = str(p_value)
			has_smooth_consumed = true
			_extra.erase(p_name)
		&"mount_provider_faces":
			if p_value == null or p_value is Array:
				mount_provider_faces.assign([] if p_value == null else (p_value as Array).duplicate())
				_extra.erase(p_name)
			else:
				mount_provider_faces = []
				_extra[p_name] = p_value
		&"edge_socket":
			if p_value is Vector3i:
				edge_socket = p_value
				has_edge_socket = true
				_extra.erase(p_name)
			else:
				has_edge_socket = false
				_extra[p_name] = p_value
		&"face_socket":
			if p_value is Vector4i:
				face_socket = p_value
				has_face_socket = true
				_extra.erase(p_name)
			else:
				has_face_socket = false
				_extra[p_name] = p_value
		&"top_socket":
			if p_value is Vector3i:
				top_socket = p_value
				has_top_socket = true
				_extra.erase(p_name)
			else:
				has_top_socket = false
				_extra[p_name] = p_value
		&"corner_socket":
			if p_value is Vector3i:
				corner_socket = p_value
				has_corner_socket = true
				_extra.erase(p_name)
			else:
				has_corner_socket = false
				_extra[p_name] = p_value
		&"surface_socket":
			surface_socket = str(p_value)
			has_surface_socket = true
		&"generation_callback":
			if p_value is int:
				generation_callback = p_value
				has_generation_callback = true
				_extra.erase(p_name)
			else:
				has_generation_callback = false
				_extra[p_name] = p_value
		_:
			_extra[p_name] = p_value


func erase_projection(p_name: StringName) -> void:
	match p_name:
		&"identity_lookup":
			identity_lookup = &""
		&"mount_socket":
			mount_socket = {}
		&"grid_occupancy":
			grid_occupancy = null
		&"smooth_occupancy":
			smooth_occupancy = null
		&"smooth_consumed":
			has_smooth_consumed = false
			smooth_consumed = ""
		&"mount_provider_faces":
			mount_provider_faces = []
		&"edge_socket":
			has_edge_socket = false
		&"face_socket":
			has_face_socket = false
		&"top_socket":
			has_top_socket = false
		&"corner_socket":
			has_corner_socket = false
		&"surface_socket":
			has_surface_socket = false
			surface_socket = ""
		&"generation_callback":
			has_generation_callback = false
			generation_callback = 0
		_:
			_extra.erase(p_name)


func projection_keys() -> Array[StringName]:
	var keys: Array[StringName] = []
	if not identity_lookup.is_empty():
		keys.append(&"identity_lookup")
	if not mount_socket.is_empty():
		keys.append(&"mount_socket")
	if grid_occupancy != null:
		keys.append(&"grid_occupancy")
	if smooth_occupancy != null:
		keys.append(&"smooth_occupancy")
	if has_smooth_consumed:
		keys.append(&"smooth_consumed")
	if not mount_provider_faces.is_empty():
		keys.append(&"mount_provider_faces")
	if has_edge_socket:
		keys.append(&"edge_socket")
	if has_face_socket:
		keys.append(&"face_socket")
	if has_top_socket:
		keys.append(&"top_socket")
	if has_corner_socket:
		keys.append(&"corner_socket")
	if has_surface_socket:
		keys.append(&"surface_socket")
	if has_generation_callback:
		keys.append(&"generation_callback")
	for key: Variant in _extra.keys():
		keys.append(StringName(str(key)))
	return keys


func projection_count() -> int:
	return projection_keys().size()


func is_empty() -> bool:
	return projection_keys().is_empty()


func clear() -> void:
	identity_lookup = &""
	mount_socket = {}
	grid_occupancy = null
	smooth_occupancy = null
	has_smooth_consumed = false
	smooth_consumed = ""
	mount_provider_faces = []
	has_edge_socket = false
	has_face_socket = false
	has_top_socket = false
	has_corner_socket = false
	has_surface_socket = false
	surface_socket = ""
	has_generation_callback = false
	generation_callback = 0
	_extra.clear()


## Dictionary view for diagnostics and legacy transaction plumbing. Typed
## fields stay authoritative; this is a copy, never a live reference.
func to_dict() -> Dictionary:
	var out := {}
	for key: StringName in projection_keys():
		out[key] = get_projection(key)
	return out
