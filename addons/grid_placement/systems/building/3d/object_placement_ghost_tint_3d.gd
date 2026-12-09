## Session-cached ghost tint for the 3D placement preview.
##
## Owns the per-(base, color, validity) tint materials and the per-ghost
## base-material snapshots, so cursor movement reuses materials instead of
## churning them. Presentation only: it copies the authoritative ghost
## transform and validity passed per call, never computes them. The owning
## service holds one instance for the session; cached materials
## deliberately outlive individual ghosts (a ghost is released with
## `queue_free()` while the next entry is already being tinted, so
## per-ghost materials would let the renderer query a released override).
class_name ObjectPlacementGhostTint3D
extends RefCounted

const GHOST_ALPHA_SCALE: float = 0.75
const GHOST_DETAIL_TINT: float = 0.65

var _tint_materials: Dictionary = {}
var _base_materials: Dictionary[MeshInstance3D, Array] = {}
var _invalid_overlay_mat: StandardMaterial3D
var _tinted_ghost: Node3D
var _tinted_color: Color = Color(0, 0, 0, -1)
var _tinted_valid: bool = false
var _tinted_pattern: Texture2D
var _tinted_profile: PlacementPresentationProfile3D


## Tints [param p_ghost] toward [param p_color] for [param p_valid].
## No-ops when the ghost, color, validity, pattern, and profile all match
## the last call. Null ghost hides the ring and returns.
func tint(
	p_ghost: Node3D,
	p_color: Color,
	p_valid: bool,
	p_settings: ObjectPlacementSettings3D,
	p_objects_parent: Node3D,
	p_contact_ring: PlacementContactRing3D,
) -> void:
	if p_ghost == null:
		return
	var profile: PlacementPresentationProfile3D = p_settings.presentation_profile \
		if p_settings != null else null
	if profile != null and profile.enable_contact_ring:
		p_contact_ring.update(p_objects_parent, profile, p_ghost, p_valid)
	else:
		p_contact_ring.hide()
	var pattern: Texture2D = p_settings.get_blocked_pattern_texture()
	if is_instance_valid(_tinted_ghost) and _tinted_ghost == p_ghost and _tinted_color == p_color \
			and _tinted_valid == p_valid and _tinted_pattern == pattern \
			and _tinted_profile == p_settings.presentation_profile:
		return
	_tint_surfaces(p_ghost, p_color, p_valid, p_settings, profile)
	_tinted_ghost = p_ghost
	_tinted_color = p_color
	_tinted_valid = p_valid
	_tinted_pattern = pattern
	_tinted_profile = p_settings.presentation_profile


## Drops the per-mesh base-material snapshots. Called when the ghost is
## freed so dead mesh keys never accumulate; the session material cache
## is intentionally kept (re-selecting an entry reuses its materials).
func untrack_ghost() -> void:
	_base_materials.clear()


## Detail-preserving ghost tint. Each surface keeps its own material
## response (albedo textures, timber/plaster variation, emission, cull):
## the base is duplicated once per ghost and blended toward the validity
## color instead of replaced by it, so the preview still reads as the
## piece being placed (a wall, not a green blob) while carrying the
## valid/blocked color. Surfaces without a StandardMaterial3D base keep
## the legacy flat tint. Duplicates hang off the ghost instance and free
## with it (RefCounted, no manual lifecycle).
func _tint_surfaces(
	p_root: Node,
	p_color: Color,
	p_valid: bool,
	p_settings: ObjectPlacementSettings3D,
	p_profile: PlacementPresentationProfile3D,
) -> void:
	if p_root is MeshInstance3D:
		_tint_mesh(p_root as MeshInstance3D, p_color, p_valid, p_settings, p_profile)
	for child: Node in p_root.get_children():
		_tint_surfaces(child, p_color, p_valid, p_settings, p_profile)


func _tint_mesh(
	p_mesh: MeshInstance3D,
	p_color: Color,
	p_valid: bool,
	p_settings: ObjectPlacementSettings3D,
	p_profile: PlacementPresentationProfile3D,
) -> void:
	var mesh_res: Mesh = p_mesh.mesh
	if mesh_res == null:
		return
	# The ghost is transient proof feedback, not a surface: it routinely
	# overlaps committed geometry (mirrored roof halves share the ridge
	# band, gable slabs meet their walls). Full tint alpha turns those
	# honest overlaps into hard clip bands; three-quarter alpha keeps the
	# valid/blocked read while the overlaps blend softly.
	var alpha_scale: float = GHOST_ALPHA_SCALE
	if p_profile != null:
		alpha_scale *= p_profile.ghost_alpha_scale
	var ghost_alpha: float = p_color.a * alpha_scale
	# Retint from authored materials, never from the previous preview state:
	# otherwise repeated blocked/valid transitions accumulate tint and stripes.
	if not _base_materials.has(p_mesh):
		var bases: Array[Material] = []
		for surface: int in range(mesh_res.get_surface_count()):
			bases.append(p_mesh.get_active_material(surface))
		_base_materials[p_mesh] = bases
	var invalid: bool = not p_valid and p_settings.get_blocked_pattern_texture() != null
	for surface: int in range(mesh_res.get_surface_count()):
		var std_base := _base_materials[p_mesh][surface] as StandardMaterial3D
		var tinted := _cached_tint_material(
			"%d|%s|%s|%s|%s" % [
				std_base.get_instance_id() if std_base != null else 0,
				p_color, str(invalid), str(std_base.albedo_color) if std_base != null else "flat",
				_presentation_key(p_profile, p_valid)],
			std_base, p_color, ghost_alpha, p_profile, p_valid)
		# Blocked ghost keeps its detail (albedo textures, variation) and
		# carries validity on a second channel: a shared hazard-stripe
		# overlay pass, so blocked never reads as red tint alone.
		if invalid:
			tinted.next_pass = _invalid_ghost_overlay(p_settings, p_profile)
		p_mesh.set_surface_override_material(surface, tinted)


