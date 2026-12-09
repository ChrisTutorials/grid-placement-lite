@tool
extends RefCounted

const STATUS_OK := &"ok"
const STATUS_ERROR := &"error"
const STATUS_OPTIONAL := &"optional"

## Owner-approved Lite guard (2026-11-06): Lite cuts ui/, so panel/profile
## criteria and the Setup UI/Setup Scene next steps are not part of a valid Lite
## rig. Remove this guard when validation is split into full-edition-only code.
static func _has_ui_kit() -> bool:
	return DirAccess.dir_exists_absolute("res://addons/grid_placement/ui")


static func inspect(root: Node) -> Array[Dictionary]:
	var diagnostics: Array[Dictionary] = []
	if root == null:
		diagnostics.append(_diag(STATUS_ERROR, "scene", "No edited scene is open", "Open the scene you want to validate."))
		return diagnostics

	var host := _find_node_by_script_name(root, "GridPlacementHost")
	if host == null:
		diagnostics.append(_diag(STATUS_ERROR, "host", "GridPlacementHost missing", "Add a GridPlacementHost to the scene root or systems scene."))
	else:
		diagnostics.append(_diag(STATUS_OK, "host", "GridPlacementHost found"))

	var context := _find_node_by_script_name(root, "PlacementLevelContext")
	if context == null:
		diagnostics.append(_diag(STATUS_ERROR, "level_context", "PlacementLevelContext missing", "Add one and assign a level surface (target_map or target_map_3d) plus objects_parent."))
	else:
		_append_level_context_checks(diagnostics, context)

	# 6.3: the placer is a reference, not a required node. A legacy PlacementOwner
	# is still checked; its absence is no longer an error.
	var owner := _find_node_by_script_name(root, "PlacementOwner")
	if owner != null:
		_append_property_check(diagnostics, owner, "owner_root", "PlacementOwner.owner_root assigned", "PlacementOwner.owner_root is empty", "Assign the player/controller root node.")
	else:
		var placer_positioner := _find_node_by_script_name(root, "GridPositioner2D")
		if placer_positioner == null:
			placer_positioner = _find_node_by_script_name(root, "GridPositioner3D")
		if placer_positioner != null and placer_positioner.get("placer_root") != null:
			diagnostics.append(_diag(STATUS_OK, "placer_root", "%s.placer_root assigned" % str(placer_positioner.get("placer_root"))))
		else:
			diagnostics.append(_diag(STATUS_OPTIONAL, "placer_root", "No placer assigned", "Optional: assign your player to GridPositioner2D/3D.placer_root or call PlacementSession.set_placer_root(). Needed only when an enabled rule, such as SpendMaterialsRuleById, requires a player."))

	# The host's internal session is composed at runtime, so editor validation
	# checks the authored controller/positioner session reference instead of
	# falsely requiring GridPlacementHost.configure() to have already executed.
	_append_positioner_checks(diagnostics, root)
	_append_startup_check(diagnostics, root)
	_append_camera_checks(diagnostics, root)
	_append_catalog_checks(diagnostics, root)
	_append_level_content_check(diagnostics, root)

	var blockers := _find_full_rect_mouse_blockers(root)
	if blockers.is_empty():
		diagnostics.append(_diag(STATUS_OK, "mouse_filter", "No full-screen mouse-filter blocker found"))
	else:
		for blocker in blockers:
			diagnostics.append(_diag(STATUS_ERROR, "mouse_filter", "Full-screen Control may block placement pointer input: %s" % str(blocker.get_path()), "Set mouse_filter to PASS/IGNORE, or constrain the Control to the UI region that should consume input."))

	if _has_ui_kit():
		var entry_ui := _find_node_by_script_name(root, "SceneEntrySelectionUI")
		if entry_ui != null:
			_append_scene_entry_selection_ui_checks(diagnostics, entry_ui)
		if _find_node_by_script_name(root, "PlaceRouterUI") != null \
			or entry_ui != null \
			or _find_node_by_script_name(root, "TerrainPaletteUI") != null:
			diagnostics.append(_diag(STATUS_OPTIONAL, "starter_ui", "Starter placement UI found"))
		else:
			diagnostics.append(_diag(STATUS_OPTIONAL, "starter_ui", "Starter placement UI not found", "Optional: add the starter UI templates if you want a ready-made catalog/palette."))
	return diagnostics


