## Tints the placed 3D object under the cursor, with a color for each mode
## (info, build, move, demolish).
##
## While an object is being moved, the tint shows whether it can be dropped
## where it is. The object's own materials are not changed. Hidden when
## nothing is hovered or placement is off.
class_name TargetHighlight3D
extends PlacementNode3D

## Scene-tree group the highlight adds itself to.
const HIGHLIGHT_GROUP := "grid_placement_target_highlight_3d"

## How the hovered object is shown. MESH tints the object itself. BOX draws a
## wireframe box around it.
enum DisplayMode { MESH, BOX }

const COLOR_INFO := Color(0.65, 0.85, 1.0)
const COLOR_BUILD := Color(0.45, 1.0, 0.55)
const COLOR_MOVE := Color(1.0, 0.85, 0.3)
## Fallback demolish colors when no HighlightSettings are configured; they
## mirror the demolish_valid_color/demolish_invalid_color defaults. Configured
## values win, so 3D and 2D answer with the same two colors.
const COLOR_DEMOLISH_VALID := Color(0.45, 1.0, 0.5)
const COLOR_DEMOLISH_INVALID := Color(1.0, 0.45, 0.45)
## Fallback carry colors when no HighlightSettings are configured; mirror the
## move_valid_color/move_invalid_color defaults.
const COLOR_MOVE_VALID := Color(0.2, 1.0, 0.2)
const COLOR_MOVE_INVALID := Color(1.0, 0.2, 0.2)
## Overlay tint strength in MESH mode when the session configures no
## HighlightSettings; mirrors [member HighlightSettings.overlay_alpha]. Light
## enough that a box tinting a whole row of buildings reads as feedback rather
## than as an error state.
const OVERLAY_ALPHA := 0.25
## Emission strength of cutout surface tints. The clone keeps the authored
## albedo, so the mode color reads as a glow over the intact texture.
const EMISSION_ENERGY := 0.5

## How the hovered object is shown. MESH (default) tints the object itself.
## BOX draws a wireframe box around it.
@export var display_mode: DisplayMode = DisplayMode.MESH:
	set(value):
		if display_mode == value:
			return
		display_mode = value
		_clear_mesh_highlight()
		_highlighted_root = null
		_applied_box_roots = []
		_applied_refused_box_roots = []
		_has_box = false
		if is_node_ready():
			_refresh()

var _targeting_state: GridTargetingState
var _mode_state: ModeState
var _manipulation_state: ManipulationState
## Configured carry colors (same resource the 2D highlighter uses); falls
## back to COLOR_MOVE_VALID/COLOR_MOVE_INVALID when unconfigured.
var highlight_settings: HighlightSettings
var _mesh_instance: MeshInstance3D
var _material: StandardMaterial3D
var _drawn_box := AABB()
var _drawn_boxes: Array[AABB] = []
var _has_box := false
## Per-color overlay materials, built lazily and shared across targets.
var _overlay_materials: Dictionary[Color, StandardMaterial3D] = {}
## Highlighted mesh instances to the overlay each carried before tinting
## (usually null). Restored on unhover so game overlays survive.
var _highlighted: Dictionary = {}
## Per-surface tint clones, cached per [base material, tint key] and shared
## across instances.
var _tinted_materials: Dictionary = {}
## Instances with per-surface tints to the surface override each surface
## carried before tinting (usually null). Restored on unhover.
var _highlighted_surfaces: Dictionary = {}
var _highlighted_root: Node3D = null
## Demolish-box victims to tint alongside the hover target, pushed by the
## manipulation dispatch while a box is active. Demolish-valid: these are the
## objects the release will delete, and the box only exists in demolish mode.
var _box_roots: Array[Node3D] = []
## Box roots the tint pass currently has applied (change detection).
var _applied_box_roots: Array[Node3D] = []
## Boxed objects the release would refuse (demolish turned off in their
## Manipulatable settings). Tinted demolish-invalid so they read as untouchable
## rather than untouched. Objects with no Manipulatable never get here.
var _refused_box_roots: Array[Node3D] = []
var _applied_refused_box_roots: Array[Node3D] = []


func _ready() -> void:
	add_to_group(HIGHLIGHT_GROUP)
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.albedo_color = COLOR_INFO
	_material.no_depth_test = false
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.name = "Box"
	_mesh_instance.material_override = _material
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mesh_instance)
	top_level = true
	visible = false
	set_process(false)


