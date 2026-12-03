## Creates and prepares 2D object preview nodes from scene entries.
class_name PreviewFactory
extends RefCounted

const WARNING_INVALID_ENTRY := "Invalid scene_entry resource. Can't instantiate. [%s]"

## Ghost transparency for 2D object previews. The preview renders ABOVE the
## validity overlays (preview_instance_z_index over indicator_z_index), so an
## opaque ghost hides the per-cell valid/fail colors beneath the art. Matches
## the 2D terrain ghost alpha (TerrainPreview.preview_self_modulate).
const GHOST_MODULATE_ALPHA: float = 0.6

var _building_settings : PlacementSettings
## Replaces the building settings from [param p_config]. Returns false when
## the session is null.
func resolve_placement_dependencies(p_config: PlacementSession) -> bool:
	if p_config == null:
		return false

	_building_settings = p_config.get_settings().building
	return true


## This factory currently has no runtime checks.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	return issues

## Creates a factory with the settings used to prepare previews.
func _init(p_building_settings : PlacementSettings) -> void:
	_building_settings = p_building_settings

## Instantiates and attaches the scene entry's preview under [param p_positioner],
## removing scripts not listed in [member PlacementSettings.preview_kept_script_types].
## Returns null when the entry is invalid.
##
## The root node of the scene will be assigned the preview_root_script if any is in the settings
## [param p_tile_size] is the targeted map's cell size; it drives the CELL_TOP_LEFT
## seat (pass Vector2i.ZERO to skip anchor shifting entirely). [param p_anchor_mode]
## is the RESOLVED anchor (entry explicit value, or the settings default when the
## entry inherits — see [method PreviewBuilder.resolve_anchor_mode]).
func instance_preview(
	p_entry : ScenePlacementEntry,
	p_positioner : Node2D,
	p_tile_size: Vector2i = Vector2i.ZERO,
	p_anchor_mode: ScenePlacementEntry.CellAnchorMode = ScenePlacementEntry.CellAnchorMode.CELL_CENTER,
) -> Node2D:
	var root_script : Script = _building_settings.preview_root_script

	if p_entry == null:
		PlacementLogger.warn( "ScenePlacementEntry is null, cannot instance preview.")
		return null

	var validation_issues : Array[String] = p_entry.get_editor_issues()

	if not validation_issues.is_empty():
		for issue in validation_issues:
			PlacementLogger.warn(issue)
		PlacementLogger.warn(WARNING_INVALID_ENTRY % p_entry)
		return null

	# Instantiate the packed scene directly (do not duplicate — duplication may strip children/scripts)
	var new_instance := p_entry.packed_scene.instantiate()

	# Mark the preview as a preview so save systems can filter it out
	new_instance.set_meta(PlacementEnums.PlacementMeta.PREVIEW, true)

	# Use centralized utility to remove scripts and disable processing
	PlacementManipulationCopyUtils.prepare_manipulation_copy(new_instance, _building_settings.preview_kept_script_types)

	if root_script and new_instance.get_script() == null:
		new_instance.set_script(root_script)

	# Handle name conflicts before adding to parent
	var desired_name := p_entry.get_packed_root_name()
	# Parent the preview under the positioner's ManipulationParent (when present)
	# so rotation/flip transforms applied during placement-preview inherit to the
	# preview via the scene tree. Falls back to the positioner root for custom
	# positioners that don't ship a ManipulationParent child, preserving the
	# earlier behavior of parenting directly to the positioner.
	var preview_host: Node2D = _find_preview_host(p_positioner)
	var existing_child := preview_host.get_node_or_null(NodePath(desired_name))
	if existing_child and existing_child != new_instance:
		# Remove the existing child with the same name (likely an old preview)
		preview_host.remove_child(existing_child)
		existing_child.queue_free()

	new_instance.name = desired_name
	preview_host.add_child(new_instance)
	# Shift the complete scene; do not rewrite authored sprite/collision offsets.
	new_instance.position = ScenePlacementEntry.cell_anchor_offset(p_anchor_mode, p_tile_size)
	new_instance.z_index = _building_settings.preview_instance_z_index
	# Ghost the art so the z=150 validity overlays stay visible beneath the
	# z=200 preview. Only the alpha changes; authored RGB tints are kept.
	if new_instance is CanvasItem:
		var ghost_modulate := (new_instance as CanvasItem).modulate
		ghost_modulate.a = GHOST_MODULATE_ALPHA
		(new_instance as CanvasItem).modulate = ghost_modulate

	# Debug: log the children of the created preview and detect collision nodes
	var child_names := []
	for c in new_instance.get_children():
		child_names.append(str(c.get_class()) + ":" + str(c.name))
	PlacementLogger.verbose( "instance_preview: created preview '%s' with children=%s" % [new_instance.name, str(child_names)])
	# Detect collision-related nodes
	var collision_nodes := []
	for c in new_instance.get_children():
		if c is CollisionPolygon2D or c is CollisionShape2D or c.get_class().find("Collision") != -1:
			collision_nodes.append(str(c.get_class()) + ":" + str(c.name))
	if collision_nodes.size() == 0:
		PlacementLogger.verbose( "instance_preview: No collision nodes found directly under preview root")
	else:
		PlacementLogger.verbose( "instance_preview: collision nodes=%s" % [str(collision_nodes)])
	return new_instance


## Resolves the node that should parent the preview. Prefers the positioner's
## [ManipulationParent] child so placement-preview rotation/flip inherit
## via the scene tree; falls back to the positioner root for custom positioners
## that lack a ManipulationParent.
static func _find_preview_host(p_positioner: Node2D) -> Node2D:
	for child: Node in p_positioner.get_children():
		if child is ManipulationParent:
			return child
	return p_positioner
