## Describes a scene object that can be placed and its placement options.
##
## Add entries to a [PlacementCatalog] or a [SceneEntrySelectionUI]. Replaces
## the 5.x [code]Entry[/code] class.
class_name ScenePlacementEntry
extends PlacementEntry

@export_group("Scene")
## Name shown to players.
@export var display_name: StringName

## Where on the targeted 2D cell the object's root node is placed.
##
## [b]INHERIT[/b] (default) uses [member PlacementSettings.default_cell_anchor_mode],
## so you can change it for the whole game in one place.
##
## For art centered on its root, pick per axis: an odd number of cells uses
## the cell center, an even number uses the cell's top or left edge.
## On a 32px grid: 32x32, 96x96, and 96x32 use CELL_CENTER; 64x64 uses
## CELL_TOP_LEFT; 256x96 uses CELL_CENTER_LEFT; 96x256 uses CELL_TOP_CENTER.
## For art that overhangs or is not centered, offset the child nodes in the
## scene. The root's position saved in the scene is ignored.
enum CellAnchorMode { INHERIT, CELL_CENTER, CELL_TOP_LEFT, CELL_CENTER_LEFT, CELL_TOP_CENTER }

## Offset from the target cell center, in grid-local coordinates.
## INHERIT must be resolved by the caller; without settings it keeps CENTER.
static func cell_anchor_offset(p_mode: CellAnchorMode, p_tile_size: Vector2i) -> Vector2:
	match p_mode:
		CellAnchorMode.CELL_TOP_LEFT:
			return -Vector2(p_tile_size) * 0.5
		CellAnchorMode.CELL_CENTER_LEFT:
			return Vector2(-p_tile_size.x * 0.5, 0.0)
		CellAnchorMode.CELL_TOP_CENTER:
			return Vector2(0.0, -p_tile_size.y * 0.5)
	return Vector2.ZERO


# Tile-space occupancy on non-orthogonal layouts derives from measured
# collision, never from this file: see
# PlacementGeometryUtils.collision_covered_tiles (the collision-calculated
# footprint — world AABBs of diamond-adjacent blocks overlap even when the
# blocks only share an edge, so tile sets are the exact comparator).

## 2D only. Where on the targeted cell the object's root node is placed.
## See [enum CellAnchorMode].
@export var cell_anchor_mode: CellAnchorMode = CellAnchorMode.INHERIT

## Scene to instance when placed.
@export var packed_scene: PackedScene

@export_group("Profiles")
## Profiles that add shared rules, tools, and a catalog category to this
## entry. See [PlacementProfile].
@export var profiles: Array[PlacementProfile]

@export_group("3D Snap")
## 3D only. How this object attaches to the grid and to other pieces.
@export var snap_profile_3d: PlacementSnapProfile3D

## 3D only. Optional rule the game adds on top of the plugin's occupancy,
## grounding and attachment checks — see [PlacementCellPolicy3D]. Leave empty
## unless the game has a rule of its own (for example one room per storey).
@export var cell_policy_3d: PlacementCellPolicy3D

@export_group("2D Footprint & Stacking")
## Size of the object in 2D world units, for smooth (free) placement. The
## rectangle is centered on the object. Smooth placement is blocked until
## this is set.
@export var footprint_2d: Vector2 = Vector2.ZERO

## 2D only. Size, in grid cells, of the top surface other items can be
## stacked on. A 2x3 table uses [code]Vector2(2, 3)[/code] and holds 6 items.
## Zero (default) means nothing can be stacked on this object.
@export var surface_size_2d_cells: Vector2 = Vector2.ZERO

## 2D only. Extra stacking levels this object supports above its top
## surface. 0 means a single flat surface. A barrel with a lid might use 1.
@export_range(0, 8, 1) var surface_height_2d: int = 0

## 2D only. When on, this object is placed on top of whatever is in the
## targeted cell, like a book on a table. The table sets
## [member surface_size_2d_cells]. An object can do both. With nothing to
## stack on, the object is placed on the ground as usual.
@export var stacks_on_surface: bool = false

## True when this entry is one half of the stacking contract, in either
## direction. A pure stackable, a pure surface host, or both.
func is_2d_stack_participant() -> bool:
	return stacks_on_surface \
		or ObjectSurfaceValidation2D.offers_surface(self)

@export_group("3D Footprints & Seam")
## 3D only. Size of the object in GridMap cells (x, z) for grid placement.
## The targeted cell is the footprint's lowest corner. Every covered cell is
## checked.
@export var footprint_3d: Vector2i = Vector2i.ONE

## 3D only. Size of the object in world units, for smooth (free) placement.
## The box is centered on the object. Smooth placement is blocked until this
## is set.[br][br]
## EDGE pieces in grid placement also use x as their length along the edge
## and z as their thickness, so a mesh can overhang (such as fence rails)
## without blocking the next edge. When unset, an EDGE piece takes one edge.
@export var footprint_3d_world: Vector3 = Vector3.ZERO