func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	_disconnect_state_signals()
	_targeting_state = null
	_mode_state = null
	_manipulation_state = null
	highlight_settings = null
	if p_container != null:
		var states: PlacementStates = p_container.get_states()
		if states != null:
			_targeting_state = states.targeting
			_mode_state = states.mode
			_manipulation_state = states.manipulation
		var visual := p_container.get_visual_settings()
		if visual != null:
			highlight_settings = visual.get_highlight()
	if _targeting_state != null:
		if not _targeting_state.target_changed_3d.is_connected(_on_target_changed_3d):
			_targeting_state.target_changed_3d.connect(_on_target_changed_3d)
	if _mode_state != null:
		if not _mode_state.mode_changed.is_connected(_on_mode_changed):
			_mode_state.mode_changed.connect(_on_mode_changed)
	# A new binding can carry different colors and a different overlay strength:
	# drop what the old one painted and the materials built from it, so the
	# refresh below rebuilds with the new values instead of reusing cached tints.
	_clear_mesh_highlight()
	_highlighted_root = null
	_applied_box_roots = []
	_applied_refused_box_roots = []
	_overlay_materials.clear()
	_tinted_materials.clear()
	_refresh()


func _exit_tree() -> void:
	_disconnect_state_signals()
	_clear_mesh_highlight()
	_highlighted_root = null


func _disconnect_state_signals() -> void:
	if _targeting_state != null and _targeting_state.target_changed_3d.is_connected(_on_target_changed_3d):
		_targeting_state.target_changed_3d.disconnect(_on_target_changed_3d)
	if _mode_state != null and _mode_state.mode_changed.is_connected(_on_mode_changed):
		_mode_state.mode_changed.disconnect(_on_mode_changed)


func _on_target_changed_3d(_new: Node3D, _old: Node3D) -> void:
	_refresh()


func _on_mode_changed(_mode: PlacementEnums.Mode) -> void:
	_refresh()


func _process(_delta: float) -> void:
	_refresh()


## Highlight bounds in world space: the live mesh bounds in MESH mode,
## the merged drawn wire boxes in BOX mode. Empty (zero size) when hidden.
func current_box() -> AABB:
	if not visible:
		return AABB()
	if display_mode == DisplayMode.MESH:
		var target := _highlight_subject()
		if target == null or not is_instance_valid(target):
			return AABB()
		return PlacementObjectUtils.world_mesh_bounds(target)
	if not _has_box:
		return AABB()
	return _drawn_box


## Node the hover highlight currently frames (the carried ghost, else the
## targeting state's 3D target), or null when nothing is highlighted.
## Read-only diagnostic for failure evidence: lets a trace name the
## highlighted root instead of re-deriving it from the hover cell.
func get_highlight_subject() -> Node3D:
	return _highlight_subject()


## Pushes the live demolish-box victims to tint alongside the hover
## target. Pass an empty array when the box ends or cancels. Roots are
## pruned to the live set and re-applied only when the set changes, so
## per-frame calls while the marquee sits still cost one comparison.
func set_box_roots(p_roots: Array[Node3D]) -> void:
	var pruned: Array[Node3D] = []
	for root_3d in p_roots:
		if root_3d != null and is_instance_valid(root_3d) and not pruned.has(root_3d):
			pruned.append(root_3d)
	if pruned == _box_roots:
		return
	_box_roots = pruned
	if is_node_ready():
		_refresh()


## Roots the live demolish box would delete, kept in sync by
## [method set_box_roots]. Read-only copy: the box's own pushes own the list,
## so a caller cannot mutate the highlight by holding this array.
func get_box_roots() -> Array[Node3D]:
	return _box_roots.duplicate()


## Boxed objects the release would refuse. Pushed by the same caller as
## [method set_box_roots] and kept disjoint from it: the box lists an object
## in exactly one of the two by demolishability.
func set_refused_box_roots(p_roots: Array[Node3D]) -> void:
	var pruned: Array[Node3D] = []
	for root_3d in p_roots:
		if root_3d != null and is_instance_valid(root_3d) and not pruned.has(root_3d):
			pruned.append(root_3d)
	if pruned == _refused_box_roots:
		return
	_refused_box_roots = pruned
	if is_node_ready():
		_refresh()


## Roots the live demolish box would refuse. Read-only copy, same contract as
## [method get_box_roots].
func get_refused_box_roots() -> Array[Node3D]:
	return _refused_box_roots.duplicate()


## Root the highlight mesh currently frames (the applied hover target), or
## null when the highlight is hidden or cleared. Unlike the subject, this is
## the node the highlight actually drew around, so a trace can name the
## highlighted root without re-deriving it from the hover cell.
func get_highlighted_root() -> Node3D:
	return _highlighted_root