static func has_required_errors(diagnostics: Array[Dictionary]) -> bool:
	for diagnostic in diagnostics:
		if diagnostic.get("status", &"") == STATUS_ERROR:
			return true
	return false


static func render(diagnostics: Array[Dictionary]) -> Array[String]:
	var lines: Array[String] = ["Grid Placement Setup"]
	for diagnostic in diagnostics:
		var status: StringName = diagnostic.get("status", STATUS_ERROR)
		var prefix := "[ERROR]"
		if status == STATUS_OK:
			prefix = "[OK]"
		elif status == STATUS_OPTIONAL:
			prefix = "[OPTIONAL]"
		var line := "%s %s" % [prefix, str(diagnostic.get("message", ""))]
		var fix := str(diagnostic.get("fix", ""))
		if not fix.is_empty():
			line += " - " + fix
		lines.append(line)
	return lines


static func _append_scene_entry_selection_ui_checks(diagnostics: Array[Dictionary], ui: Node) -> void:
	var missing: Array[String] = []
	if ui.get("ui_root") == null:
		missing.append("ui_root")
	if ui.get("tab_container") == null:
		missing.append("tab_container")
	if missing.is_empty():
		diagnostics.append(_diag(STATUS_OK, "entry_ui_internal_nodes", "SceneEntrySelectionUI internal node references assigned"))
		return

	diagnostics.append(_diag(
		STATUS_ERROR,
		"entry_ui_internal_nodes",
		"SceneEntrySelectionUI is missing required internal node references: %s" % ", ".join(missing),
		"Instance res://templates/grid_placement_templates/ui/placement_panel/placement_panel.tscn — the shipped placement UI. If you are intentionally composing a custom UI, assign ui_root and tab_container in the Inspector."
	))


## Level surface checks. Exactly one surface is expected: a 2D TileMapLayer
## (`target_map`) or a 3D GridMap (`target_map_3d`).
static func _append_level_context_checks(diagnostics: Array[Dictionary], context: Node) -> void:
	var has_2d: bool = context.get("target_map") != null
	var has_3d: bool = context.get("target_map_3d") != null
	if has_2d and has_3d:
		diagnostics.append(_diag(STATUS_ERROR, "target_map", "PlacementLevelContext has both target_map and target_map_3d assigned", "Assign exactly one surface: target_map for 2D TileMapLayer levels, target_map_3d for 3D GridMap levels."))
	elif has_2d:
		diagnostics.append(_diag(STATUS_OK, "target_map", "PlacementLevelContext.target_map assigned (2D)"))
	elif has_3d:
		diagnostics.append(_diag(STATUS_OK, "target_map_3d", "PlacementLevelContext.target_map_3d assigned (3D)"))
	else:
		diagnostics.append(_diag(STATUS_ERROR, "target_map", "PlacementLevelContext has no target surface", "Assign target_map (TileMapLayer) for 2D levels or target_map_3d (GridMap) for 3D levels."))

	_append_property_check(diagnostics, context, "objects_parent", "PlacementLevelContext.objects_parent assigned", "PlacementLevelContext.objects_parent is empty", "Assign the Node2D/Node3D parent that receives placed objects.")


## Controller checks. Accepts either dimension's positioner, since both
## self-register their assigned session with the nearest GridPlacementHost.
static func _append_positioner_checks(diagnostics: Array[Dictionary], root: Node) -> void:
	var positioner := _find_node_by_script_name(root, "GridPositioner2D")
	var positioner_name := "GridPositioner2D"
	if positioner == null:
		positioner = _find_node_by_script_name(root, "GridPositioner3D")
		positioner_name = "GridPositioner3D"

	if positioner == null:
		diagnostics.append(_diag(STATUS_ERROR, "positioner", "No grid positioner found", "Add GridPositioner2D for TileMapLayer levels or GridPositioner3D for GridMap levels; it supplies cursor/targeting input."))
		diagnostics.append(_diag(STATUS_ERROR, "host_session", "PlacementSession wiring cannot be resolved", "Add a GridPositioner2D or GridPositioner3D and assign its PlacementSession; runtime self-registration will bind that session to GridPlacementHost."))
		return

	var session: Variant = positioner.get("session")
	if session == null:
		diagnostics.append(_diag(STATUS_ERROR, "positioner", "%s.session is empty" % positioner_name, "Assign the PlacementSession used by this controller."))
		diagnostics.append(_diag(STATUS_ERROR, "host_session", "PlacementSession wiring is incomplete", "Assign %s.session; it self-registers that session with GridPlacementHost at runtime." % positioner_name))
		return

	diagnostics.append(_diag(STATUS_OK, "positioner", "%s session assigned" % positioner_name))
	diagnostics.append(_diag(STATUS_OK, "host_session", "PlacementSession has an authored host-registration path"))


