## Reusable placement rules, tools, and a catalog category shared by scene
## entries. Assign profiles in [member ScenePlacementEntry.profiles].
##
## Replaces [code]CategoricalTag[/code] from 5.x; see the 6.0 migration guide.
## A profile adds its rules and tools to every entry that uses it, and also
## acts as a category tab in [SceneEntrySelectionUI].
## Rules run after base rules and before the entry's own rules.
class_name PlacementProfile
extends Resource

@export_group("Identity")
## Description shown in the UI. Supports BBCode.
@export_multiline var description: String

## Name shown in the UI.
@export var display_name: StringName

## Icon shown in the UI, such as on the category tab.
@export var icon: Texture2D

## Tooltip for the category tab. Most useful when the tab shows only an
## icon, so players can still see what the category holds.
@export var tooltip: String = ""

@export_group("Rules")
## Rules checked for every entry with this profile, after the base rules and
## before the entry's own rules.
@export var placement_rules: Array[PlacementRule] = []

## When on, entries with this profile skip the base rules. Rules from their
## other profiles and their own rules still apply. To drop every inherited
## rule for one entry, use [member ScenePlacementEntry.ignore_base_rules].
@export var ignore_base_rules: bool = false

@export_group("Placement")
## Placement tools (single, line, rectangle) allowed for entries with this
## profile. Tools from all of an entry's profiles are combined; the entry can
## change the result with [member ScenePlacementEntry.tool_override_mode].
@export var supported_object_tools: Array[PlacementEnums.ObjectTool] = [PlacementEnums.ObjectTool.SINGLE]

## Collects placement rules from an array of [PlacementProfile]s.
## Profiles with [code]null[/code] entries are gracefully skipped.
## Returns a flat array suitable for three-tier rule combination.
static func resolve_category_rules(p_profiles: Array) -> Array[PlacementRule]:
	var rules: Array[PlacementRule] = []
	for profile in p_profiles:
		if profile == null:
			continue
		for rule in profile.placement_rules:
			if rule != null:
				rules.append(rule)
	return rules

## Collects supported object tools from an array of [PlacementProfile]s.
## Duplicates are removed; [enum SINGLE] is always present as the fallback.
## Returns a deduplicated [Array] of [enum ObjectTool] ints.
static func collect_supported_tools(p_profiles: Array[PlacementProfile]) -> Array[PlacementEnums.ObjectTool]:
	var tools: Array[PlacementEnums.ObjectTool] = [PlacementEnums.ObjectTool.SINGLE]
	for profile in p_profiles:
		if profile == null:
			continue
		for tool in profile.supported_object_tools:
			if not tools.has(tool):
				tools.append(tool)
	return tools
