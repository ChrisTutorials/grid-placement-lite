## Marks one tile under the placement preview as valid or invalid.
##
## Indicators are created from the scene in
## [member PlacementTemplates.rule_check_indicator], one per covered tile.
## Set the shape cast's [member ShapeCast2D.target_position] to
## [code]Vector2(0, 0)[/code] so the indicator lines up with its tile.
##
## [b]Isometric games:[/b] use a [ConvexPolygonShape2D] with diamond points,
## not a skewed [RectangleShape2D]. A skewed rectangle distorts when the
## preview is rotated; a polygon rotates cleanly.
class_name RuleCheckIndicator2D
extends "res://addons/grid_placement/base/placement_cached_shape_cast_2d.gd"

## Emitted when [member valid] changes.
signal valid_changed(is_valid : bool)

const LogLevel = PlacementDebugSettings.LogLevel

## Sprite that shows the valid or invalid look.
@export var validity_sprite: Sprite2D = null

@export_group("Settings")
## Whether the indicator is visible.
@export var show_indicators : bool = true :
	set(value):
		if _show_indicators == value:
			return
		_show_indicators = value
		if _show_indicators:
			propagate_call("show")
		else:
			propagate_call("hide")
		_shown_sprite = null
	get:
		return _show_indicators
var _show_indicators : bool = true

## Look of the indicator when the tile is valid. A default is used when
## empty, but you should assign one.
@export var valid_settings: IndicatorVisualSettings

## Look of the indicator when the tile is invalid. A default is used when
## empty, but you should assign one.
@export var invalid_settings: IndicatorVisualSettings

# Cached debug-draw flag to avoid per-frame settings lookups.
var _debug_draw_enabled: bool = false

## Rules checked for this tile; all must pass. Set automatically during
## placement. Exported only for inspecting in the editor.
@export var rules : Array[TileCheckRule] = [] :
	set(value):
		if _rules == value:
			return
		_rules = value
	get:
		return _rules
var _rules : Array[TileCheckRule] = []

var _current_display_settings : IndicatorVisualSettings = null
var current_display_settings : IndicatorVisualSettings = null :
	set(value):
		if value == _current_display_settings:
			return
		_current_display_settings = value
		_update_visuals(_current_display_settings)
	get:
		return _current_display_settings

## Active sprite shown on the indicator.
@onready var _shown_sprite : Sprite2D = null

## Whether the tile passed every rule in the last check.
@export var valid : bool = false :
	set(value):
		if _valid == value:
			return
		_valid = value
		valid_changed.emit(_valid)
	get:
		return _valid

var _valid : bool = false

func _init(p_rules : Array[TileCheckRule] = []) -> void:
	# Set target_position to zero for proper tile alignment in tests
	target_position = Vector2.ZERO

	if valid_settings == null:
		valid_settings = IndicatorVisualSettings.get_valid_default()

	if invalid_settings == null:
		invalid_settings = IndicatorVisualSettings.get_invalid_default()

	for rule in p_rules:
		add_rule(rule)

	valid_changed.connect(_on_valid_changed)

func _ready() -> void:
	_update_debug_cached_state()
	assert(shape != null, "RuleCheckIndicator2D %s requires a valid Shape2D assigned to its shape property." % self.name)

	# Evaluate validity immediately so the indicator does not sit at the default valid=false.

	# Ensure defaults exist and apply initial visuals so the sprite has a texture early.
	if valid_settings == null:
		valid_settings = IndicatorVisualSettings.get_valid_default()
	if invalid_settings == null:
		invalid_settings = IndicatorVisualSettings.get_invalid_default()

	_update_current_display_settings([], valid)

	update_validity_state()

func _physics_process_update() -> void:
	update_validity_state()
	# Collision diagnostic, gated so format args are not built every physics
	# frame when trace output is off.
	if PlacementLogger.trace_output_enabled():
		PlacementLogger.trace(
			"[RCI._phys:%d] pos=%s size=%s mask=%d cache=%s direct=%d | valid=%s"
			% [get_instance_id(), str(global_position), str(shape.get_rect().size if shape else Vector2.ZERO), collision_mask, str(cached_is_colliding), get_collision_count(), str(valid)]
		)