func _refresh() -> void:
	var target := _highlight_subject()
	var mode: int = PlacementEnums.Mode.OFF
	if _mode_state != null:
		mode = _mode_state.current
	_prune_box_roots(mode)
	# Placement feedback is the green quad + ghost; the hovered placed-object
	# highlight is for INFO/MOVE/DEMOLISH only. Keeping it visible during
	# placement produced extra translucent boxes that read as previews.
	if mode == PlacementEnums.Mode.OFF \
		or PlacementEnums.is_placement_mode(mode) \
		or ((target == null or not is_instance_valid(target))
			and _box_roots.is_empty() and _refused_box_roots.is_empty()):
		_clear_mesh_highlight()
		_highlighted_root = null
		_applied_box_roots = []
		_applied_refused_box_roots = []
		visible = false
		set_process(false)
		_has_box = false
		return
	var valid := true
	if mode == PlacementEnums.Mode.MOVE and _is_carrying():
		valid = _move_carry_valid()
	elif mode == PlacementEnums.Mode.DEMOLISH and target != null and is_instance_valid(target):
		# A hovered object the click would refuse must not wear the same red
		# as one it would delete.
		valid = _is_demolishable(target)
	visible = true
	set_process(true)
	if display_mode == DisplayMode.MESH:
		if _mesh_instance != null:
			_mesh_instance.visible = false
		_has_box = false
		if _highlighted_root != target \
			or _box_roots != _applied_box_roots \
			or _refused_box_roots != _applied_refused_box_roots:
			_clear_mesh_highlight()
			_highlighted_root = target
			_applied_box_roots = _box_roots.duplicate()
			_applied_refused_box_roots = _refused_box_roots.duplicate()
			for victim in _applied_box_roots:
				if victim != target:
					_apply_mesh_highlight(victim, PlacementEnums.Mode.DEMOLISH, true)
			for refused in _applied_refused_box_roots:
				if refused != target:
					_apply_mesh_highlight(refused, PlacementEnums.Mode.DEMOLISH, false)
		if target != null and is_instance_valid(target):
			_apply_mesh_highlight(target, mode, valid)
		if _highlighted.is_empty() and _highlighted_surfaces.is_empty():
			visible = false
			set_process(false)
		return
	if _highlighted_root != null or not _applied_box_roots.is_empty() \
		or not _applied_refused_box_roots.is_empty():
		_clear_mesh_highlight()
		_highlighted_root = null
		_applied_box_roots = []
		_applied_refused_box_roots = []
	_refresh_boxes(target, mode, valid)


## Drops freed victims and any victims outside demolish mode (the box
## only exists there; this is the fail-closed backstop if a push goes
## stale across a mode change).
func _prune_box_roots(p_mode: int) -> void:
	if p_mode != PlacementEnums.Mode.DEMOLISH:
		_box_roots = []
		_refused_box_roots = []
		return
	_box_roots = _box_roots.filter(
		func(root_3d: Node3D) -> bool: return root_3d != null and is_instance_valid(root_3d))
	_refused_box_roots = _refused_box_roots.filter(
		func(root_3d: Node3D) -> bool: return root_3d != null and is_instance_valid(root_3d))


## Highlight subject: the carried ghost during a move carry (hover keeps
## retargeting behind it), else the hovered target.
func _highlight_subject() -> Node3D:
	var ghost := _carried_ghost()
	if ghost != null:
		return ghost
	if _targeting_state != null:
		return _targeting_state.target_3d
	return null


func _is_carrying() -> bool:
	return _carried_ghost() != null


func _carried_ghost() -> Node3D:
	if _manipulation_state == null or _manipulation_state.data == null:
		return null
	var data := _manipulation_state.data
	if data.action != PlacementEnums.Action.MOVE:
		return null
	if data.target == null:
		return null
	var ghost := data.target.root as Node3D
	if ghost == null or not is_instance_valid(ghost):
		return null
	return ghost


## Live drop validity for the carry; permissive when unevaluable.
func _move_carry_valid() -> bool:
	var host := _find_host()
	if host == null:
		return true
	return host.move_drop_preview_valid()