## Catalog/terrain check. An empty catalog on a level whose surface exposes
## terrain items is the step-7 failure: the Terrain route renders zero swatches
## even though the MeshLibrary/TileSet is fine. Name the catalog, not the
## surface, because the surface is not what is missing.
static func _append_catalog_checks(diagnostics: Array[Dictionary], root: Node) -> void:
	var host := _find_node_by_script_name(root, "GridPlacementHost")
	if host == null:
		return
	var session: Variant = host.get("session")
	if session == null:
		return
	var catalog: Variant = session.get("catalog")
	if catalog == null:
		diagnostics.append(_diag(
			STATUS_ERROR, "catalog",
			"PlacementSession.catalog is not assigned",
			("Run Setup Scene or assign a PlacementCatalog to the session." if _has_ui_kit() else "Assign a PlacementCatalog with at least one entry to the session.")))
		return
	var raw_entries: Variant = catalog.get("tile_entries")
	var tile_entries: Array = raw_entries if raw_entries is Array else []
	_append_catalog_entry_checks(diagnostics, catalog)
	var surface := _find_level_surface(root)
	# A MeshLibrary with no tile entries is a normal object-only level: the
	# terrain route is simply empty. It is missing optional content, not a rig
	# blocker, so it must never read as a required error (#1954).
	if tile_entries.is_empty() and _surface_has_terrains(surface):
		diagnostics.append(_diag(
			STATUS_OPTIONAL, "catalog_tiles",
			"PlacementSession.catalog has no tile entries; the surface exposes terrain items, so the Terrain route will show no swatches",
			("Run Setup Scene to populate tile entries from the level surface, or add TilePlacementEntry resources to the catalog. Object placement works without them." if _has_ui_kit() else "Add TilePlacementEntry resources to the catalog, or leave the terrain route unused. Object placement works without them.")))
	elif tile_entries.is_empty():
		diagnostics.append(_diag(STATUS_OK, "catalog_tiles", "PlacementSession.catalog has no tile entries (object-only level)"))
	else:
		diagnostics.append(_diag(
			STATUS_OK, "catalog_tiles",
			"PlacementSession.catalog has %d tile entr%s" % [
				tile_entries.size(), "y" if tile_entries.size() == 1 else "ies"]))


## A catalog entry the panel cannot show is not a usable entry: the panel scans
## the catalog and builds one tab per PlacementProfile, so a ScenePlacementEntry
## with no profile never appears in the UI.
static func _append_catalog_entry_checks(diagnostics: Array[Dictionary], catalog: Variant) -> void:
	var raw: Variant = catalog.get("scene_entries")
	var entries: Array = raw if raw is Array else []
	var with_scene: Array = []
	var selectable: Array = []
	for entry: Variant in entries:
		if entry == null or entry.get("packed_scene") == null:
			continue
		with_scene.append(entry)
		var profiles: Variant = entry.get("profiles")
		if profiles is Array and not (profiles as Array).is_empty():
			selectable.append(entry)
	if not _has_ui_kit():
		# Lite has no panel tabs, so a packed scene is a usable entry.
		if with_scene.is_empty():
			diagnostics.append(_diag(STATUS_OPTIONAL, "catalog_entries",
				"PlacementSession.catalog has no object entries",
				"Add a ScenePlacementEntry with a packed scene to the catalog."))
		else:
			diagnostics.append(_diag(STATUS_OK, "catalog_entries",
				"%d catalog entr%s with a packed scene" % [with_scene.size(), "y" if with_scene.size() == 1 else "ies"]))
		return
	if not selectable.is_empty():
		diagnostics.append(_diag(STATUS_OK, "catalog_entries",
			"%d selectable catalog entr%s" % [selectable.size(), "y" if selectable.size() == 1 else "ies"]))
	elif with_scene.is_empty():
		diagnostics.append(_diag(STATUS_OPTIONAL, "catalog_entries",
			"PlacementSession.catalog has no object entries",
			"Add a ScenePlacementEntry with a packed scene and one PlacementProfile to the catalog."))
	else:
		diagnostics.append(_diag(STATUS_OPTIONAL, "catalog_entries",
			"%d catalog entr%s with a packed scene %s no PlacementProfile: the panel shows no tab for %s"
				% [with_scene.size(), "y" if with_scene.size() == 1 else "ies",
					"carries" if with_scene.size() == 1 else "carry", "it" if with_scene.size() == 1 else "them"],
			"Add one PlacementProfile to ScenePlacementEntry.profiles; the panel builds one tab per profile."))


