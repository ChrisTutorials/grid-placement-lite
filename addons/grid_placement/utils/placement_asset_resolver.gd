## Centralized asset resolver for loading Grid Building resources from folders.

## Provides unified loading functionality for scene_entries, category tags, and other
## Grid Building assets. Supports both folder-based loading and individual asset arrays.
## Handles resource validation and provides consistent error handling across the plugin.
class_name PlacementAssetResolver
extends RefCounted

## Result structure for asset loading operations
class LoadResult:
	var assets: Array = []
	var errors: Array[String] = []
	var warnings: Array[String] = []

	func is_successful() -> bool:
		return errors.is_empty()


## Loads scene_entries from a folder path
static func load_scene_entries(folder_path: String, individual_entries: Array[ScenePlacementEntry] = []) -> Array[ScenePlacementEntry]:
	var result := load_assets_of_type(folder_path, ScenePlacementEntry, individual_entries)
	if not result.is_successful():
		PlacementLogger.error("Failed to load scene_entries from '%s': %s" % [folder_path, str(result.errors)])

	# Convert generic array to typed array
	var typed_result: Array[ScenePlacementEntry] = []
	for asset in result.assets:
		if asset is ScenePlacementEntry:
			typed_result.append(asset as ScenePlacementEntry)
	return typed_result

## Loads scene_entries and returns detailed LoadResult for advanced error handling
static func load_scene_entries_with_result(folder_path: String, individual_entries: Array[ScenePlacementEntry] = []) -> LoadResult:
	return load_assets_of_type(folder_path, ScenePlacementEntry, individual_entries)

## Loads category tags from a folder path
static func load_profiles(folder_path: String, individual_profiles: Array[PlacementProfile] = []) -> Array[PlacementProfile]:
	var result := load_assets_of_type(folder_path, PlacementProfile, individual_profiles)
	if not result.is_successful():
		PlacementLogger.error("Failed to load profiles from '%s': %s" % [folder_path, str(result.errors)])

	# Convert generic array to typed array
	var typed_result: Array[PlacementProfile] = []
	for asset in result.assets:
		if asset is PlacementProfile:
			typed_result.append(asset as PlacementProfile)
	return typed_result

## Loads category tags and returns detailed LoadResult for advanced error handling
static func load_profiles_with_result(folder_path: String, individual_profiles: Array[PlacementProfile] = []) -> LoadResult:
	return load_assets_of_type(folder_path, PlacementProfile, individual_profiles)

## Loads scene_entry sequences from a folder path
static func load_scene_entry_sequences(folder_path: String, individual_sequences: Array[SceneEntrySequence] = []) -> Array[SceneEntrySequence]:
	var result := load_assets_of_type(folder_path, SceneEntrySequence, individual_sequences)
	if not result.is_successful():
		PlacementLogger.error("Failed to load scene_entry sequences from '%s': %s" % [folder_path, str(result.errors)])

	# Convert generic array to typed array
	var typed_result: Array[SceneEntrySequence] = []
	for asset in result.assets:
		if asset is SceneEntrySequence:
			typed_result.append(asset as SceneEntrySequence)
	return typed_result

## Loads scene_entry sequences and returns detailed LoadResult for advanced error handling
static func load_scene_entry_sequences_with_result(folder_path: String, individual_sequences: Array[SceneEntrySequence] = []) -> LoadResult:
	return load_assets_of_type(folder_path, SceneEntrySequence, individual_sequences)

## Generic asset loading function that can load any resource type from a folder
static func load_assets_of_type(folder_path: String, asset_type: GDScript, individual_assets: Array = []) -> LoadResult:
	var result := LoadResult.new()

	# Start with individual assets if provided
	for asset in individual_assets:
		if asset != null and asset.get_script() == asset_type:
			result.assets.append(asset)
		elif asset != null:
			result.warnings.append("Individual asset type mismatch: expected %s, got %s" % [asset_type.get_global_name(), asset.get_class()])
		else:
			result.warnings.append("Individual asset is null")

	# Load from folder if path is provided
	if folder_path != null and folder_path != "":
		var folder_result := _load_from_folder(folder_path, asset_type)
		result.assets.append_array(folder_result.assets)
		result.errors.append_array(folder_result.errors)
		result.warnings.append_array(folder_result.warnings)

	return result

## Internal helper to load assets from a folder.
## Uses ResourceLoader.list_directory() which works correctly in exported projects
## (including web/PCK) where DirAccess methods cannot enumerate .tres resource files.
static func _load_from_folder(folder_path: String, asset_type: GDScript) -> LoadResult:
	var result := LoadResult.new()

	if folder_path == null or folder_path == "":
		result.errors.append("Folder path is empty")
		return result

	if not folder_path.begins_with("res://") and not folder_path.begins_with("user://"):
		result.errors.append("Path '%s' is not a valid resource path. Use 'res://' or 'user://' paths." % folder_path)
		return result

	var entries := ResourceLoader.list_directory(folder_path)
	if entries.is_empty():
		return result

	for entry in entries:
		if entry.ends_with("/"):
			# Recursively scan sub folders for assets
			var sub_path := folder_path.path_join(entry)
			var sub_result := _load_from_folder(sub_path, asset_type)
			result.assets.append_array(sub_result.assets)
			result.errors.append_array(sub_result.errors)
			result.warnings.append_array(sub_result.warnings)
		elif entry.ends_with(".tres"):
			var full_path := folder_path.path_join(entry)
			var load_result := _load_single_asset(full_path, asset_type)

			if load_result.asset != null:
				result.assets.append(load_result.asset)
			elif not load_result.errors.is_empty():
				for error in load_result.errors:
					if not error.begins_with("Resource type mismatch"):
						result.errors.append(error)

	return result

## Result structure for single asset loading
class SingleAssetResult:
	var asset: Resource = null
	var errors: Array[String] = []
	var warnings: Array[String] = []

## Internal helper to load a single asset file with tolerance for type mismatches
static func _load_single_asset(file_path: String, expected_type: GDScript) -> SingleAssetResult:
	var result := SingleAssetResult.new()
	var expected_name := expected_type.get_global_name() if expected_type.get_global_name() != "" else str(expected_type)

	# When scanning mixed folders in the editor, avoid loading resources with a
	# known mismatched script_class. Some mismatched .tres files can emit
	# typed-array engine errors while deserializing before we get a chance to
	# filter them after load.

	# Editor-only: in exported builds text resources are converted to binary and
	# ResourceLoader.exists(path, <script class>) reports false even for matching
	# resources, which silently emptied every folder scan (empty build panels on
	# web, ). Exports fall through to the plain existence check and rely on
	# the post-load type check below.
	if expected_type.get_global_name() != "" and OS.has_feature("editor"):
		if not ResourceLoader.exists(file_path, expected_type.get_global_name()):
			return result
	elif not ResourceLoader.exists(file_path):
		result.errors.append("Resource file does not exist: %s" % file_path)
		return result

	var resource := ResourceLoader.load(file_path)
	if resource == null:
		result.warnings.append("Skipped '%s': ResourceLoader.load returned null (may have missing dependencies)" % file_path)
		return result

	# Check if the resource is of the expected type (handles inheritance)
	var is_correct_type := is_instance_of(resource, expected_type)

	if is_correct_type:
		result.asset = resource
	# else: folder scans tolerate type mismatches (mixed resource types in
	# one folder are normal), so mismatched files are skipped silently.

	return result