## BOX mode: wire boxes around the hover target and every box victim,
## drawn as one line mesh. Box victims share the hover color: they are
## always demolish candidates in demolish mode.
func _refresh_boxes(p_target: Node3D, p_mode: int, p_valid: bool) -> void:
	if _mesh_instance != null:
		_mesh_instance.visible = true
	var boxes: Array[AABB] = []
	if p_target != null and is_instance_valid(p_target):
		var hover_box := _target_box(p_target)
		if hover_box.size.length() > 0.00001:
			boxes.append(hover_box)
	for victim in _box_roots:
		if victim == p_target:
			continue
		var victim_box := _target_box(victim)
		if victim_box.size.length() > 0.00001:
			boxes.append(victim_box)
	if boxes.is_empty():
		visible = false
		set_process(false)
		_has_box = false
		_drawn_boxes = []
		_drawn_box = AABB()
		return
	_material.albedo_color = _color_for_mode(p_mode, p_valid)
	if not _has_box or not _boxes_equal_approx(_drawn_boxes, boxes):
		_drawn_boxes = boxes
		_drawn_box = boxes[0]
		for extra in boxes.slice(1):
			_drawn_box = _drawn_box.merge(extra)
		_has_box = true
		_rebuild_meshes(boxes)


func _boxes_equal_approx(p_a: Array[AABB], p_b: Array[AABB]) -> bool:
	if p_a.size() != p_b.size():
		return false
	for i in range(p_a.size()):
		if not p_a[i].is_equal_approx(p_b[i]):
			return false
	return true


## MESH mode: tint every mesh under the target. Instances already tinted
## keep their saved priors and just take the new mode color. Instances with
## alpha-cutout surfaces take per-surface emission clones (no overlay, so
## no tinted quads); all other instances keep the legacy overlay.
func _apply_mesh_highlight(p_target: Node3D, p_mode: int, p_valid: bool) -> void:
	var tint := _color_for_mode(p_mode, p_valid)
	var overlay := _overlay_for(tint)
	for child in p_target.find_children("", "MeshInstance3D", true, false):
		var inst := child as MeshInstance3D
		if inst == null or not is_instance_valid(inst):
			continue
		if _tint_cutout_surfaces(inst, tint):
			continue
		if not _highlighted.has(inst):
			_highlighted[inst] = inst.material_overlay
		inst.material_overlay = overlay


## Per-surface tint for alpha-cutout surfaces under one instance. Returns
## true when at least one surface took a clone; the caller then skips the
## instance overlay, which would tint transparent texels as quads.
func _tint_cutout_surfaces(p_inst: MeshInstance3D, p_tint: Color) -> bool:
	var mesh := p_inst.mesh
	if mesh == null:
		return false
	var game_override := p_inst.material_override
	var tinted_any := false
	for i in mesh.get_surface_count():
		var base: Material = p_inst.get_surface_override_material(i)
		if base == null:
			base = game_override
		if base == null:
			base = mesh.surface_get_material(i)
		if not _is_cutout_standard(base):
			continue
		if not _highlighted_surfaces.has(p_inst):
			_highlighted_surfaces[p_inst] = {}
		var priors: Dictionary = _highlighted_surfaces[p_inst]
		if not priors.has(i):
			priors[i] = p_inst.get_surface_override_material(i)
		p_inst.set_surface_override_material(i, _tinted_clone(base, p_tint))
		tinted_any = true
	return tinted_any


## Cutout detection: scissor/hash StandardMaterial3D, whose transparent
## texels a uniform overlay would tint as quads. Opaque, blended, custom
## shader, and unmapped surfaces keep the legacy overlay.
func _is_cutout_standard(p_material: Material) -> bool:
	if not (p_material is StandardMaterial3D):
		return false
	var mode := (p_material as StandardMaterial3D).transparency
	return mode == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR \
		or mode == BaseMaterial3D.TRANSPARENCY_ALPHA_HASH


## Emission clone of a cutout base: duplicates the authored material (so
## texture, scissor cutoff, and cull mode survive) and adds the mode color
## as emission. Cached per base material and tint color.
func _tinted_clone(p_base: StandardMaterial3D, p_tint: Color) -> StandardMaterial3D:
	var cache_key := [p_base, p_tint]
	if not _tinted_materials.has(cache_key):
		var clone := p_base.duplicate() as StandardMaterial3D
		clone.emission_enabled = true
		clone.emission = Color(p_tint.r, p_tint.g, p_tint.b)
		clone.emission_energy_multiplier = EMISSION_ENERGY
		_tinted_materials[cache_key] = clone
	return _tinted_materials[cache_key] as StandardMaterial3D


func _clear_mesh_highlight() -> void:
	for key: Variant in _highlighted.keys():
		if is_instance_valid(key) and key is MeshInstance3D:
			(key as MeshInstance3D).material_overlay = _highlighted[key] as Material
	_highlighted.clear()
	for inst: Variant in _highlighted_surfaces.keys():
		if is_instance_valid(inst) and inst is MeshInstance3D:
			var mesh := (inst as MeshInstance3D).mesh
			var priors: Dictionary = _highlighted_surfaces[inst]
			for i: Variant in priors.keys():
				if mesh != null and int(i) < mesh.get_surface_count():
					(inst as MeshInstance3D).set_surface_override_material(
						int(i), priors[i] as Material)
	_highlighted_surfaces.clear()