## 3D only. Bounding box of the scene's meshes, unrotated and relative to the
## scene root. Used only when
## [member PlacementSnapProfile3D.seam_close_to_partner] is on.
@export var seam_bounds_3d: AABB = AABB(Vector3.ZERO, Vector3.ZERO)

## Measured entry-local mesh bounds for EDGE span validation. Warmed by the
## owning service (selection, direct validation, restore); entries are
## immutable once placed, so one measurement per entry object holds for its
## lifetime. Empty until warmed: readers treat that as "keep legacy
## single-edge behavior", never as a zero span.
var _span_bounds: AABB = AABB()
var _span_bounds_ready: bool = false

@export_group("3D Surface Support Overrides")
## Overrides [member ObjectPlacementSettings3D.min_support_ratio] for this
## entry. -1 uses the setting.
@export_range(-1.0, 1.0, 0.01) var custom_min_support_ratio: float = -1.0

## Overrides [member ObjectPlacementSettings3D.world_up_clearance] for this
## entry. -1 uses the setting.
@export_range(-1.0, 1000.0, 0.01, "or_greater") var custom_world_up_clearance: float = -1.0

## Overrides [member ObjectPlacementSettings3D.max_support_planarity_error]
## for this entry. -1 uses the setting.
@export_range(-1.0, 10.0, 0.01, "or_greater") var custom_max_support_planarity_error: float = -1.0

## Overrides [member ObjectPlacementSettings3D.max_unsupported_edge_ratio]
## for this entry. -1 uses the setting.
@export_range(-1.0, 1.0, 0.01) var custom_max_unsupported_edge_ratio: float = -1.0

## Overrides [member ObjectPlacementSettings3D.require_center_support] for
## this entry. Inherit uses the setting.
@export_enum("Inherit:-1", "Disabled:0", "Required:1") var custom_require_center_support: int = -1

@export_group("Tools")
## How [member tool_overrides] changes the placement tools this entry gets
## from its profiles.
@export var tool_override_mode: PlacementEnums.ToolOverrideMode = PlacementEnums.ToolOverrideMode.INHERIT

## Placement tools used with [member tool_override_mode]:
## - INHERIT: ignored; the profiles' tools are used.
## - REPLACE: only these tools are used.
## - ADD: these tools are added to the profiles' tools.
## - REMOVE: these tools are removed from the profiles' tools.
@export var tool_overrides: Array[PlacementEnums.ObjectTool] = []

@export_group("Catalog")
## 3D only. When on, this object is ground decoration (grass, flowers) that is
## removed automatically when something else is placed on its cells, instead
## of blocking it.
@export var is_clearable_decor: bool = false

## When on, the catalog shows this entry as locked and it cannot be selected.
## Use it for objects the player has not unlocked yet.
@export var catalog_locked: bool = false:
	set(value):
		if catalog_locked == value:
			return
		catalog_locked = value
		emit_changed()

## Sums the canonical id -> amount build costs across this entry's
## [SpendMaterialsRuleById] placement rules.
func get_build_costs() -> Dictionary[StringName, int]:
	var costs: Dictionary[StringName, int] = {}
	for rule in placement_rules:
		if rule is SpendMaterialsRuleById:
			for id: StringName in rule.costs:
				costs[id] = costs.get(id, 0) + rule.costs[id]
	return costs

## The name shown in catalogs and logs.
func get_display_name() -> StringName:
	return display_name

## Dictionary that locates this entry for a save file: its resource path, plus
## its UID when [param p_include_uid] is true.
func get_load_data(p_include_uid: bool) -> Dictionary:
	var dictionary := {
		Names.FILE_PATH: resource_path,
	}
	if p_include_uid:
		dictionary[Names.UID] = ResourceUID.id_to_text(ResourceLoader.get_resource_uid(resource_path))
	return dictionary

## Resolves the saved entry back to its resource. Save data is external
## input: every field is validated and the resource must exist and type-check.
## [return] The entry, or null when the reference is malformed or the resource
## no longer exists (callers fail the restore instead of instantiating).
static func load_resource(p_load_data: Dictionary) -> ScenePlacementEntry:
	if (OS.has_feature("editor") or OS.has_feature("web")) && p_load_data.has(Names.UID) \
			and p_load_data[Names.UID] is String:
		var uid_str: String = p_load_data[Names.UID]
		if not uid_str.is_empty():
			var uid_int: int = ResourceUID.text_to_id(uid_str)
			if ResourceUID.has_id(uid_int):
				var by_uid: ScenePlacementEntry = load(uid_str) as ScenePlacementEntry
				if by_uid != null:
					return by_uid
	if not p_load_data.has(Names.FILE_PATH) or not p_load_data[Names.FILE_PATH] is String \
			or (p_load_data[Names.FILE_PATH] as String).is_empty():
		return null
	var file_path: String = p_load_data[Names.FILE_PATH]
	if not ResourceLoader.exists(file_path):
		return null
	return load(file_path) as ScenePlacementEntry

