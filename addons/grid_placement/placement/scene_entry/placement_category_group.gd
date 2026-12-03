## A named set of [PlacementProfile]s shown together as one group of category
## tabs in [SceneEntrySelectionUI].
##
## Groups only decide which category tabs appear. They add no rules, tools, or
## snapping: an entry still gets those only from the profiles it lists.
class_name PlacementCategoryGroup
extends Resource

## Name shown on the group tab.
@export var display_name: StringName

## Icon shown on the group tab, when any.
@export var icon: Texture2D

## Profiles shown as category tabs inside this group.
@export var profiles: Array[PlacementProfile] = []

## Profiles to show for the group at [param p_index]. With no groups, returns
## every profile. An index past the last group selects the ungrouped profiles.
## Only profiles present in [param p_all] are returned.
static func visible_profiles(p_groups: Array[PlacementCategoryGroup], p_index: int, p_all: Array[PlacementProfile]) -> Array[PlacementProfile]:
	var result: Array[PlacementProfile] = []
	if p_groups.is_empty():
		result.append_array(p_all)
		return result
	if p_index >= p_groups.size():
		return ungrouped_profiles(p_groups, p_all)
	for profile in p_groups[p_index].profiles:
		if profile != null and p_all.has(profile) and not result.has(profile):
			result.append(profile)
	return result

## Profiles from [param p_all] that no group in [param p_groups] lists, in
## their original order.
static func ungrouped_profiles(p_groups: Array[PlacementCategoryGroup], p_all: Array[PlacementProfile]) -> Array[PlacementProfile]:
	var grouped: Array[PlacementProfile] = []
	for group in p_groups:
		grouped.append_array(group.profiles)
	var result: Array[PlacementProfile] = []
	for profile in p_all:
		if not grouped.has(profile) and not result.has(profile):
			result.append(profile)
	return result
