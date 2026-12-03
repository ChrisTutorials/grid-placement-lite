## Groups variants of one object into a single catalog slot.
##
## Players cycle through the variants with the left/right arrows (shown when
## there are two or more), for example Basic Tower, Heavy Tower, Rapid Tower.
## Each variant keeps its own placement rules.
##
## Add sequences to [member SceneEntrySelectionUI.sequences] or put them in its
## [member SceneEntrySelectionUI.sequences_folder].
## [codeblock]
## var tower_sequence := SceneEntrySequence.new()
## tower_sequence.display_name = "Defense Towers"
## tower_sequence.scene_entries = [basic_tower, heavy_tower, rapid_tower]
## [/codeblock]
class_name SceneEntrySequence
extends PlacementResource

## Name of the sequence as a whole.
@export var display_name: String = "Sequence"
## The variants, in the order players cycle through them.
@export var scene_entries: Array[ScenePlacementEntry] = []
## Optional icon for the sequence as a whole.
@export var icon: Texture2D

## Returns the total number of scene_entry variants in this sequence.
## Used by UI components to determine if variant cycling controls should be displayed.
## [return] Number of scene_entry variants (0 if empty)
func count() -> int:
	return scene_entries.size()

## Retrieves a specific scene_entry variant by its index position.
## [param index] Zero-based index of the variant to retrieve
## [return] ScenePlacementEntry resource at the specified index, or null if index is out of bounds
func get_variant(index: int) -> ScenePlacementEntry:
	if index < 0 or index >= scene_entries.size():
		return null
	return scene_entries[index]

## Gets the display name for a specific variant, with fallback handling.
## [param index] Zero-based index of the variant to get the name for
## [return] Display name of the variant, or fallback "Variant N" if unavailable
func variant_display_name(index: int) -> String:
	var variant_resource: ScenePlacementEntry = get_variant(index)
	if variant_resource == null:
		return "<Unknown>"
	if not variant_resource.display_name.is_empty():
		return String(variant_resource.display_name)
	return "Variant %d" % (index + 1)


## Validates the sequence configuration and returns any editor-time issues found.
## Performs sequence-level validation and delegates individual scene_entry validation
## to each ScenePlacementEntry object for proper separation of concerns.
## [return] Array of validation issue descriptions, empty if no issues found
func get_editor_issues() -> Array[String]:
	# Collection to accumulate all validation issues found
	var validation_issues: Array[String] = []

	if display_name.is_empty():
		validation_issues.append("SceneEntrySequence: Display name is empty")

	if scene_entries.is_empty():
		validation_issues.append("SceneEntrySequence: No scene_entries configured in the sequence")

	# Validate each scene_entry in the sequence
	for entry_index in range(scene_entries.size()):
		var current_entry := scene_entries[entry_index]
		if current_entry == null:
			validation_issues.append("SceneEntrySequence: ScenePlacementEntry at index %d is null" % entry_index)
		else:
			# Delegate individual scene_entry validation to the ScenePlacementEntry object
			var entry_validation_issues := current_entry.get_editor_issues()
			for individual_issue in entry_validation_issues:
				validation_issues.append("SceneEntrySequence[%d]: %s" % [entry_index, individual_issue])

	return validation_issues


## Validates the sequence for runtime usage and returns any issues found.
## Includes sequence-level validation plus full scene_entry validation.
## Note: Individual scene_entry.get_runtime_issues() calls already include their
## editor issues, preventing duplication while ensuring complete coverage.
## [return] Array of validation issue descriptions, empty if no issues found
func get_runtime_issues() -> Array[String]:
	# Collection to accumulate all runtime validation issues
	var runtime_validation_issues: Array[String] = []

	# Perform sequence-level validation (same as editor validation)
	if display_name.is_empty():
		runtime_validation_issues.append("SceneEntrySequence: Display name is empty")

	if scene_entries.is_empty():
		runtime_validation_issues.append("SceneEntrySequence: No scene_entries configured in the sequence")

	# Validate each scene_entry for runtime issues (includes editor + runtime validation)
	for entry_index in range(scene_entries.size()):
		var current_entry := scene_entries[entry_index]
		if current_entry == null:
			runtime_validation_issues.append("SceneEntrySequence: ScenePlacementEntry at index %d is null" % entry_index)
		else:
			# Delegate full validation to the individual ScenePlacementEntry
			# Note: scene_entry.get_runtime_issues() already includes editor issues
			var full_entry_issues := current_entry.get_runtime_issues()
			for individual_runtime_issue in full_entry_issues:
				runtime_validation_issues.append("SceneEntrySequence[%d]: %s" % [entry_index, individual_runtime_issue])

	return runtime_validation_issues
