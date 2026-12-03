## PlacementDiagnostics — runtime/shared diagnostics helpers

## Provide small, safe, static helpers for generating diagnostic strings that can be
## reused by runtime code and tests.
##
## Notes:
## - Keep these functions side-effect free (no printing) so callers may log or assert
##   as they prefer.
class_name PlacementDiagnostics
extends RefCounted


## Check if verbose diagnostics mode is enabled via environment variable.
## [return] true if PLACEMENT_VERBOSE_TESTS is set to "1", "true", or "TRUE".
static func _is_verbose() -> bool:

	var v := OS.get_environment("PLACEMENT_VERBOSE_TESTS")
	return v == "1" or v == "true" or v == "TRUE"

## Format a debug message string, optionally including suite and file path if verbose mode is enabled.
## [param message] The core message to format.
## [param suite] Optional suite name to prefix in brackets.
## [param file_path] Optional file path to append in parentheses.
## [return] Formatted string, enhanced if verbose mode is on.
static func format_debug(message: String, suite: String = "", file_path: String = "") -> String:

	if _is_verbose():
		var parts: Array[String] = []
		if suite != "":
			parts.append("[" + suite + "]")
		parts.append(message)
		if file_path != "":
			parts.append("(" + file_path + ")")
		return " ".join(parts)
	return message

## Format a compact stack summary string from `get_stack()` output.
## [param stack] Array returned by `get_stack()` (array of Dictionary/Frame objects)
## [param max_entries] maximum number of stack entries to include (default 6)
## [return] a short string like: "[file1.gd:123:func1, file2.gd:45:func2, ...]".
## This is intentionally lightweight and side-effect free so callers can log it.
static func format_stack_summary(stack: Array, max_entries: int = 6) -> String:
	if stack == null:
		return "[]"
	var parts: Array[String] = []
	var n := min(max_entries, stack.size())
	for i in range(n):
		var entry: Variant = stack[i]
		# entry is typically a Dictionary with keys 'source', 'line', 'function'
		var src: String = "<unknown>"
		var line_num: int = 0
		var func_name: String = "<anon>"
		if typeof(entry) == TYPE_DICTIONARY:
			if entry.has("source") and entry["source"] != null:
				src = str(entry["source"])
			if entry.has("line"):
				line_num = int(entry["line"])
			if entry.has("function") and entry["function"] != null:
				func_name = str(entry["function"])
		else:
			# Fallback: stringify the entry
			src = str(entry)
		parts.append("%s:%s:%s" % [src.get_file() if typeof(src) == TYPE_OBJECT and src.get_file != null else src, str(line_num), func_name])
	# If stack has more entries than we showed, append ellipsis
	if stack.size() > n:
		parts.append("...")
	return "[" + ", ".join(parts) + "]"

## Format a Node or Object for logging.
## [param obj] The object to format.
## [return] Formatted string like "name(class)" or "<null>" etc.
static func format_node_label(obj: Object) -> String:
	if typeof(obj) == TYPE_OBJECT and is_instance_valid(obj) and obj is Node:
		var n: Node = obj as Node
		return "%s(%s)" % [n.name, n.get_class()]
	if obj == null:
		return "<null>"
	if typeof(obj) == TYPE_OBJECT and not is_instance_valid(obj):
		return "<freed>"
	return str(obj)

## Build a visibility context string similar to GridPositioner2D._visibility_context
## [param node] The GridPositioner2D (or any CanvasItem/Node) providing context
## [param visual] The visual CanvasItem associated with the node (may be null)
## [param vp] Active Viewport (optional)
## [param cam] Active Camera2D (optional)
static func format_visibility_context(node: Node, visual: CanvasItem, vp: Viewport, cam: Camera2D) -> String:
	var hidden_ancestor := "<none>"
	var p: Node = node
	while p != null:
		if p is CanvasLayer:
			if not (p as CanvasLayer).visible:
				hidden_ancestor = "%s(%s:layer_hidden)" % [p.name, p.get_class()]
				break
		elif p is CanvasItem:
			if not (p as CanvasItem).visible:
				hidden_ancestor = "%s(%s)" % [p.name, p.get_class()]
				break
		p = p.get_parent()

	var self_ci: CanvasItem = node as CanvasItem
	var self_alpha := "n/a"
	var self_z := "n/a"
	var self_vis_in_tree := "n/a"
	if self_ci:
		self_alpha = "%.2f" % self_ci.self_modulate.a
		self_z = str(self_ci.z_index)
		self_vis_in_tree = str(self_ci.is_visible_in_tree())

	var visual_alpha := "n/a"
	var visual_z := "n/a"
	var visual_vis_in_tree := "n/a"
	var visual_info := "<none>"
	if visual != null:
		visual_alpha = "%.2f" % visual.self_modulate.a
		visual_z = str(visual.z_index)
		visual_vis_in_tree = str(visual.is_visible_in_tree())
		visual_info = "%s(%s)" % [visual.name, visual.get_class()]

	var cam_cur := cam != null and cam.is_current()
	var node_pos := Vector2.ZERO
	if self_ci:
		node_pos = self_ci.global_position

	return "anc_hidden=%s self_a=%s self_z=%s self_tree=%s visual_a=%s visual_z=%s visual_tree=%s visual=%s cam_current=%s pos=%s" \
		% [hidden_ancestor, self_alpha, self_z, self_vis_in_tree, visual_alpha, visual_z, visual_vis_in_tree, visual_info, str(cam_cur), str(node_pos)]


