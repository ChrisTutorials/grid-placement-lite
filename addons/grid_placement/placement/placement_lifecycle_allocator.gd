## Plugin-owned identity allocator for placement lifecycle contracts.
##
## IDs are opaque to callers and deliberately independent from Godot object
## instance IDs, paths, names, transforms, and hashes. The allocator is
## session/world scoped by construction and can be snapshotted at save time.
class_name PlacementLifecycleAllocator
extends RefCounted

var _namespace: StringName = &""
var _next_attempt: int = 1
var _next_reservation: int = 1


func _init() -> void:
	_namespace = _new_namespace()


func reserve_attempt_id() -> StringName:
	return _allocate(&"attempt", _next_attempt)


func reserve_reservation_id() -> StringName:
	return _allocate(&"reservation", _next_reservation)


func snapshot() -> Dictionary:
	return {
		"schema_version": PlacementLifecycleResult.SCHEMA_VERSION,
		"namespace": String(_namespace),
		"next_attempt": _next_attempt,
		"next_reservation": _next_reservation,
	}


func restore_snapshot(p_snapshot: Dictionary) -> bool:
	if p_snapshot == null or int(p_snapshot.get("schema_version", -1)) != PlacementLifecycleResult.SCHEMA_VERSION:
		return false
	var next_values: Array[int] = [
		int(p_snapshot.get("next_attempt", 0)),
		int(p_snapshot.get("next_reservation", 0)),
	]
	for value: int in next_values:
		if value < 1:
			return false
	_namespace = StringName(str(p_snapshot.get("namespace", _namespace)))
	if _namespace.is_empty():
		_namespace = _new_namespace()
	_next_attempt = next_values[0]
	_next_reservation = next_values[1]
	return true


func _allocate(p_prefix: StringName, p_counter: int) -> StringName:
	var id := StringName("gp-%s-%s-%08d" % [String(p_prefix), String(_namespace), p_counter])
	match p_prefix:
		&"attempt": _next_attempt += 1
		&"reservation": _next_reservation += 1
	return id


static func _new_namespace() -> StringName:
	var bytes: PackedByteArray = Crypto.new().generate_random_bytes(6)
	return StringName(bytes.hex_encode())