## Resolve dependencies for the indicator
func resolve_placement_dependencies(p_container : PlacementSession) -> void:
	if p_container == null:
		return

	_update_debug_cached_state()
	if _debug_draw_enabled:
		queue_redraw()
	# Apply visuals and ensure defaults after _ready, since tests may set
	# textures late or skip exported resources.
	if valid_settings == null:
		valid_settings = IndicatorVisualSettings.get_valid_default()
	if invalid_settings == null:
		invalid_settings = IndicatorVisualSettings.get_invalid_default()
	_update_current_display_settings([], valid)

## Returns the active tile check rules assigned to this indicator.
func get_rules() -> Array[TileCheckRule]:
	return rules.duplicate()

## Adds [param p_rule] here and this indicator to the rule's indicator list.
func add_rule(p_rule : TileCheckRule) -> void:
	rules.append(p_rule)
	p_rule.indicators.append(self)

	# Defer validation until the indicator is inside the tree to avoid collision checks on non-parented nodes
	if is_inside_tree():
		update_validity_state()
	else:
		if not tree_entered.is_connected(_on_tree_entered_validate):
			tree_entered.connect(_on_tree_entered_validate)

func _on_tree_entered_validate() -> void:
	update_validity_state()

## Returns the tile position this indicator sits over on [param p_map].
func get_tile_position(p_map : TileMapLayer) -> Vector2i:
	if not p_map:
		PlacementLogger.error( "TileMapLayer is null. Cannot get tile position.")
		return Vector2i.ZERO

	var map_local_pos : Vector2 = p_map.to_local(global_position)
	var map_tile : Vector2i = p_map.local_to_map(map_local_pos)
	return map_tile

## Clears reference to self from all rule indicator arrays
func clear() -> void:
	for rule in rules:
		if rule != null and is_instance_valid(rule):
			if rule.indicators.has(self):
				rule.indicators.erase(self)
		else:
			PlacementLogger.warn("Attempted to clear invalid rule reference")

	rules.clear()
	valid = true
	_update_current_display_settings([], true)

## Tests [param p_rules] against this indicator.
## [return] The failing rules.
func validate_rules(p_rules : Array[TileCheckRule]) -> Array[TileCheckRule]:
	var failing_checker: Callable = func(rule: TileCheckRule) -> Array:
		return rule.get_failing_indicators([self])

	return RuleCheckIndicatorLogic.validate_rules_from_rules_and_checker(p_rules, failing_checker)

## Applies [param p_display_settings] texture and modulate to the validity sprite.
func _indicator_debug_enabled() -> bool:
	var _s := PlacementLogger._resolve_instance()
	var settings := _s.get_debug_settings() if _s else null
	if settings == null:
		return false
	return bool(settings.draw_rule_check_indicator_debug)


func _update_visuals(p_display_settings : IndicatorVisualSettings) -> Sprite2D:
	# Fail fast on missing settings; skip visuals when there is no sprite.
	assert(p_display_settings != null, "RuleCheckIndicator2D: _update_visuals called with null display settings - expected valid_settings or invalid_settings to be assigned")
	if not validity_sprite:
		if _indicator_debug_enabled():
			PlacementLogger.debug("_update_visuals: validity_sprite is null - skipping visual assignment")
		return

	if _indicator_debug_enabled():
		var texture_name := p_display_settings.texture.resource_name if p_display_settings.texture else "null"
		PlacementLogger.debug( "_update_visuals: updating sprite with texture=%s, modulate=%s" % [
			texture_name,
			str(p_display_settings.modulate)
		])

	if p_display_settings.texture != null:
		validity_sprite.texture = p_display_settings.texture
	else:
		if invalid_settings == null:
			invalid_settings = IndicatorVisualSettings.get_invalid_default()
		validity_sprite.texture = invalid_settings.texture

	validity_sprite.modulate = p_display_settings.modulate
	return validity_sprite