## Describe collision layers of a CollisionObject2D.
## Format current collisions of a ShapeCast2D for diagnostics.
## [param shape_cast] The ShapeCast2D to inspect.
## [return] Formatted string like "colliding count=X -> collider1, collider2, ...".
static func format_shape_cast_collisions(shape_cast: ShapeCast2D) -> String:
	var count: int = shape_cast.get_collision_count()
	var colliders_info: Array[String] = []
	for i in range(count):
		var c: Object = shape_cast.get_collider(i)
		if c is Node:
			var n: Node = c as Node
			var bits: Array[int] = []
			if n is CollisionObject2D:
				var co: CollisionObject2D = n as CollisionObject2D
				for layer_index in range(1, 33):
					if co.get_collision_layer_value(layer_index):
						bits.append(layer_index)
			colliders_info.append("%s(%s) layers=%s" % [n.name, n.get_class(), bits])
		else:
			colliders_info.append(str(c))
	return "colliding count=%s -> %s" % [count, ", ".join(colliders_info)]


## Format a targeting snapshot as one line, so a log or a failure message says
## why the hover path has no target instead of only that it has none.
## [param snapshot] A [PlacementTelemetry.TargetingSnapshot].
## [return] e.g. "targeting mode=1 cell=(3, 4) manual=false target=<null>
## cast(enabled=true pos=(328, 104) hits=0 first=-) blocker=cast sees nothing at its own position".
static func format_targeting(snapshot) -> String:
	if snapshot == null:
		return "targeting <none>"
	var targeting: Dictionary = snapshot.to_dictionary()
	# map/brush sit next to the cell: when a paint lands somewhere else, those
	# two are the whole answer, and neither used to be in this line.
	return "targeting mode=%d cell=%s map=%s brush=%d manual=%s target=%s cast(provided=%s enabled=%s pos=%s cache_populated=%s cache_pos=%s cache_stale=%s hits=%d first=%s) blocker=%s" % [
		int(snapshot.mode), str(snapshot.positioner_cell),
		str(targeting.get("target_map_name", "")), int(targeting.get("brush_shape", -1)),
		str(snapshot.is_manual_targeting),
		format_node_label(snapshot.target), str(snapshot.cast_provided), str(snapshot.cast_enabled),
		str(snapshot.cast_position), str(targeting.get("cast_cache_populated", false)),
		str(targeting.get("cast_cache_position", "")),
		str(targeting.get("cast_cache_stale", false)), snapshot.hover_collision_count,
		format_node_label(snapshot.hover_collider), String(snapshot.hover_blocker()),
	]


## Format a CanvasItem's render-related state (modulate, self_modulate, z_index, position, scale, texture info).
## [param ci] CanvasItem (Sprite2D, AnimatedSprite2D, etc.) or null.
## [return] String with key properties for diagnosing visibility without relying solely on .visible.
static func format_canvas_item_state(ci: CanvasItem) -> String:
	if ci == null:
		return "<none>"
	var cls_name := ci.get_class()
	var base := "%s(%s) vis=%s tree=%s a=%.2f z=%s pos=%s scale=%s" % [ci.name, cls_name, str(ci.visible), str(ci.is_visible_in_tree()), ci.self_modulate.a, str(ci.z_index), str(ci.global_position), str(ci.scale)]
	if ci is Sprite2D:
		var sp: Sprite2D = ci as Sprite2D
		var tx: Texture2D = sp.texture
		if tx:
			base += " tex=%s size=%s" % [tx.resource_name, str(tx.get_size())]
	if ci is AnimatedSprite2D:
		var aspr: AnimatedSprite2D = ci as AnimatedSprite2D
		base += " anim=%s frame=%s" % [aspr.animation, str(aspr.frame)]
	return base