## The authored level surface, resolving a NodePath or a direct Node reference.
static func _find_level_surface(root: Node) -> Node:
	var context := _find_node_by_script_name(root, "PlacementLevelContext")
	if context == null:
		return null
	for property_name: StringName in [&"target_map_3d", &"target_map"]:
		var wired: Variant = context.get(property_name)
		if wired is NodePath:
			var resolved := context.get_node_or_null(wired)
			if resolved != null:
				return resolved
		elif wired is Node:
			return wired
	return null


## Session/host startup. The editor cannot see a controller, so it reports the
## authored shape: a host that configures itself, or one a controller owns and
## must configure. Neither is an error; an unconfigured host that never starts
## is what the message prevents.
static func _append_startup_check(diagnostics: Array[Dictionary], root: Node) -> void:
	var host := _find_node_by_script_name(root, "GridPlacementHost")
	if host == null or host.get("session") == null:
		return
	if bool(host.get("auto_configure")):
		diagnostics.append(_diag(STATUS_OK, "host_startup", "GridPlacementHost starts itself (auto_configure)"))
		return
	diagnostics.append(_diag(
		STATUS_OPTIONAL, "host_startup",
		"GridPlacementHost.auto_configure is off: a controller owns startup",
		"Call configure() and register_session() from your controller before placing, or enable auto_configure."))


## The camera the pointer is projected through. 2D placement converts the
## pointer to a world position through the CURRENT Camera2D's canvas transform,
## so without one every aim lands on a non-finite position and nothing places;
## 3D aims through GridPositioner3D.camera. A missing camera is a rig error, not
## optional content.
static func _append_camera_checks(diagnostics: Array[Dictionary], root: Node) -> void:
	var surface := _find_level_surface(root)
	if surface == null:
		# No surface yet: the target_map error already names the next action.
		return
	if surface is GridMap:
		var positioner := _find_node_by_script_name(root, "GridPositioner3D")
		if positioner == null:
			return
		# `camera` may stay empty: the 3D positioner falls back to the viewport's
		# active camera. What it cannot do is aim with no Camera3D at all.
		var camera_3d := _find_camera_3d(root)
		if positioner.get("camera") != null:
			diagnostics.append(_diag(STATUS_OK, "camera", "GridPositioner3D.camera assigned"))
		elif camera_3d != null:
			diagnostics.append(_diag(STATUS_OK, "camera", "Camera3D '%s' found (viewport active camera)" % camera_3d.name))
		else:
			diagnostics.append(_diag(
				STATUS_ERROR, "camera",
				"No Camera3D in the scene; the 3D cursor has no camera to cast from",
				"Add a Camera3D to the scene, or assign one to GridPositioner3D.camera."))
		return
	var camera_2d := _find_camera_2d(root)
	if camera_2d == null:
		diagnostics.append(_diag(
			STATUS_ERROR, "camera",
			"No Camera2D in the scene; 2D placement cannot convert the pointer to a world position",
			("Run Setup Scene again to add a default Camera2D, or add one yourself and make it current." if _has_ui_kit() else "Add a Camera2D yourself and make it current.")))
	elif not camera_2d.enabled:
		diagnostics.append(_diag(
			STATUS_ERROR, "camera",
			"Camera2D '%s' is disabled; 2D placement cannot project the pointer" % camera_2d.name,
			"Enable that Camera2D, or add an enabled one."))
	else:
		diagnostics.append(_diag(STATUS_OK, "camera", "Camera2D '%s' found" % camera_2d.name))


## The first authored 2D camera, whatever the node's own current flag says: the
## editor validation runs against an authored scene, which may not be current.
static func _find_camera_2d(root: Node) -> Camera2D:
	for node in root.find_children("*", "Camera2D", true, false):
		var camera := node as Camera2D
		if camera != null:
			return camera
	return null


static func _find_camera_3d(root: Node) -> Camera3D:
	for node in root.find_children("*", "Camera3D", true, false):
		var camera := node as Camera3D
		if camera != null:
			return camera
	return null