## Changes the sprite display settings by validity and highest rule visual priority.
func _update_current_display_settings(p_display_rules : Array[TileCheckRule], p_is_valid = null) -> void:
	var is_valid: bool = p_is_valid if p_is_valid != null else valid

	if _indicator_debug_enabled():
		PlacementLogger.debug( "_update_current_display_settings: is_valid=%s, rules_count=%d" % [
			str(is_valid),
			p_display_rules.size()
		])

	if _indicator_debug_enabled():
		PlacementLogger.debug( "_update_current_display_settings: resolved display settings via helper; is_valid=%s" % [str(is_valid)])

	current_display_settings = RuleCheckIndicatorLogic.choose_display_settings(p_display_rules, is_valid, valid_settings, invalid_settings)


## Draws debug visuals for collision contact points only.
func _draw() -> void:
	if !_debug_draw_enabled:
		return

	if collision_result.is_empty():
		return

	var shape_bounds := shape.get_rect() if shape else Rect2(0, 0, 16, 16)
	var tile_size := min(shape_bounds.size.x, shape_bounds.size.y)
	var collision_min_radius := _debug_setting_float_or(2.0, "indicator_collision_point_min_radius")
	var collision_scale := _debug_setting_float_or(0.15, "indicator_collision_point_scale")
	var connection_min_width := _debug_setting_float_or(1.0, "indicator_connection_line_min_width")
	var connection_scale := _debug_setting_float_or(0.05, "indicator_connection_line_scale")
	var collision_point_radius := max(collision_min_radius, tile_size * collision_scale)
	var connection_line_width := max(connection_min_width, tile_size * connection_scale)

	for i in range(collision_result.size()):
		var contact: Dictionary = collision_result[i]
		var local_contact_point: Vector2 = to_local(contact.point)

		var connection_color := _debug_setting_color_or(Color.ORANGE, "indicator_connection_line_color")
		var collision_color := _debug_setting_color_or(Color.RED, "indicator_collision_point_color")
		var outline_color := _debug_setting_color_or(Color.WHITE, "indicator_outline_color")

		draw_line(Vector2.ZERO, local_contact_point, connection_color, connection_line_width)

		draw_circle(local_contact_point, collision_point_radius + 1, outline_color)
		draw_circle(local_contact_point, collision_point_radius, collision_color)

		if collision_result.size() > 1:
			var marker_radius := max(1.0, collision_point_radius * 0.3)  # Scale marker to collision point
			var text_offset := Vector2(-collision_point_radius * 0.5, collision_point_radius * 0.5)
			draw_circle(local_contact_point + text_offset, marker_radius, Color.WHITE)


func validate_runtime() -> bool:
	trace_runtime_if_enabled()
	var issues := get_runtime_issues()
	for issue in issues:
		PlacementLogger.warn(issue)
	return issues.is_empty()
	return issues.is_empty()

## Logs indicator setup at Trace verbosity.
func trace_runtime_if_enabled() -> void:
	var _s := PlacementLogger._resolve_instance()
	var settings := _s.get_debug_settings() if _s else null
	if settings == null or settings.level < PlacementDebugSettings.LogLevel.TRACE:
		return
		PlacementLogger.trace("_ready: validity_sprite=%s, valid_settings=%s, invalid_settings=%s" % [
			"null" if not validity_sprite else validity_sprite.name,
			"null" if not valid_settings else valid_settings.resource_name,
			"null" if not invalid_settings else invalid_settings.resource_name
		])

## Runtime issues for this indicator in the scene.
## [return] The issues found.
func get_runtime_issues() -> Array[String]:
	var issues : Array[String] = get_editor_issues()

	# Runtime-only validations
	if rules.size() <= 0:
		# Avoid duplicating the shape check (editor already adds it)
		issues.append("%s has no rules to evaluate" % self)

	return issues