func _overlay_for(p_tint: Color) -> StandardMaterial3D:
	if not _overlay_materials.has(p_tint):
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# Strength comes from the session's HighlightSettings, and the color's
		# own alpha multiplies into it so one mode can be faded on its own.
		mat.albedo_color = Color(p_tint.r, p_tint.g, p_tint.b, p_tint.a * _overlay_alpha())
		_overlay_materials[p_tint] = mat
	return _overlay_materials[p_tint]


func _overlay_alpha() -> float:
	if highlight_settings != null:
		return highlight_settings.overlay_alpha
	return OVERLAY_ALPHA


func _target_box(p_target: Node3D) -> AABB:
	var record := _record_for(p_target)
	var evidence: Variant = record.occupancy_evidence if record != null else null
	return PlacementWorldRegistry.pick_box_3d(evidence, p_target)


func _record_for(p_target: Node3D) -> PlacementWorldRecord:
	var host := _find_host()
	if host == null:
		return null
	var registry := host.get_placement_world_registry_3d()
	if registry == null:
		return null
	return registry.get_record_for_root(p_target)


func _color_for_mode(p_mode: int, p_valid: bool = true) -> Color:
	match p_mode:
		PlacementEnums.Mode.MOVE:
			if _is_carrying():
				return _move_valid_color() if p_valid else _move_invalid_color()
			return COLOR_MOVE
		PlacementEnums.Mode.DEMOLISH:
			return _demolish_valid_color() if p_valid else _demolish_invalid_color()
		PlacementEnums.Mode.INFO:
			return COLOR_INFO
		_:
			return COLOR_BUILD


## Demolish validity of a hovered object. An object with no Manipulatable is
## not refused over the missing component: it never becomes a box entry, and
## the hover tint it has always had stays. Only an explicit settings refusal
## reads as refused.
func _is_demolishable(p_target: Node3D) -> bool:
	var manipulatable := PlacementSearchUtils.find_first(p_target, Manipulatable) as Manipulatable
	if manipulatable == null:
		return true
	return manipulatable.is_demolishable()


func _demolish_valid_color() -> Color:
	if highlight_settings != null:
		return highlight_settings.demolish_valid_color
	return COLOR_DEMOLISH_VALID


func _demolish_invalid_color() -> Color:
	if highlight_settings != null:
		return highlight_settings.demolish_invalid_color
	return COLOR_DEMOLISH_INVALID


func _move_valid_color() -> Color:
	if highlight_settings != null:
		return highlight_settings.move_valid_color
	return COLOR_MOVE_VALID


func _move_invalid_color() -> Color:
	if highlight_settings != null:
		return highlight_settings.move_invalid_color
	return COLOR_MOVE_INVALID


func _rebuild_meshes(p_boxes: Array[AABB]) -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for p_box in p_boxes:
		_append_box_lines(mesh, p_box)
	mesh.surface_end()
	_mesh_instance.mesh = mesh


func _append_box_lines(p_mesh: ImmediateMesh, p_box: AABB) -> void:
	var min := p_box.position
	var max := p_box.position + p_box.size
	var corners: Array[Vector3] = [
		Vector3(min.x, min.y, min.z),
		Vector3(max.x, min.y, min.z),
		Vector3(max.x, min.y, max.z),
		Vector3(min.x, min.y, max.z),
		Vector3(min.x, max.y, min.z),
		Vector3(max.x, max.y, min.z),
		Vector3(max.x, max.y, max.z),
		Vector3(min.x, max.y, max.z),
	]
	var edges: Array[Vector2i] = [
		Vector2i(0, 1), Vector2i(1, 2), Vector2i(2, 3), Vector2i(3, 0),
		Vector2i(4, 5), Vector2i(5, 6), Vector2i(6, 7), Vector2i(7, 4),
		Vector2i(0, 4), Vector2i(1, 5), Vector2i(2, 6), Vector2i(3, 7),
	]
	for edge in edges:
		p_mesh.surface_add_vertex(corners[edge.x])
		p_mesh.surface_add_vertex(corners[edge.y])


func _find_host() -> GridPlacementHost:
	var node: Node = self
	while node != null:
		node = node.get_parent()
		if node is GridPlacementHost:
			return node
		if node != null:
			var found := node.find_child("GridPlacementHost", false, false)
			if found is GridPlacementHost:
				return found
	return null