## Ground is the author's level content, not plugin output: an unpainted surface
## is not an error, but it is why the first placement would be refused. Reported
## as OPTIONAL so it never turns the rig red on its own.
static func _append_level_content_check(diagnostics: Array[Dictionary], root: Node) -> void:
	var surface := _find_level_surface(root)
	if surface == null:
		return
	var cells := 0
	if surface is GridMap:
		cells = (surface as GridMap).get_used_cells().size()
	elif surface is TileMapLayer:
		cells = (surface as TileMapLayer).get_used_cells().size()
	if cells > 0:
		diagnostics.append(_diag(STATUS_OK, "level_content", "Level surface has %d placed cell%s" % [cells, "" if cells == 1 else "s"]))
	else:
		diagnostics.append(_diag(
			STATUS_OPTIONAL, "level_content",
			"Level surface is empty: no GridMap cells / TileMapLayer tiles painted yet",
			"Paint the ground you want to place on. The plugin does not invent level content."))


## Three separate answers instead of one green/red verdict: whether the RIG is
## wired, which workflows the scene can actually offer, and whether a first
## placement would succeed. A constructed rig with an empty level or no catalog
## entry is configured, not playable.
static func summarize(root: Node, diagnostics: Array[Dictionary]) -> Dictionary:
	var rig_ok := not has_required_errors(diagnostics)
	var surface := _find_level_surface(root)
	var entries := _selectable_entries(root)
	var terrain_ready := _surface_has_terrains(surface) and not _catalog_tile_entries(root).is_empty()
	var workflows: Array[String] = []
	var dimension := "3D" if surface is GridMap else "2D"
	if not entries.is_empty():
		workflows.append("%s object placement (%d entr%s)" % [dimension, entries.size(), "y" if entries.size() == 1 else "ies"])
	if terrain_ready:
		workflows.append("%s terrain painting" % dimension)
	var has_ui := not _has_ui_kit() or _has_starter_ui(root)
	var ground := _surface_has_content(surface)
	var ready := rig_ok and ground and not workflows.is_empty() and has_ui

	var lines: Array[String] = []
	lines.append("Rig configured: %s" % ("yes" if rig_ok else "no (%d blocker%s)" % [_error_count(diagnostics), "" if _error_count(diagnostics) == 1 else "s"]))
	lines.append("Available workflows: %s" % ("none" if workflows.is_empty() else ", ".join(workflows)))
	lines.append("Ready to place: %s" % ("yes" if ready else "no"))
	var next := _next_action(diagnostics, surface, ground, workflows, has_ui)
	if not next.is_empty():
		lines.append("Next step: " + next)
	return {"lines": lines, "ready": ready}


## First thing standing between the author and a first placement, in the order
## the wizard would hit it. A rig blocker outranks content, and optional content
## is phrased as content, never as a plugin error.
static func _next_action(
	diagnostics: Array[Dictionary],
	p_surface: Node,
	p_ground: bool,
	p_workflows: Array[String],
	p_has_ui: bool,
) -> String:
	for diagnostic in diagnostics:
		if diagnostic.get("status", &"") == STATUS_ERROR:
			var fix := str(diagnostic.get("fix", ""))
			if not fix.is_empty():
				return fix
	if p_surface == null:
		return "Assign a level surface on PlacementLevelContext."
	if not p_ground:
		return "Paint the level surface (GridMap cells / TileMapLayer tiles) so there is ground to place on."
	if p_workflows.is_empty():
		# The catalog diagnostics already name what is missing and where; reuse
		# their fix instead of a second, vaguer sentence.
		var catalog_fix := _diagnostic_fix(diagnostics, &"catalog_entries")
		if not catalog_fix.is_empty():
			return catalog_fix
		return "Add one entry: a ScenePlacementEntry with a packed scene plus a PlacementProfile, appended to the session catalog." \
			if _has_ui_kit() else "Add a ScenePlacementEntry with a packed scene to the session catalog."
	if not p_has_ui:
		return "Run Project > Tools > Grid Placement/Setup UI to add the selection panel."
	return ""


static func _diagnostic_fix(diagnostics: Array[Dictionary], key: StringName) -> String:
	for diagnostic in diagnostics:
		if diagnostic.get("key", &"") == key:
			return str(diagnostic.get("fix", ""))
	return ""


