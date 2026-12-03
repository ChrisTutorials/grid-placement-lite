## Central pipeline for executing placement validation rules.
## Resolves rule tiers and aggregates results for both objects and terrain.
class_name PlacementValidationPipeline
extends RefCounted

## Validates a placement context by resolving and running all applicable rules.
static func validate(
	p_context: PlacementValidationContext,
	p_rules: Array[PlacementRule] = [],
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
	p_settings: PlacementSettings = null
) -> PlacementValidationResult:
	var results := PlacementValidationResult.new()
	if p_context == null:
		# No action, cell, or tiers to resolve: fail honestly instead
		# of null-dereferencing (or passing vacuously).
		results.add_cell_issue(
			PlacementActionData.INVALID_CELL,
			"PlacementValidationPipeline: null validation context; nothing was validated."
		)
		return results

	# If rules were passed explicitly, use them. Otherwise resolve from context.
	var rules_to_run := p_rules
	if rules_to_run.is_empty():
		rules_to_run = _resolve_rules(p_context, p_entry, p_palette, p_settings)

	# Run rules
	for rule in rules_to_run:
		if not rule:
			continue
		# 3D paints run only rules that opt into 3D terrain. 2D-authored
		# rules (indicator/collision state, Vector2i cells) must never
		# observe 3D coordinates they cannot interpret.
		if p_context.is_3d and not _supports_3d_terrain(rule):
			continue

		# Domain Check: Ensure the rule supports the current action type
		if not rule.get_supported_actions().has(p_context.action_type):
			results.add_cell_issue(p_context.cell, "Rule '%s' does not support action type '%s'." % [rule.resource_name if rule.resource_name != "" else rule.get_class(), str(p_context.action_type)])
			continue

		if p_context.action_type == PlacementValidationContext.ActionType.PAINT_TILE and rule is TilePaintRule:
			var paint_rule := rule as TilePaintRule
			var cell_issues: Array[String] = paint_rule.validate_cell(p_context)
			if p_context.is_3d:
				# 3D cells are Vector3i; the Vector2i-keyed cell map cannot
				# hold them. Aggregate through the rule result so
				# get_all_issues still reports every message.
				if not cell_issues.is_empty():
					results.add_rule_result(RuleResult.build(rule, cell_issues))
			else:
				for issue in cell_issues:
					results.add_cell_issue(p_context.cell, issue)

			# Also run base validation for RuleResult aggregation if it has custom logic
			var rule_res := rule.validate_placement()
			results.add_rule_result(rule_res)
		else:
			# Standard object/indicator validation
			var rule_res := rule.validate_placement()
			results.add_rule_result(rule_res)

			if not rule_res.is_successful() and p_context.cell != Vector2i.MAX:
				for issue in rule_res.get_issues():
					results.add_cell_issue(p_context.cell, issue)

	return results

## 3D-terrain opt-in: only TilePaintRule rules that declare 3D support
## evaluate 3D paints. Everything else (2D indicator/collision state,
## Vector2i-keyed logic) is skipped, never executed against 3D cells.
static func _supports_3d_terrain(p_rule: PlacementRule) -> bool:
	return p_rule is TilePaintRule and (p_rule as TilePaintRule).supports_3d_terrain()

## Public wrapper so batch validators can resolve the tiered rule set ONCE and
## reuse it across every cell in a multi-cell paint (rules are cell-independent;
## they read per-cell data from the context at validate time). Pass the result
## as [param p_rules] to [method validate] to skip per-cell rule resolution and
## per-cell rule allocation.
static func resolve_rules(
	p_context: PlacementValidationContext,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
	p_settings: PlacementSettings = null
) -> Array[PlacementRule]:
	return _resolve_rules(p_context, p_entry, p_palette, p_settings)

## Resolves the tiered rule set for the given context. Composition lives in
## PlacementRuleResolver (single authority); this only maps the
## context onto its tiers.
static func _resolve_rules(
	p_context: PlacementValidationContext,
	p_entry: TilePlacementEntry = null,
	p_palette: TerrainPalette = null,
	p_settings: PlacementSettings = null
) -> Array[PlacementRule]:
	if p_context.action_type == PlacementValidationContext.ActionType.PAINT_TILE:
		var entry_rules: Array = p_entry.placement_rules if p_entry else []
		var entry_ignore: bool = p_entry.ignore_base_rules if p_entry else false
		var palette_rules: Array = p_palette.placement_rules if p_palette else []
		var palette_ignore: bool = p_palette.ignore_base_rules if p_palette else false
		return PlacementRuleResolver.resolve_terrain(
			entry_rules, entry_ignore, palette_rules, palette_ignore, p_settings)

	elif p_context.action_type == PlacementValidationContext.ActionType.PLACE_OBJECT:
		var scene_entry: ScenePlacementEntry = p_context.scene_entry
		var entry_rules: Array = []
		var category_rules: Array = []
		var entry_ignore := false
		var profile_ignore := false
		if scene_entry != null:
			entry_rules = scene_entry.placement_rules
			entry_ignore = scene_entry.ignore_base_rules
			var profiles: Array = scene_entry.get("profiles")
			if profiles == null:
				profiles = []
			category_rules = PlacementProfile.resolve_category_rules(profiles)
			profile_ignore = PlacementRuleResolver.any_profile_ignores_base(profiles)
		return PlacementRuleResolver.resolve_object(
			[], category_rules, entry_rules, entry_ignore, profile_ignore)

	return []