## Root node name of [member packed_scene], or NO_PACKED_SCENE.
func get_packed_root_name() -> StringName:
	if packed_scene:
		return packed_scene._bundled["names"][0]
	return &"NO_PACKED_SCENE"

## True when this entry mounts on a 3D GRID socket (EDGE, FACE, CORNER, or
## TOP) instead of free CELL volume. Socket mounts keep their GRID snapping
## in every coordinate mode: SMOOTH never free-places them.
func is_grid_socket_mount() -> bool:
	if snap_profile_3d == null:
		return false
	return snap_profile_3d.snap_mode != PlacementSnapProfile3D.SnapMode.CELL

## Resolves which [enum ObjectTool]s are available by merging profile-supported
## tools with the entry's override mode.
func resolve_object_tools() -> Array[PlacementEnums.ObjectTool]:
	var tools: Array[PlacementEnums.ObjectTool]
	match tool_override_mode:
		PlacementEnums.ToolOverrideMode.REPLACE:
			tools = tool_overrides.duplicate()
		_:
			tools = PlacementProfile.collect_supported_tools(profiles)
			match tool_override_mode:
				PlacementEnums.ToolOverrideMode.ADD:
					for t in tool_overrides:
						if not tools.has(t):
							tools.append(t)
				PlacementEnums.ToolOverrideMode.REMOVE:
					for t in tool_overrides:
						tools.erase(t)
	if not tools.has(PlacementEnums.ObjectTool.SINGLE):
		tools.append(PlacementEnums.ObjectTool.SINGLE)
	return tools

## Authoring problems (missing scene, invalid rules) shown as editor warnings;
## empty when valid.
func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []
	if packed_scene == null:
		issues.append("[packed_scene] is null but should be set to the scene you want to instance.")
	var valid_rule_count := 0
	for rule_idx in range(0, placement_rules.size(), 1):
		if placement_rules[rule_idx] != null:
			valid_rule_count += 1
	if valid_rule_count == 0 and placement_rules.size() > 0:
		issues.append("No valid placement rules found at %s" % resource_path)
	return issues


func _validate_property(property: Dictionary) -> void:
	if property.name == Names.FILE_PATH:
		property.hint = PROPERTY_HINT_OBJECT_ID
	if property.name == "scene" && packed_scene == null:
		pass
	if property.name == "placement_rules":
		var valid_rule_count := 0
		for rule_idx in range(0, placement_rules.size(), 1):
			if is_instance_valid(placement_rules[rule_idx]):
				valid_rule_count += 1
		if valid_rule_count == 0 and placement_rules.size() > 0:
			pass


## Measures _span_bounds once: union of the packed scene's mesh AABBs in
## entry-local space, probed off-tree so no scene callbacks run. Idempotent;
## meshless or sceneless entries keep the empty AABB (legacy behavior).
func _ensure_span_bounds() -> void:
	if _span_bounds_ready:
		return
	_span_bounds_ready = true
	if packed_scene == null:
		return
	var instance := packed_scene.instantiate()
	var probe := instance as Node3D
	if probe == null:
		# A non-3D root (a 2D entry handed to a 3D service) has no 3D span;
		# free it instead of leaking the orphaned instance.
		if instance != null:
			instance.free()
		return
	# Composed by hand from local transforms: the probe never enters the
	# tree, and global_transform off-tree errors (it can only return the
	# identity top and logs red on every read).
	var acc := AABB()
	var found := false
	var nodes: Array[Node] = [probe]
	var xforms: Array[Transform3D] = [Transform3D.IDENTITY]
	while not nodes.is_empty():
		var node: Node = nodes.pop_back()
		var parent_xf: Transform3D = xforms.pop_back()
		var self_xf := parent_xf
		if node is Node3D:
			self_xf = parent_xf * (node as Node3D).transform
			if node is MeshInstance3D:
				var mi := node as MeshInstance3D
				if mi.mesh != null:
					var box: AABB = self_xf * mi.mesh.get_aabb()
					acc = box if not found else acc.merge(box)
					found = true
		for child: Node in node.get_children():
			nodes.append(child)
			xforms.append(self_xf)
	probe.free()
	if found:
		_span_bounds = acc


## Measured entry-local mesh bounds, or empty when never warmed (see above).
## Pure read for validation; warming is the owning service's job.
func _read_span_bounds() -> AABB:
	if not _span_bounds_ready:
		return AABB()
	return _span_bounds

class Names:
	const UID = "uid"
	const FILE_PATH = "file_path"
