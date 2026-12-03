## Detects which object is under the 2D cursor so it can be targeted for
## info, move, or demolish.
class_name TargetingShapeCast2D
extends "res://addons/grid_placement/base/placement_cached_shape_cast_2d.gd"

# Placement dependencies (typed)
var _targeting_state: GridTargetingState = null

## Logs what this node detects. For debugging.
@export var debug_log_collisions: bool = false

## Resolve Grid Building dependencies (logger, targeting state)
func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	_targeting_state = p_container.get_states().targeting

	# Log collision configuration diagnostics
	var config_msg := "[TargetingShapeCast2D] Configuration: "
	config_msg += "collide_with_bodies=%s, " % str(collide_with_bodies)
	config_msg += "collide_with_areas=%s, " % str(collide_with_areas)
	config_msg += "collision_mask=%d (%s)" % [collision_mask, _format_collision_layers(collision_mask)]
	PlacementLogger.verbose(config_msg)

func _physics_process_update() -> void:
	update_target()

## Update the GridTargetingState.target based on current collisions
## Skips automatic updates when manipulation is active (target set manually)
func update_target() -> void:
	if _targeting_state == null:
		PlacementLogger.warn("[TargetingShapeCast2D] _targeting_state is null - call resolve_placement_dependencies() first")
		return

	# With threaded physics, warn if update_target is called with stale cache outside _physics_process
	var cache_age_frames := get_cache_age_frames()
	if not _in_physics_process and cache_age_frames > 0:
		if ProjectSettings.get_setting("physics/2d/run_on_separate_thread", false):
			PlacementLogger.verbose("[TargetingShapeCast2D] update_target() with stale cache (age=%d). Await physics_frame first." % cache_age_frames)

	# Skip automatic targeting updates during active manipulation/build mode
	# The target is manually set and maintained by the manipulation/build pipeline
	if _targeting_state.is_manual_targeting_active:
		return

	var old_target: Node2D = _targeting_state.target

	## Use cached values when called outside _physics_process (thread-safe).
	## When _in_physics_process is true, force_shapecast_update() was just called
	## so cached values are fresh and is_colliding() is safe to call.
	## Outside _physics_process (e.g. tests), the space may be locked so we must
	## use cached values populated by a prior force_shapecast_update() call.
	var use_cache := not _in_physics_process
	var currently_colliding: bool = cached_is_colliding if use_cache else is_colliding()

	if currently_colliding:
		if debug_log_collisions:
			_log_collisions()

		var raw_collider: Node
		if use_cache:
			raw_collider = cached_colliders[0] if cached_colliders.size() > 0 else null
		else:
			raw_collider = get_collider(0)

		var promoted_target: Node2D = _promote_to_targetable_root(raw_collider)
		if is_instance_valid(promoted_target) and promoted_target != old_target:
				PlacementLogger.verbose("[TargetingShapeCast2D] Target changed %s -> %s" % [PlacementDiagnostics.format_node_label(old_target), PlacementDiagnostics.format_node_label(promoted_target)])
				_targeting_state.target = promoted_target
	else:
		if debug_log_collisions:
			_log_collisions()
		if old_target != null:
			PlacementLogger.verbose("[TargetingShapeCast2D] Lost target %s (is_colliding=false)" % PlacementDiagnostics.format_node_label(old_target))
		_targeting_state.target = null

## Log current collisions for diagnostics
func _log_collisions() -> void:
	var formatted: String = PlacementDiagnostics.format_shape_cast_collisions(self)
	PlacementLogger.verbose("[TargetingShapeCast2D] %s" % formatted)

## Format collision mask as layer names or numbers
func _format_collision_layers(mask: int) -> String:
	var layer_names: Array[String] = []

	# Check each of the 32 possible physics layers
	for bit in range(32):
		var layer_value := 1 << bit
		if mask & layer_value:
			var layer_number := bit + 1  # Layers are 1-indexed in Godot
			var layer_name := ProjectSettings.get_setting("layer_names/2d_physics/layer_%d" % layer_number, "")

			if layer_name != "":
				layer_names.append("%s (bit %d)" % [layer_name, bit])
			else:
				layer_names.append("bit %d" % bit)

	if layer_names.is_empty():
		return "none"

	return ", ".join(layer_names)

## Promote a raw collider (which may be a child physics body) to its root Area2D if that root
## represents the intended gameplay target. This handles scenes like the Smithy where the
## visual/physics StaticBody2D is a child of an Area2D which carries the targetable layer.
## [param raw] The collider returned by ShapeCast2D.
## [return] A Node2D to use as targeting root (prefer Area2D on targetable layer) or the original if no promotion needed.
func _promote_to_targetable_root(raw: Object) -> Node2D:
	if raw == null or not is_instance_valid(raw):
		return null
	if raw is Area2D:
		return raw
	if raw is Node2D:
		var node: Node = raw
		var depth := 0
		while node != null and depth < 5:
			if node is Area2D:
				return node
			node = node.get_parent()
			depth += 1
		return raw
	return raw as Node2D