static func _error_count(diagnostics: Array[Dictionary]) -> int:
	var count := 0
	for diagnostic in diagnostics:
		if diagnostic.get("status", &"") == STATUS_ERROR:
			count += 1
	return count


static func _has_starter_ui(root: Node) -> bool:
	return _find_node_by_script_name(root, "SceneEntrySelectionUI") != null \
		or _find_node_by_script_name(root, "PlaceRouterUI") != null \
		or _find_node_by_script_name(root, "TerrainPaletteUI") != null


static func _scene_catalog(root: Node) -> Variant:
	var host := _find_node_by_script_name(root, "GridPlacementHost")
	if host == null:
		return null
	var session: Variant = host.get("session")
	if session == null:
		return null
	return session.get("catalog")


## Entries the panel can actually show: a packed scene AND at least one profile.
static func _selectable_entries(root: Node) -> Array:
	var catalog: Variant = _scene_catalog(root)
	if catalog == null:
		return []
	var raw: Variant = catalog.get("scene_entries")
	var entries: Array = raw if raw is Array else []
	var selectable: Array = []
	for entry: Variant in entries:
		if entry == null or entry.get("packed_scene") == null:
			continue
		if not _has_ui_kit():
			selectable.append(entry)
			continue
		var profiles: Variant = entry.get("profiles")
		if profiles is Array and not (profiles as Array).is_empty():
			selectable.append(entry)
	return selectable


static func _catalog_tile_entries(root: Node) -> Array:
	var catalog: Variant = _scene_catalog(root)
	if catalog == null:
		return []
	var raw: Variant = catalog.get("tile_entries")
	return raw if raw is Array else []


static func _surface_has_content(p_surface: Node) -> bool:
	if p_surface is GridMap:
		return (p_surface as GridMap).get_used_cells().size() > 0
	if p_surface is TileMapLayer:
		return (p_surface as TileMapLayer).get_used_cells().size() > 0
	return false


static func _surface_has_terrains(p_surface: Node) -> bool:
	if p_surface is GridMap:
		var grid := p_surface as GridMap
		return grid.mesh_library != null and not grid.mesh_library.get_item_list().is_empty()
	if p_surface is TileMapLayer:
		var map := p_surface as TileMapLayer
		if map.tile_set == null:
			return false
		for set_idx: int in map.tile_set.get_terrain_sets_count():
			if map.tile_set.get_terrains_count(set_idx) > 0:
				return true
	return false


static func _append_property_check(diagnostics: Array[Dictionary], node: Node, property_name: String, ok: String, error: String, fix: String) -> void:
	if node.get(property_name) != null:
		diagnostics.append(_diag(STATUS_OK, StringName(property_name), ok))
	else:
		diagnostics.append(_diag(STATUS_ERROR, StringName(property_name), error, fix))


static func _diag(status: StringName, key: StringName, message: String, fix: String = "") -> Dictionary:
	return {"status": status, "key": key, "message": message, "fix": fix}


static func _find_node_by_script_name(node: Node, script_name: String) -> Node:
	var script := node.get_script() as Script
	if script != null and script.get_global_name() == script_name:
		return node
	for child in node.get_children():
		var found := _find_node_by_script_name(child, script_name)
		if found != null:
			return found
	return null


static func _find_full_rect_mouse_blockers(root: Node) -> Array[Control]:
	var blockers: Array[Control] = []
	_collect_full_rect_mouse_blockers(root, blockers)
	return blockers


static func _collect_full_rect_mouse_blockers(node: Node, blockers: Array[Control]) -> void:
	if node is Control:
		var control := node as Control
		if control.visible and control.mouse_filter == Control.MOUSE_FILTER_STOP \
			and _is_full_rect_chain(control):
			blockers.append(control)
	for child in node.get_children():
		_collect_full_rect_mouse_blockers(child, blockers)


## A full-rect control only blocks the pointer when its parent chain is also
## full-rect. The activity log's PanelContainer fills its small HUD widget; it
## is not a full-screen blocker.
static func _is_full_rect_chain(p_control: Control) -> bool:
	var current: Node = p_control
	while current is Control:
		var control := current as Control
		if not (is_equal_approx(control.anchor_left, 0.0) \
				and is_equal_approx(control.anchor_top, 0.0) \
				and is_equal_approx(control.anchor_right, 1.0) \
				and is_equal_approx(control.anchor_bottom, 1.0)):
			return false
		current = current.get_parent()
	return true
