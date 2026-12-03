## The objects and terrains a player can place.
##
## Assign it to [member PlacementSession.catalog]. Look entries up by display
## name or terrain name. A catalog may use any of its three arrays, in any
## combination: [member scene_entries] holds objects the player commits,
## [member tile_entries] holds terrains the player paints, and [member sequences]
## groups several scene entries into one cycling catalog slot.
## [codeblock]
## var catalog := PlacementCatalog.new()
## catalog.scene_entries.append(preload("res://objects/box.tres"))
## catalog.scene_entries.append(preload("res://objects/wall.tres"))
## catalog.tile_entries.append(preload("res://terrains/grass.tres"))
##
## var box: ScenePlacementEntry = catalog.find_scene_entry(&"box")
## var grass: TilePlacementEntry = catalog.find_tile_entry(&"grass")
## [/codeblock]
class_name PlacementCatalog
extends Resource

## Scene entries, one [ScenePlacementEntry] per object: the scenes the player
## selects and commits on a 2D [TileMapLayer] level or a 3D [GridMap] level.
## Looked up by [member ScenePlacementEntry.get_display_name], so each entry's
## display name must be unique.
@export var scene_entries: Array[ScenePlacementEntry] = []

## Paintable terrains, one [TilePlacementEntry] per terrain: surfaces the player
## paints onto a [TileMapLayer], resolved by
## [member TilePlacementEntry.terrain_name] matching a terrain name in the
## level's [TileSet]. Unlike [member scene_entries], these place no scene - they
## edit the tile surface itself, and nothing is committed for them.
##
## Leave this empty when nothing is painted through the catalog: object-only
## levels, and levels whose surface is authored directly in the editor (for
## example a 3D [GridMap] painted by hand). An empty array is valid and reports
## no issue in [method verify_catalog].
@export var tile_entries: Array[TilePlacementEntry] = []

## Variant groups, one [SceneEntrySequence] per slot: several
## [ScenePlacementEntry] variants the player cycles through with the left/right
## arrows instead of picking them separately. Each variant keeps its own
## placement rules.
##
## Like [member scene_entries] this is authoritative once a catalog is wired -
## the selection UI falls back to scanning its own folder only when there is no
## catalog at all. Leave it empty when nothing is grouped; the UI then lists
## scene entries one slot each. An empty array is valid and reports no issue in
## [method verify_catalog].
@export var sequences: Array[SceneEntrySequence] = []

## Finds a scene entry by its [member ScenePlacementEntry.get_display_name].
## Returns [code]null[/code] if no match is found.
func find_scene_entry(p_name: StringName) -> ScenePlacementEntry:
	for entry in scene_entries:
		if entry != null and entry.get_display_name() == p_name:
			return entry
	return null

## Finds a tile entry by its [member TilePlacementEntry.terrain_name].
## Returns [code]null[/code] if no match is found.
func find_tile_entry(p_name: StringName) -> TilePlacementEntry:
	for entry in tile_entries:
		if entry != null and entry.terrain_name == p_name:
			return entry
	return null

## Finds a sequence by its [member SceneEntrySequence.display_name].
## Returns [code]null[/code] if no match is found.
func find_sequence(p_name: StringName) -> SceneEntrySequence:
	for sequence in sequences:
		if sequence != null and StringName(sequence.display_name) == p_name:
			return sequence
	return null

## Verifies that every loaded entry is structurally valid.

## Returns an [Array] of human-readable issue strings, one per problem.
## Empty array means the catalog is healthy. Designed to be called at
## startup (e.g. after the session is loaded) and routed through
## [PlacementLogger.warn] / [push_warning] so users see invalid entries
## immediately rather than only when they try to click them.

## Catches:
## - null entries in [member scene_entries] / [member tile_entries] /
## [member sequences] (a .tres path that failed to resolve)
## - sequences whose own [method SceneEntrySequence.get_editor_issues] reports a
## problem (empty display name, no variants, an invalid variant)
## - scene entries whose [member ScenePlacementEntry.packed_scene] is
## null (the scene_entry points to a deleted scene)
## - scene entries with no [member ScenePlacementEntry.display_name]
## (the UI would label it "Unknown")
## - scene entries missing a script (orphan resource)
## - tile entries with no [member TilePlacementEntry.terrain_name]
## (the painter cannot resolve them)