## Editor-time authoring issues.
## [return] The issues found.
func get_editor_issues() -> Array[String]:
	var issues : Array[String] = []

	if valid_settings == null:
		issues.append("%s: valid_settings is not assigned")
	if invalid_settings == null:
		issues.append("%s: invalid_settings is not assigned")
	if validity_sprite == null:
		issues.append("%s: No validity_sprite is assigned. It's needed for showing visual sprites for the RuleCheckIndicator2D")

	if show_indicators and validity_sprite == null:
		issues.append("%s: show_indicators is true but validity_sprite is not assigned")

	issues.append_array(PlacementValidation.check_not_null(self, ["shape"]))

	return issues


func _update_debug_cached_state() -> void:
	_debug_draw_enabled = false
	var _s := PlacementLogger._resolve_instance()
	var settings := _s.get_debug_settings() if _s else null
	if settings == null:
		return
	_debug_draw_enabled = bool(settings.draw_rule_check_indicator_debug)

## Re-validates all attached rules.
##
## CONTRACT: zero rules -> valid; otherwise valid only when ALL rules pass.
## Each rule's get_failing_indicators([self]) decides. A rule never attached to
## an indicator is NOT evaluated here (see TileCheckRule.get_failing_indicators:
## "nothing to test = pass by design").
func update_validity_state() -> bool:
	if rules.size() == 0:
		valid = true
		return valid

	var failing_rules := validate_rules(rules)
	valid = failing_rules.is_empty()
	# Pass the ACTUAL failing rules (not []) so a failure renders ITS
	# rule-specific fail colors live, every frame — not just the generic
	# invalid visual. Runs after the valid setter so it wins over the
	# valid_changed fallback on change frames; the setter early-outs when
	# the display is already correct.
	_update_current_display_settings(failing_rules, valid)
	return valid

## Forces a shapecast update and re-checks every rule against the new state.
func force_validity_evaluation() -> bool:
	## Outside _physics_process the space may be locked, so use the last physics frame's cache.
	if not _in_physics_process:
		return update_validity_state()
	# call(), not a typed call: the native name binds the engine method (#1858).
	call(&"force_shapecast_update")
	return update_validity_state()

## Threaded-physics-safe variant for tests after creation or a collision change:
## the first pass sets collision_mask, physics frames populate
## cached_is_colliding, then re-evaluate.
##
## Threaded physics: with physics/2d/run_on_separate_thread=true,
## ShapeCast2D reads outside _physics_process are stale even after awaiting
## physics_frame; trust only the cache populated inside _physics_process.
func force_validity_evaluation_with_sync() -> bool:
	force_validity_evaluation()
	# Yield physics frames so _physics_process populates the cache; prefer the
	# tree (advances the scene runner) and fall back to Engine for headless.
	var frame_signal: Signal
	if is_inside_tree():
		frame_signal = get_tree().physics_frame
	else:
		frame_signal = Engine.get_main_loop().physics_frame
	await frame_signal
	await frame_signal
	await frame_signal
	# Cache is warm now; do not re-read ShapeCast2D (stale outside _physics_process).
	return update_validity_state()

## Callback when validity changes
func _on_valid_changed(is_valid : bool) -> void:
	_update_current_display_settings([], is_valid)

## Helpers to read debug tuning values from PlacementDebugSettings (if available).
func _debug_setting_float_or(default_value: float, getter_name: String) -> float:
	var _s := PlacementLogger._resolve_instance()
	var settings := _s.get_debug_settings() if _s else null
	if settings == null:
		return default_value
	var val := settings.get(getter_name)
	if val == null:
		return default_value
	return float(val)

## Reads a debug tuning color from PlacementDebugSettings (if available).
func _debug_setting_color_or(default_value: Color, getter_name: String) -> Color:
	var _s := PlacementLogger._resolve_instance()
	var settings := _s.get_debug_settings() if _s else null
	if settings == null:
		return default_value
	var val := settings.get(getter_name)
	if val == null:
		return default_value
	return val as Color
