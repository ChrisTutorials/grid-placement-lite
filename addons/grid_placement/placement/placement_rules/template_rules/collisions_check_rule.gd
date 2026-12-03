## Object rule: checks for physics collisions on each tile the object covers.
##
## By default the space must be clear. Turn on [member pass_on_collision] to
## require an overlap instead.
class_name CollisionsCheckRule
extends TileCheckRule

## Off (default): the rule passes when nothing is in the way, as for normal
## buildings. On: the rule passes only when something is there, as for pieces
## that must attach to an existing structure.
@export var pass_on_collision = false

## Physics layers to check.
@export_flags_2d_physics() var collision_mask = 1

## Messages shown when the rule fails. Uses defaults when empty.
@export var messages : CollisionRuleSettings

var _rule_check_layer_names : Array[String]

func _init() -> void:
	# Quiet: the .tres loader assigns exported properties (messages,
	# resource_name) AFTER construction, so reporting here would fire for
	# every correctly-authored rule on every load. A genuinely missing
	# messages is reported when the default is actually consumed below.
	_ensure_messages(true)

## Ensures [member messages] is initialized. This is critical for web-export
## compatibility because [code]_init()[/code] is NOT called when Resources are
## loaded from [code].tres[/code] files. Any code that accesses [member messages]
## must call this first.
func _ensure_messages(p_quiet: bool = false) -> void:
	if messages != null:
		return
	messages = CollisionRuleSettings.new()
	if not p_quiet:
		PlacementLogger.verbose("[CollisionsCheckRule] Lazy-loaded default CollisionRuleSettings for '%s' (web-export safeguard)" % get_debug_identifier())

## Returns a stable debug identifier for this rule resource.
func get_debug_identifier() -> StringName:
	return StringName(resource_path) if resource_path != "" else &"CollisionsCheckRule"

## Setup the rule with the provided GridTargetingState.
## Returns an array of issues found during setup.
## [code]p_gts[/code]: [i]GridTargetingState[/i] - The targeting state to use for placement
## [returns] Array[String] - Array of issues found during setup
func setup(p_gts : GridTargetingState) -> Array[String]:
	_rule_check_layer_names = PhysicsMatchingUtils2D.get_physics_layer_names_from_mask(collision_mask)
	# Delegate to PlacementRule.setup to initialize _grid_targeting_state and _ready.
	var issues := super.setup(p_gts)

	_ready = true
	return issues

## Validates placement by checking collisions on all provided indicators.
## Returns a RuleResult with success/failure and messages.
##
## NOTE: When the preview object has no collision shapes, IndicatorSetupUtils
## generates zero indicators. This method explicitly FAILS in that case because
## CollisionsCheckRule cannot perform collision tests without indicators. This
## is the opposite of TileCheckRule behavior, which auto-passes when no
## indicators exist (nothing to test = pass by design).
func validate_placement() -> RuleResult:
	_ensure_messages()
	if indicators.size() == 0:
		return RuleResult.build(self, [messages.no_indicators_message])

	var issue_message : String = ""
	# Compute failing indicators once so we can report a concise count
	var failing_indicators := get_failing_indicators(indicators)
	var failing_count := failing_indicators.size()
	var is_successful := failing_count == 0

	if not is_successful:
		# Build detailed issue message
		if messages.prepend_resource_name:
			issue_message += resource_name + ": "

		# Concise failure summary with number of failing indicators
		# When pass_on_collision is true, failing means no collision where one was expected
		# When pass_on_collision is false, failing means a collision was detected where none was expected
		if pass_on_collision:
			# Avoid % formatting to prevent mismatched placeholder runtime errors
			if messages.fail_missing_overlap_message.find("%d") != -1:
				issue_message += messages.fail_missing_overlap_message.replace("%d", str(failing_count))
			else:
				issue_message += messages.fail_missing_overlap_message + " (" + str(failing_count) + ")"
		else:
			if messages.fail_blocked_message.find("%d") != -1:
				issue_message += messages.fail_blocked_message.replace("%d", str(failing_count))
			else:
				issue_message += messages.fail_blocked_message + " (" + str(failing_count) + ")"

		if messages.append_layer_names:
			issue_message += "\n" + messages.layers_tested_prefix + str(_rule_check_layer_names)

	# Build the result with issues array if validation failed
	var issues: Array[String] = []
	if not is_successful:
		issues.append(issue_message)

	return RuleResult.build(self, issues, messages.success_message)

## Manual exclusion filter — workaround for Godot's ShapeCast2D.add_exception()
## silently failing when the cast origin is outside the excluded body's bounds.
func _is_in_excluded_bodies(collider: Node, excluded_bodies: Array[CollisionObject2D]) -> bool:
	for body in excluded_bodies:
		if body == collider:
			return true
	return false

## Bulk-scan verdict: the same per-indicator query sequence as
## [method get_failing_indicators] (exceptions, mask, live-vs-cache query,
## exclusion filter), but the first failing indicator ends the seat instead
## of collecting all failures. Agrees with [method validate_placement].
func validate_placement_fast() -> bool:
	if indicators.is_empty():
		return false
	var excluded_bodies := _collect_excluded_bodies()
	for indicator in indicators:
		if indicator == null or not is_instance_valid(indicator):
			continue
		if _indicator_fails_fast(indicator, excluded_bodies):
			return false
	return true