## [param p_resource_path] Optional. When provided, included in each
## issue for log traceability.
func verify_catalog(p_resource_path: String = "") -> Array[String]:
	var issues: Array[String] = []
	var prefix: String = "[PlacementCatalog]"
	if not p_resource_path.is_empty():
		prefix = "[PlacementCatalog %s]" % p_resource_path

	for i in scene_entries.size():
		var entry: Resource = scene_entries[i]
		if entry == null:
			issues.append("%s scene_entries[%d] is null — referenced .tres path failed to load" % [prefix, i])
			continue
		var packed_scene: PackedScene = entry.get("packed_scene")
		if packed_scene == null:
			var display_name_v: Variant = entry.get("display_name")
			issues.append("%s scene_entries[%d] (display_name=%s) has null packed_scene — referenced .tscn is missing or stale" % [
				prefix, i, str(display_name_v)
			])
		if entry.get_script() == null:
			issues.append("%s scene_entries[%d] has no script attached" % [prefix, i])
		var dn: Variant = entry.get("display_name")
		if dn == null or (dn is String and (dn as String).is_empty()) or (dn is StringName and (dn as StringName).is_empty()):
			issues.append("%s scene_entries[%d] has empty display_name — UI will label it 'Unknown'" % [prefix, i])

	for i in sequences.size():
		var sentry: Resource = sequences[i]
		if sentry == null:
			issues.append("%s sequences[%d] is null — referenced .tres path failed to load" % [prefix, i])
			continue
		if sentry.get_script() == null:
			issues.append("%s sequences[%d] has no script attached" % [prefix, i])
			continue
		# The sequence owns its own validation (including each variant's), so the
		# catalog only surfaces it rather than re-deriving the same checks.
		for seq_issue: String in sentry.get_editor_issues():
			issues.append("%s sequences[%d]: %s" % [prefix, i, seq_issue])

	for i in tile_entries.size():
		var tentry: Resource = tile_entries[i]
		if tentry == null:
			issues.append("%s tile_entries[%d] is null — referenced .tres path failed to load" % [prefix, i])
			continue
		var tname: Variant = tentry.get("terrain_name")
		if tname == null or (tname is String and (tname as String).is_empty()) or (tname is StringName and (tname as StringName).is_empty()):
			issues.append("%s tile_entries[%d] has empty terrain_name — painter cannot resolve" % [prefix, i])
		if tentry.get_script() == null:
			issues.append("%s tile_entries[%d] has no script attached" % [prefix, i])

	# Duplicate lookup keys silently shadow: find_*() resolves to the FIRST
	# match, so a twin must be loud at verify time.
	var seen_scene_names: Dictionary = {}
	for i in scene_entries.size():
		var entry: Resource = scene_entries[i]
		if entry == null:
			continue
		var key := _non_empty_name_key(entry.get("display_name"))
		if key.is_empty() or not seen_scene_names.has(key):
			seen_scene_names[key] = i
			continue
		issues.append("%s scene_entries[%d] duplicates display_name=%s (first at scene_entries[%d]) — lookups and id registration resolve to the first" % [
			prefix, i, key, seen_scene_names[key]
		])
	var seen_sequence_names: Dictionary = {}
	for i in sequences.size():
		var entry: Resource = sequences[i]
		if entry == null:
			continue
		var key := _non_empty_name_key(entry.get("display_name"))
		if key.is_empty() or not seen_sequence_names.has(key):
			seen_sequence_names[key] = i
			continue
		issues.append("%s sequences[%d] duplicates display_name=%s (first at sequences[%d]) — lookups resolve to the first" % [
			prefix, i, key, seen_sequence_names[key]
		])
	var seen_terrain_names: Dictionary = {}
	for i in tile_entries.size():
		var entry: Resource = tile_entries[i]
		if entry == null:
			continue
		var key := _non_empty_name_key(entry.get("terrain_name"))
		if key.is_empty() or not seen_terrain_names.has(key):
			seen_terrain_names[key] = i
			continue
		issues.append("%s tile_entries[%d] duplicates terrain_name=%s (first at tile_entries[%d]) — lookups and id registration resolve to the first" % [
			prefix, i, key, seen_terrain_names[key]
		])

	return issues


## Normalizes a Variant name field to its lookup key, or "" when empty.
## String and StringName spellings of one name must collide as one key.
static func _non_empty_name_key(p_name: Variant) -> String:
	if p_name == null:
		return ""
	if p_name is String and not (p_name as String).is_empty():
		return p_name
	if p_name is StringName and not (p_name as StringName).is_empty():
		return String(p_name)
	return ""


## Convenience: verifies the catalog and routes any issues to
## [PlacementLogger.warn]. Returns the number of issues found.
## Useful as a startup hook: call after the catalog is wired into the
## session and before the user clicks anything.
func verify_and_log(p_resource_path: String = "") -> int:
	var issues: Array[String] = verify_catalog(p_resource_path)
	for issue in issues:
		PlacementLogger.warn(issue)
	return issues.size()
