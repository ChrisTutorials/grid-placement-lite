## Creates and positions rule-check indicators for placement validation.
##
## Instances normally live under IndicatorManager, the scene-tree parent for
## rule-check indicators; manipulated objects belong under ManipulationParent.
## Collision results arrive as absolute tile positions and are converted to
## offsets relative to the test object, so indicators follow it when it moves.
##
## Guides: guides/placement-workflow.md, guides/custom-placement-rules.md
class_name IndicatorFactory2D
extends RefCounted

## Tracks template resource paths (or instance ids, when pathless) we
## have already warned about for the 'template z_index below p_z_index'
## case. Keyed so a long-lived scene does not spam the warning every
## frame the indicator is re-created.
static var _warned_template_z_below: Dictionary[String, bool] = {}

## Clears cached warning state at a session boundary. PlacementLogger's static
## instance is weak and reclaims itself, so no logger teardown is needed.
static func clear_static_state() -> void:
	_warned_template_z_below.clear()

## Stable dedupe key: resource path, or instance id for pathless templates.
static func _template_dedupe_key(indicator_template: PackedScene) -> String:
	if indicator_template == null:
		return "null"
	var path: String = indicator_template.resource_path
	if path.is_empty():
		return "instance:%d" % indicator_template.get_instance_id()
	return path

## Default indicator z_index, below the placement preview ghost
## ([member PlacementSettings.preview_instance_z_index], default 200) so the
## object silhouette stays readable. Overridable via
## [member PlacementSettings.indicator_z_index].
const DEFAULT_Z_INDEX: int = 150

## Creates indicators for each entry in [param position_rules_map].
##
## Keys are offsets from the positioner tile; each indicator lands on the
## matching absolute cell so the pattern follows the test object.
static func generate_indicators(
	position_rules_map: Dictionary[Vector2i, Array],
	indicator_template: PackedScene,
	parent_node: Node2D,
	targeting_state: GridTargetingState,
	test_object: Node2D,
	p_z_index: int = DEFAULT_Z_INDEX
) -> Array[RuleCheckIndicator2D]:
	var indicators: Array[RuleCheckIndicator2D] = []

	for position in position_rules_map.keys():
		var rules : Array[TileCheckRule] = []
		rules.append_array(position_rules_map[position])
		var indicator := create_indicator(position, rules, indicator_template, parent_node, p_z_index)
		if indicator:
			indicators.append(indicator)
			if targeting_state:
				var target_map := targeting_state.target_map
				if target_map and targeting_state.positioner:
					# Position indicators at absolute world positions
					# position_rules_map contains relative offsets from positioner
					var positioner_tile := target_map.local_to_map(target_map.to_local(targeting_state.positioner.global_position))
					var target_tile: Vector2i = positioner_tile + position
					indicator.global_position = target_map.to_global(target_map.map_to_local(target_tile))

	return indicators

## Creates one indicator at [param position] with the given rules, or null
## when the template or parent is missing.
static func create_indicator(
	position: Vector2i,
	rules: Array[TileCheckRule],
	indicator_template: PackedScene,
	parent_node: Node,
	p_z_index: int = DEFAULT_Z_INDEX
) -> RuleCheckIndicator2D:

	if not indicator_template:
		return null

	if not parent_node:
		return null

	PlacementLogger.debug("indicator_template=%s, parent_node=%s, position=%s" % [str(indicator_template), str(parent_node), str(position)])

	var indicator: RuleCheckIndicator2D = indicator_template.instantiate() as RuleCheckIndicator2D
	if not indicator:
		PlacementLogger.warn("IndicatorFactory2D: instantiate returned null for template %s" % [str(indicator_template)])
		return null

	# Diagnostics over asserts: report and continue.
	var shape_val := indicator.get("shape")
	if shape_val == null:
		PlacementLogger.warn("IndicatorFactory2D: indicator.shape is null or missing for %s" % [str(indicator)])
	elif not (shape_val is Shape2D):
		PlacementLogger.warn("IndicatorFactory2D: indicator.shape is not Shape2D; type=%s" % [str(type_string(typeof(shape_val)))])
	else:
		PlacementLogger.debug("indicator created with shape=%s, name=%s" % [str(shape_val.get_class()), indicator.name])

	PlacementLogger.debug("indicator validity_sprite=%s, show_indicators=%s, valid_settings=%s, invalid_settings=%s" % [
		str(indicator.validity_sprite),
		str(indicator.show_indicators),
		"null" if indicator.valid_settings == null else "set",
		"null" if indicator.invalid_settings == null else "set"
	])

	# Tests match the "Offset(X,Y)" prefix, so names must stay unique per tile.
	indicator.name = "RuleCheckIndicator2D-Offset(%d,%d)" % [position.x, position.y]

	# Vector2.ZERO keeps tile alignment exact.
	indicator.target_position = Vector2.ZERO

	# Matches the test harness expectation.
	indicator.collision_mask = 1

	# Templates at or above p_z_index keep their author intent. Below it they
	# would render under the placement preview, so bump to p_z_index and warn
	# once per template so the author can fix the .tscn.
	var template_key: String = _template_dedupe_key(indicator_template)
	if indicator.z_index < p_z_index:
		# z_index=0 is the engine default (unset); warn only for explicit values.
		if indicator.z_index > 0 and not _warned_template_z_below.has(template_key):
			_warned_template_z_below[template_key] = true
			PlacementLogger.warn(
				"IndicatorFactory2D: template '%s' ships with z_index=%d, below the configured p_z_index=%d. Bumping indicator z_index to %d so it renders above the placement preview. Update the template's z_index to silence this warning." % [template_key, indicator.z_index, p_z_index, p_z_index]
			)
		indicator.z_index = p_z_index

	parent_node.add_child(indicator)

	PlacementLogger.debug("indicator added to parent=%s, in_tree=%s, visible=%s, global_pos=%s" % [
		str(parent_node.name),
		str(indicator.is_inside_tree()),
		str(indicator.visible),
		str(indicator.global_position)
	])

	# add_rule() establishes the bidirectional link.
	for rule in rules:
		indicator.add_rule(rule)

	return indicator