## True when [param p_indicator] fails this rule's collision contract.
## Shared by full and fast validation so collision projections have one verdict.
func _indicator_fails_fast(p_indicator: RuleCheckIndicator2D, p_excluded: Array[CollisionObject2D]) -> bool:
	_indicator_apply_target_exceptions(p_indicator, p_excluded)
	var original_mask: int = p_indicator.collision_mask
	p_indicator.collision_mask = collision_mask
	var failing := false
	if not p_indicator.is_inside_tree():
		failing = true
	else:
		var use_cache: bool = ProjectSettings.get_setting("physics/2d/run_on_separate_thread", false) \
			and not p_indicator.is_in_physics_process() and not Engine.is_in_physics_frame()
		if not use_cache:
			# call(), not a typed call: the native name binds the engine method (#1858).
			p_indicator.call(&"force_shapecast_update")
		var is_colliding: bool = p_indicator.cached_is_colliding if use_cache else p_indicator.is_colliding()
		var has_real_collision := false
		if is_colliding:
			var colliders: Array[Node] = []
			if use_cache:
				colliders.append_array(p_indicator.cached_colliders)
			else:
				for j in range(p_indicator.get_collision_count()):
					colliders.append(p_indicator.get_collider(j))
			for collider in colliders:
				if collider and not _is_in_excluded_bodies(collider, p_excluded):
					has_real_collision = true
					break
		if not has_real_collision:
			has_real_collision = _has_projected_collision(p_indicator)
		failing = (not has_real_collision) if pass_on_collision else has_real_collision
	p_indicator.collision_mask = original_mask
	return failing


## Runs the rule against an array of indicators.
## Returns the number of failing indicators.[br][br]
## [code]p_indicators[/code]: [i]Array[RuleCheckIndicator2D][/i] - Array of indicators to test collision against
## NOTE: This method is public and should be used directly by callers. The previous
## private wrapper `_get_failing_indicators` was removed to simplify the API.
func get_failing_indicators(p_indicators: Array[RuleCheckIndicator2D]) -> Array[RuleCheckIndicator2D]:
	var failed: Array[RuleCheckIndicator2D] = []
	var excluded_bodies := _collect_excluded_bodies()
	for indicator: RuleCheckIndicator2D in p_indicators:
		if is_instance_valid(indicator) and _indicator_fails_fast(indicator, excluded_bodies):
			failed.append(indicator)
	return failed


func _has_projected_collision(p_indicator: RuleCheckIndicator2D) -> bool:
	if _grid_targeting_state == null or not p_indicator.collide_with_bodies:
		return false
	# Broadphase first: a long line otherwise runs expensive exact collision
	# queries against every earlier seat, including distant bodies.
	var bounds := p_indicator.global_transform * p_indicator.shape.get_rect()
	var candidates := _grid_targeting_state.projected_body_shapes if p_indicator.shape is WorldBoundaryShape2D \
		else _grid_targeting_state.projected_shapes_near(bounds)
	for projected: GridTargetingState.ProjectedBodyShape in candidates:
		if (projected.collision_layer & collision_mask) != 0 \
			and (projected.shape is WorldBoundaryShape2D or p_indicator.shape is WorldBoundaryShape2D \
			or bounds.intersects(projected.world_bounds, true)) and p_indicator.shape.collide(
			p_indicator.global_transform, projected.shape, projected.transform):
			return true
	return false


## Bodies excluded from collision verdicts: the preview target's bodies plus
## GridTargetingState.collision_exclusions. Seat-constant — callers build it
## once per validation, not once per indicator.
## Godot's ShapeCast2D.add_exception() silently ignores the exclusion when the
## cast origin is outside the excluded body's collision bounds, so callers
## also manually filter collision results with this same set.
func _collect_excluded_bodies() -> Array[CollisionObject2D]:
	var bodies: Array[CollisionObject2D] = []
	if _grid_targeting_state == null:
		return bodies
	# Add preview target exceptions (the copy being manipulated)
	var target_node := _grid_targeting_state.target
	if target_node != null:
		_collect_bodies_recursive(target_node, bodies)
	# Add collision exclusions (e.g., the original object being moved)
	for excluded_node in _grid_targeting_state.collision_exclusions:
		if excluded_node != null and is_instance_valid(excluded_node):
			_collect_bodies_recursive(excluded_node, bodies)
	return bodies

## Add all CollisionObject2D under the preview target as exceptions on the shape cast.
## Also adds any nodes from GridTargetingState.collision_exclusions (e.g., original object during manipulation move).
func _indicator_apply_target_exceptions(indicator: ShapeCast2D, p_bodies: Array[CollisionObject2D]) -> void:
	if indicator == null or not is_instance_valid(indicator):
		return
	# Always clear previous exceptions to avoid stale exception lists affecting collision checks
	indicator.clear_exceptions()
	# Apply all collected bodies as exceptions
	if OS.get_environment("PLACEMENT_INDICATOR_DEBUG") == "1":
		var body_names := []
		for b in p_bodies: body_names.append(str(b.name) + ":" + str(b.get_instance_id()))
		PlacementLogger.verbose("[CollisionsCheckRule] Applying exceptions: %s" % str(body_names))

	for body in p_bodies:
		if body and is_instance_valid(body):
			indicator.add_exception(body)

func _collect_bodies_recursive(node: Node, out: Array[CollisionObject2D]) -> void:
	if node == null:
		return
	if node is CollisionObject2D:
		out.append(node)
	for child in node.get_children():
		if child is Node:
			_collect_bodies_recursive(child, out)
## Returns an array of issues found during editor validation
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []

	issues.append_array(super.get_editor_issues())

	if collision_mask == 0:
		issues.append("CollisionsCheckRule has no collision layers set in collision_mask")

	_ensure_messages()
	if messages.fail_blocked_message.is_empty():
		issues.append("CollisionsCheckRule has no fail_blocked_message set")

	return issues

## Returns an array of issues found during runtime validation
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []

	issues.append_array(super.get_runtime_issues())

	if _rule_check_layer_names.is_empty():
		issues.append("CollisionsCheckRule has no collision layer names configured")

	return issues