## World-space view rectangle of a camera, as returned by [method camera_world_bounds].
class CameraBounds extends RefCounted:
	## False when there was no camera or viewport to measure. [method contains] then fails open.
	var has_bounds: bool = false
	var center: Vector2 = Vector2.ZERO
	var zoom: Vector2 = Vector2.ONE
	var world_min: Vector2 = Vector2.ZERO
	var world_max: Vector2 = Vector2.ZERO

	## True when [param pos] is inside the view, or when there are no bounds.
	func contains(pos: Vector2) -> bool:
		if not has_bounds:
			return true
		return pos.x >= world_min.x and pos.x <= world_max.x and pos.y >= world_min.y and pos.y <= world_max.y


## Compute world bounds rectangle for the active camera & viewport.
## [param cam] Active Camera2D (may be null)
## [param vp] Viewport owning the camera (may be null)
## [return] A [CameraBounds]; [member CameraBounds.has_bounds] is false when [param cam] or [param vp] is null
static func camera_world_bounds(cam: Camera2D, vp: Viewport) -> CameraBounds:
	var bounds := CameraBounds.new()
	if cam == null or vp == null:
		return bounds
	var vp_rect := vp.get_visible_rect()
	var half := vp_rect.size * 0.5 * cam.zoom
	# Prefer global_position when camera is not current or not in tree to keep behavior stable in tests
	var cam_center: Vector2
	if cam.is_inside_tree() and cam.is_current():
		cam_center = cam.get_screen_center_position()
	else:
		cam_center = cam.global_position
	bounds.has_bounds = true
	bounds.center = cam_center
	bounds.zoom = cam.zoom
	bounds.world_min = cam_center - half
	bounds.world_max = cam_center + half
	return bounds


## Determine if a world position is inside provided camera world bounds
## [param bounds] Result from [method camera_world_bounds]
## [param pos] World position to test
## [return] true if inside or bounds invalid (fail open for safety)
static func is_inside_camera_bounds(bounds: CameraBounds, pos: Vector2) -> bool:
	return bounds.contains(pos)

## Format screen & mouse diagnostic state (formerly in GridPositioner2D)
## [param cam] Active camera
## [param vp] Active viewport
## [param positioner_pos] World position of positioner
## [param has_mouse] Whether we have cached mouse world position
## [param mouse_world] Last cached mouse world (ignored if has_mouse false)
## [param map] Tile map / target map providing coordinate -> tile projection (expects get_tile_from_global_position via PlacementPositioning2DUtils)
## [return] Formatted string matching prior screen_state log output
static func format_screen_state(cam: Camera2D, vp: Viewport, positioner_pos: Vector2, has_mouse: bool, mouse_world: Vector2, map: Object) -> String:
	if cam == null or vp == null:
		return "screen_state: <no camera> pos=%s" % str(positioner_pos)
	var bounds := camera_world_bounds(cam, vp)
	var inside := is_inside_camera_bounds(bounds, positioner_pos)
	var pos_tile := Vector2i.ZERO
	var mouse_tile := Vector2i.ZERO
	if map != null:
		pos_tile = _safe_get_tile_from_global_position(positioner_pos, map)
		if has_mouse:
			mouse_tile = _safe_get_tile_from_global_position(mouse_world, map)
	var delta_tiles := Vector2i(mouse_tile.x - pos_tile.x, mouse_tile.y - pos_tile.y)
	return "screen_state cam_center=%s zoom=%s world_min=%s world_max=%s pos=%s inside=%s pos_tile=%s mouse_world=%s mouse_tile=%s delta_tiles=%s has_mouse=%s" % [
		str(bounds.center),
		str(bounds.zoom),
		str(bounds.world_min),
		str(bounds.world_max),
		str(positioner_pos),
		str(inside),
		str(pos_tile),
		str(mouse_world if has_mouse else Vector2.INF),
		str(mouse_tile),
		str(delta_tiles),
		str(has_mouse)
	]

