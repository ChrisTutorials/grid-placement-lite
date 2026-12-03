## Single composition authority for 2D rule tiers: global -> group -> entry.
##
## Both the object path (PlacementValidator/IndicatorManager) and the terrain
## path (PlacementValidationPipeline) resolve through here; the executors
## stay separate where their runtime needs differ. Resolution is pure
## composition — no validation, no indicators, no scene access.
##
## Ignore semantics: an ENTRY-level ignore keeps only that entry's own rules
## (the entry author's explicit choice). A PROFILE-level ignore drops only
## the global/base tier — sibling-profile and entry rules survive, so one
## profile can never silently erase rules supplied by unrelated profiles.
class_name PlacementRuleResolver
extends RefCounted


## Object composition: base (global) -> category (profiles) -> entry.
static func resolve_object(
	p_base: Array,
	p_category: Array,
	p_entry_rules: Array,
	p_entry_ignore: bool,
	p_profile_ignore: bool,
) -> Array[PlacementRule]:
	var resolved: Array[PlacementRule] = []
	if p_entry_ignore:
		_append_rules(resolved, p_entry_rules)
		return resolved
	if not p_profile_ignore:
		_append_rules(resolved, p_base)
	_append_rules(resolved, p_category)
	_append_rules(resolved, p_entry_rules)
	return resolved


## Terrain composition: entry -> palette -> global. An implicit collision
## default runs first only when no included tier configures one explicitly.
## Repeated references run once; distinct configured resources survive.
static func resolve_terrain(
	p_entry_rules: Array,
	p_entry_ignore: bool,
	p_palette_rules: Array,
	p_palette_ignore: bool,
	p_settings: PlacementSettings,
) -> Array[PlacementRule]:
	var resolved: Array[PlacementRule] = []
	_append_rules(resolved, p_entry_rules)
	if p_entry_ignore:
		return resolved
	_append_rules(resolved, p_palette_rules)
	if p_palette_ignore:
		return resolved
	if p_settings == null:
		return resolved
	_append_rules(resolved, p_settings.base_tile_paint_rules)
	if not _has_collision_rule(resolved):
		# The default fast-fails before authored rules. Explicit rules keep
		# their own position and configuration within the tier order.
		resolved.push_front(TilePaintCollisionRule.new())
	if p_settings.terrain_paint_requires_existing_cell:
		var gate_rule := ExistingCellRule.new()
		resolved.append(gate_rule)
	return resolved


## True when any profile in the list opts out of the global/base tier.
static func any_profile_ignores_base(p_profiles: Array[PlacementProfile]) -> bool:
	for profile in p_profiles:
		if profile != null and bool(profile.get("ignore_base_rules")):
			return true
	return false


static func _append_rules(p_out: Array[PlacementRule], p_rules: Array) -> void:
	for rule in p_rules:
		if rule != null and not p_out.has(rule):
			p_out.append(rule)


## True when the tier list already carries a collision rule (explicit
## authoring wins over auto-injection).
static func _has_collision_rule(p_rules: Array[PlacementRule]) -> bool:
	for rule in p_rules:
		if rule is TilePaintCollisionRule:
			return true
	return false
