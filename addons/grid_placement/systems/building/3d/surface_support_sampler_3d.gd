@tool
class_name SurfaceSupportSampler3D
extends RefCounted
## Physics-backed 3D support sampler.
##
## Casts deterministic downward rays across a GRID footprint. The returned
## evidence is consumed by [SurfaceSupportEvaluator3D]; this class owns no
## placement policy.


## Four quadrant samples per footprint cell.
const SAMPLES_PER_CELL: int = 2
## Start far enough above ordinary terrain relief to avoid originating below it.
const RAY_ORIGIN_ABOVE: float = 10.0
## Maximum supported vertical search distance.
const RAY_LENGTH: float = 100.0

const ROLE_GRID: StringName = &"grid"
const ROLE_CENTER: StringName = &"center"


## One downward support ray: where it landed (or the intended X/Z on a
## miss), the surface normal (zero on a miss), and its role: a footprint
## coverage sample or the explicit footprint-center probe.
class Sample:
	extends RefCounted
	var supported: bool
	var position: Vector3
	var normal: Vector3
	var role: StringName
	var surface_name: StringName

	func _init(
		p_position: Vector3,
		p_supported: bool = true,
		p_normal: Vector3 = Vector3.UP,
		p_role: StringName = ROLE_GRID,
		p_surface_name: StringName = &"",
	) -> void:
		position = p_position
		supported = p_supported
		normal = p_normal
		role = p_role
		surface_name = p_surface_name


## Returns one [Sample] per coverage ray plus a final center probe.
## Unsupported samples still preserve their intended world X/Z position so
## edge-distribution checks reason about the requested footprint, not only hits.
static func sample_footprint(
	p_footprint_cells: Array[Vector3i],
	p_grid: GridMap,
	p_world: World3D,
	p_settings: ObjectPlacementSettings3D,
	p_collision_mask: int = 0xFFFFFFFF,
) -> Array[Sample]:
	var samples: Array[Sample] = []
	if p_grid == null or p_world == null or p_settings == null \
		or p_footprint_cells.is_empty():
		return samples

	var space_state := p_world.get_direct_space_state()
	if space_state == null:
		return samples

	var highest_reference_y := -INF
	var center_sum := Vector3.ZERO
	for cell: Vector3i in p_footprint_cells:
		var cell_center := p_grid.to_global(p_grid.map_to_local(cell))
		center_sum += cell_center
		highest_reference_y = maxf(highest_reference_y, cell_center.y)
		var grid_surface := ObjectPlacementGeometry3D.resolve_surface_height(
			cell, p_grid, p_settings)
		if grid_surface != ObjectPlacementGeometry3D.NO_GROUND:
			highest_reference_y = maxf(highest_reference_y, grid_surface)
	if highest_reference_y == -INF:
		highest_reference_y = p_grid.global_position.y

	var origin_y := highest_reference_y + RAY_ORIGIN_ABOVE
	var step := p_grid.cell_size / float(SAMPLES_PER_CELL)
	var start_offset := -p_grid.cell_size * 0.5 + step * 0.5
	var grid_basis := p_grid.global_transform.basis

	for cell: Vector3i in p_footprint_cells:
		var cell_center := p_grid.to_global(p_grid.map_to_local(cell))
		for ix: int in range(SAMPLES_PER_CELL):
			for iz: int in range(SAMPLES_PER_CELL):
				var local_offset := Vector3(
					start_offset.x + float(ix) * step.x,
					0.0,
					start_offset.z + float(iz) * step.z,
				)
				var world_offset := grid_basis * local_offset
				var sample_xz := Vector3(
					cell_center.x + world_offset.x,
					0.0,
					cell_center.z + world_offset.z,
				)
				samples.append(_cast_sample(
					space_state, sample_xz, origin_y, p_collision_mask, ROLE_GRID))

	# Explicit footprint-center evidence fixes the old centroid shortcut: when a
	# piece requires center support, this exact intended point must hit.
	var footprint_center := center_sum / float(p_footprint_cells.size())
	samples.append(_cast_sample(
		space_state,
		Vector3(footprint_center.x, 0.0, footprint_center.z),
		origin_y,
		p_collision_mask,
		ROLE_CENTER,
	))
	return samples


static func _cast_sample(
	p_space_state: PhysicsDirectSpaceState3D,
	p_world_xz: Vector3,
	p_origin_y: float,
	p_collision_mask: int,
	p_role: StringName,
) -> Sample:
	var origin := Vector3(p_world_xz.x, p_origin_y, p_world_xz.z)
	var target := Vector3(p_world_xz.x, p_origin_y - RAY_LENGTH, p_world_xz.z)
	var query := PhysicsRayQueryParameters3D.create(origin, target, p_collision_mask)
	query.collide_with_bodies = true
	query.collide_with_areas = false
	var hit := p_space_state.intersect_ray(query)
	if hit.is_empty():
		return Sample.new(Vector3(p_world_xz.x, 0.0, p_world_xz.z), false, Vector3.ZERO, p_role)
	var collider := hit.get("collider") as Node
	return Sample.new(hit["position"], true, hit["normal"], p_role,
		StringName(collider.name) if collider != null else &"")