## Safe wrapper for getting tile position from global position.
## Handles both TileMapLayer and test objects with duck-typed interface.
## [param global_position] The world position to convert.
## [param map] The map object (TileMapLayer or duck-typed equivalent).
## [return] The tile coordinate as Vector2i, or Vector2i.ZERO if conversion fails.
static func _safe_get_tile_from_global_position(global_position: Vector2, map: Object) -> Vector2i:
	if map == null:
		return Vector2i.ZERO

	# Handle TileMapLayer (standard case)
	if map is TileMapLayer:
		return PlacementPositioning2DUtils.get_tile_from_global_position(global_position, map)

	# Handle duck-typed objects (like test FakeMap)
	# These should have local_to_map(Vector2) -> Vector2i method
	if map.has_method("local_to_map"):
		var map_position: Vector2
		if map.has_method("to_local"):
			map_position = map.to_local(global_position)
		else:
			# For simple test objects without transform, use direct position
			map_position = global_position - map.global_position
		return map.local_to_map(map_position)

	# Fallback: return zero tile for unsupported map types
	return Vector2i.ZERO


## Format a [PlacementReport] for debugging in tests and logs.
## Provides a comprehensive view of issues, errors, notes, validation results, and lifecycle info.
## [param report] The PlacementReport to format.
## [param label] Optional label to prefix the report.
## [return] Formatted multi-line string with all diagnostic information.
static func format_placement_report(report: Object, label: String = "") -> String:
	if report == null:
		return "%s<null PlacementReport>" % [label + ": " if label != "" else ""]
	
	var parts: Array[String] = []
	var prefix := label + ": " if label != "" else ""
	parts.append("%sPlacementReport" % prefix)
	
	# Basic info
	if report.has_method("get_lifecycle_result"):
		var lr = report.get_lifecycle_result()
		if lr != null:
			parts.append("  lifecycle: %s/%s reason=%s" % [str(lr.operation), str(lr.outcome), str(lr.reason)])
	
	if report.has_method("is_successful"):
		parts.append("  successful: %s" % str(report.is_successful()))
	
	# Action type
	if "action_type" in report:
		parts.append("  action: %s" % str(report.action_type))
	
	# Placer/preview
	if report.has_method("get_owner_root"):
		var root = report.get_owner_root()
		if root != null:
			parts.append("  owner_root: %s" % format_node_label(root))
	
	if "preview_instance" in report and report.preview_instance != null:
		parts.append("  preview: %s" % format_node_label(report.preview_instance))
	
	if "placed" in report and report.placed != null:
		parts.append("  placed: %s" % format_node_label(report.placed))
	
	# Issues
	if report.has_method("get_issues"):
		var issues = report.get_issues()
		if issues != null and issues.size() > 0:
			parts.append("  issues (%d):" % issues.size())
			for issue in issues:
				parts.append("    - %s" % str(issue))
		else:
			parts.append("  issues: []")
	
	# Player issues
	if report.has_method("get_player_issues"):
		var pissues = report.get_player_issues()
		if pissues != null and pissues.size() > 0 and pissues != report.get_issues():
			parts.append("  player_issues (%d):" % pissues.size())
			for issue in pissues:
				parts.append("    - %s" % str(issue))
	
	# Errors (developer issues)
	if report.has_method("get_errors"):
		var errors = report.get_errors()
		if errors != null and errors.size() > 0:
			parts.append("  errors (%d):" % errors.size())
			for err in errors:
				parts.append("    - %s" % str(err))
	
	# Notes
	if report.has_method("get_notes"):
		var notes = report.get_notes()
		if notes != null and notes.size() > 0:
			parts.append("  notes (%d):" % notes.size())
			for note in notes:
				parts.append("    - %s" % str(note))
	
	# Validation results
	if report.has_method("get_validation_results"):
		var vr = report.get_validation_results()
		if vr != null:
			parts.append("  validation_results: present")
			if vr.has_method("rule_results") and vr.rule_results != null:
				var rr = vr.rule_results
				parts.append("    rule_results: %d rules" % rr.size())
				for rule in rr.keys():
					var rule_res = rr[rule]
					if rule_res != null:
						var rule_name = str(rule)
						if rule_res.get("rule") != null:
							var r = rule_res.rule
							if r != null and r.has_method("get_rule_id"):
								rule_name = str(r.get_rule_id())
						var issues_r = rule_res.get_issues() if rule_res.has_method("get_issues") else rule_res.issues
						if issues_r != null and issues_r.size() > 0:
							parts.append("      [%s] FAIL: %s" % [rule_name, str(issues_r)])
						else:
							parts.append("      [%s] PASS" % rule_name)
	
	# Surface metadata
	if "surface_of" in report and report.surface_of != &"":
		parts.append("  surface_of: %s" % str(report.surface_of))
	if "snapped_cell" in report and report.snapped_cell != Vector3i.ZERO:
		parts.append("  snapped_cell: %s" % str(report.snapped_cell))
	if "snapped_y" in report and not is_nan(report.snapped_y):
		parts.append("  snapped_y: %s" % str(report.snapped_y))
	
	return "\n".join(parts)