## Presentation parameters that change a tinted material beyond (base, color,
## validity). Distinct profiles must not share cached materials.
func _presentation_key(p_profile: PlacementPresentationProfile3D, p_valid: bool) -> String:
	if p_profile == null:
		return "none"
	var emission: Color = p_profile.ghost_valid_emission if p_valid else p_profile.ghost_blocked_emission
	return "%d|%s|%s|%s|%s|%s|%s" % [
		p_profile.get_instance_id(), p_profile.ghost_detail_tint, p_profile.ghost_alpha_scale,
		emission, p_profile.ghost_rim_strength, p_profile.ghost_rim_tint, p_profile.ghost_no_depth_test]


## Returns the session-cached tint material for [param p_key].
##
## [param p_base] is the authored material the ghost surface carries; the
## cache duplicates it once per (base, color, validity) so a tinted ghost
## keeps its own albedo textures and timber/plaster variation. A null base
## falls back to the legacy flat tint.
##
## These materials deliberately outlive individual ghosts. They used to be
## created per tint transition and died with their ghost; because the
## outgoing ghost is released with `queue_free()` while the incoming entry is
## already being tinted in the same frame, the renderer could still query a
## surface override after its material had been released, logging
## `Parameter "material" is null.` for four material entry points on one
## instance. One long-lived owner per key keeps every published override
## resolvable for the session.
func _cached_tint_material(
	p_key: String,
	p_base: StandardMaterial3D,
	p_color: Color,
	p_alpha: float,
	p_profile: PlacementPresentationProfile3D,
	p_valid: bool
) -> StandardMaterial3D:
	var cached := _tint_materials.get(p_key) as StandardMaterial3D
	if cached != null:
		return cached

	var blend: float = p_profile.ghost_detail_tint if p_profile != null else GHOST_DETAIL_TINT
	var material: StandardMaterial3D
	if p_base == null:
		material = StandardMaterial3D.new()
		var flat_tint := p_color
		flat_tint.a = p_alpha
		material.albedo_color = flat_tint
	else:
		material = p_base.duplicate() as StandardMaterial3D
		var blended_rgb: Color = p_base.albedo_color.lerp(p_color, blend)
		blended_rgb.a = p_alpha
		material.albedo_color = blended_rgb
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Default (null profile or ghost_no_depth_test = true) draws through
	# foreground geometry so fixed iso rays don't hide the ghost behind boxes.
	# Freelook 3D profiles can set ghost_no_depth_test = false so previews
	# tuck cleanly behind roofs and walls in front of them.
	material.no_depth_test = p_profile.ghost_no_depth_test if p_profile != null else true
	material.render_priority = 1
	if p_profile != null:
		var emission: Color = p_profile.ghost_valid_emission if p_valid else p_profile.ghost_blocked_emission
		if emission.a > 0.0:
			material.emission_enabled = true
			material.emission = emission
			material.emission_energy_multiplier = emission.a
		if p_profile.ghost_rim_strength > 0.0:
			material.rim_enabled = true
			material.rim = p_profile.ghost_rim_strength
			material.rim_tint = p_profile.ghost_rim_tint
	_tint_materials[p_key] = material
	return material


## Reused by blocked surfaces; the caller only retints when state/style changes.
func _invalid_ghost_overlay(
	p_settings: ObjectPlacementSettings3D,
	p_profile: PlacementPresentationProfile3D = null
) -> StandardMaterial3D:
	if _invalid_overlay_mat == null:
		_invalid_overlay_mat = p_settings.create_blocked_overlay()
	_invalid_overlay_mat.albedo_texture = p_settings.get_blocked_pattern_texture()
	_invalid_overlay_mat.albedo_color = p_settings.invalid_color
	_invalid_overlay_mat.albedo_color.a *= 0.65
	_invalid_overlay_mat.no_depth_test = p_profile.ghost_no_depth_test if p_profile != null else true
	_invalid_overlay_mat.render_priority = 1
	return _invalid_overlay_mat