## Format a concise one-line summary of a [PlacementReport] for quick assertions.
## [param report] The PlacementReport to summarize.
## [return] One-line string like "OK action=PLACE" or "FAIL action=PLACE issues=[...]" 
static func format_placement_report_summary(report: Object) -> String:
	if report == null:
		return "null"
	var success := true
	if report.has_method("is_successful"):
		success = report.is_successful()
	if success:
		var action = report.get("action_type") if "action_type" in report else ""
		return "OK action=%s" % str(action)
	else:
		var action = report.get("action_type") if "action_type" in report else ""
		var issues = []
		if report.has_method("get_issues"):
			issues = report.get_issues()
		if issues == null:
			issues = []
		return "FAIL action=%s issues=%s" % [str(action), str(issues)]


## Extract all issues from a report as a single flattened string for easy assertion matching.
## [param report] The PlacementReport to extract from.
## [return] All issues concatenated with "; " separator.
static func get_all_report_issues_text(report: Object) -> String:
	if report == null:
		return ""
	var all_text: Array[String] = []
	if report.has_method("get_issues"):
		var issues = report.get_issues()
		if issues != null:
			for i in issues:
				all_text.append(str(i))
	if report.has_method("get_errors"):
		var errors = report.get_errors()
		if errors != null:
			for e in errors:
				all_text.append(str(e))
	if report.has_method("get_notes"):
		var notes = report.get_notes()
		if notes != null:
			for n in notes:
				all_text.append(str(n))
	if all_text.is_empty():
		return ""
	return "; ".join(all_text)


## Get all failure reasons from a report in a structured array.
## Includes issues, errors, and validation rule failures.
## [param report] The PlacementReport to extract from.
## [return] Array of all diagnostic strings.
static func get_failure_reasons(report: Object) -> Array[String]:
	var reasons: Array[String] = []
	if report == null:
		return reasons
	
	if report.has_method("get_issues"):
		var issues = report.get_issues()
		if issues != null:
			for i in issues:
				if not reasons.has(str(i)):
					reasons.append(str(i))
	
	if report.has_method("get_errors"):
		var errors = report.get_errors()
		if errors != null:
			for e in errors:
				if not reasons.has(str(e)):
					reasons.append(str(e))
	
	if report.has_method("get_validation_results"):
		var vr = report.get_validation_results()
		if vr != null and vr.has_method("rule_results") and vr.rule_results != null:
			for rule in vr.rule_results.keys():
				var rule_res = vr.rule_results[rule]
				if rule_res == null:
					continue
				var rule_issues = rule_res.get_issues() if rule_res.has_method("get_issues") else rule_res.issues
				if rule_issues != null:
					for ri in rule_issues:
						var s = str(ri)
						if not reasons.has(s):
							reasons.append(s)
	
	return reasons


## Check if a report contains any issue matching a substring (case-insensitive).
## Useful for test assertions.
## [param report] The PlacementReport to check.
## [param substring] The substring to search for.
## [return] True if any issue contains the substring.
static func report_has_issue(report: Object, substring: String) -> bool:
	if report == null or substring.is_empty():
		return false
	var text = get_all_report_issues_text(report).to_lower()
	return text.contains(substring.to_lower())


## Assert helper for tests - returns a formatted failure message if report is not successful.
## [param report] The PlacementReport to check.
## [param context] Optional context message.
## [return] Empty string if successful, otherwise detailed failure message.
static func assert_report_success(report: Object, context: String = "") -> String:
	if report == null:
		return "%sReport is null" % (context + ": " if context != "" else "")
	if report.has_method("is_successful") and report.is_successful():
		return ""
	# Failed - return detailed message, with the context as the report's label
	return format_placement_report(report, context)
