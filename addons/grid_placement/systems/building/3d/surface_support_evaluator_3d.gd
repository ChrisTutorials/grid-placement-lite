@tool
class_name SurfaceSupportEvaluator3D
extends RefCounted
## Pure support-policy evaluator for physics-backed 3D placement samples.
##
## The sampler owns ray queries. This evaluator owns only the decision and
## typed evidence so preview, indicators, commit, diagnostics, and restore can
## share one policy without duplicating support rules in the placement service.


class Result:
	extends RefCounted

	## Coverage sample count excludes the extra center probe.
	var sample_count: int = 0
	var valid: bool = false
	var supported_sample_count: int = 0
	var unsupported_sample_count: int = 0
	var support_ratio: float = 0.0
	var max_slope_degrees: float = 0.0
	var max_height_delta: float = 0.0
	var max_planarity_error: float = 0.0
	var average_support_normal: Vector3 = Vector3.UP
	var support_anchor_y: float = 0.0
	var support_surface_name: StringName = &""
	var has_support_anchor: bool = false
	var center_sample_present: bool = false
	var center_supported: bool = false
	var max_unsupported_edge_ratio: float = 0.0
	var effective_min_support_ratio: float = 1.0
	var effective_world_up_clearance: float = 0.6
	var effective_planarity_error: float = 0.15
	var effective_max_unsupported_edge_ratio: float = 1.0
	var effective_require_center_support: bool = false
	var rejection_reason: StringName = &""


## Evaluates the samples [method SurfaceSupportSampler3D.sample_footprint]
## produced against [param p_settings] and the entry's overrides.
static func evaluate(
	p_samples: Array[SurfaceSupportSampler3D.Sample],
	p_settings: ObjectPlacementSettings3D,
	p_entry: ScenePlacementEntry = null,
) -> Result:
	var result := Result.new()
	if p_settings == null or p_samples.is_empty():
		result.rejection_reason = &"missing_support_samples"
		return result

	result.effective_min_support_ratio = p_settings.min_support_ratio
	result.effective_world_up_clearance = p_settings.world_up_clearance
	result.effective_planarity_error = p_settings.max_support_planarity_error
	result.effective_max_unsupported_edge_ratio = p_settings.max_unsupported_edge_ratio
	result.effective_require_center_support = p_settings.require_center_support
	if p_entry != null:
		if p_entry.custom_min_support_ratio >= 0.0:
			result.effective_min_support_ratio = p_entry.custom_min_support_ratio
		if p_entry.custom_world_up_clearance >= 0.0:
			result.effective_world_up_clearance = p_entry.custom_world_up_clearance
		if p_entry.custom_max_support_planarity_error >= 0.0:
			result.effective_planarity_error = p_entry.custom_max_support_planarity_error
		if p_entry.custom_max_unsupported_edge_ratio >= 0.0:
			result.effective_max_unsupported_edge_ratio = p_entry.custom_max_unsupported_edge_ratio
		if p_entry.custom_require_center_support >= 0:
			result.effective_require_center_support = p_entry.custom_require_center_support == 1

	var min_height: float = INF
	var max_height: float = -INF
	var normal_sum := Vector3.ZERO
	var heights: Array[float] = []
	var supported_positions: Array[Vector3] = []
	var supported_samples: Array[SurfaceSupportSampler3D.Sample] = []
	var grid_samples: Array[SurfaceSupportSampler3D.Sample] = []
	var grid_supported_count: int = 0

	for sample: SurfaceSupportSampler3D.Sample in p_samples:
		var is_grid := sample.role == SurfaceSupportSampler3D.ROLE_GRID
		var is_center := sample.role == SurfaceSupportSampler3D.ROLE_CENTER
		if is_grid:
			grid_samples.append(sample)
		elif is_center:
			result.center_sample_present = true

		var position := sample.position
		if not sample.supported or sample.normal.is_zero_approx():
			if is_grid:
				result.unsupported_sample_count += 1
			continue

		var normal := sample.normal.normalized()
		if is_grid:
			grid_supported_count += 1
			result.supported_sample_count += 1
		elif is_center:
			result.center_supported = true
		min_height = minf(min_height, position.y)
		max_height = maxf(max_height, position.y)
		normal_sum += normal
		heights.append(position.y)
		supported_positions.append(position)
		supported_samples.append(sample)
		var dot_up := clampf(normal.dot(Vector3.UP), -1.0, 1.0)
		result.max_slope_degrees = maxf(
			result.max_slope_degrees,
			rad_to_deg(acos(dot_up)),
		)

	result.sample_count = grid_samples.size()
	if result.sample_count > 0:
		result.support_ratio = float(grid_supported_count) / float(result.sample_count)
	if not supported_positions.is_empty():
		result.max_height_delta = max_height - min_height
		if not normal_sum.is_zero_approx():
			result.average_support_normal = normal_sum.normalized()
		heights.sort()
		result.support_anchor_y = heights[heights.size() / 2]
		result.has_support_anchor = true
		var closest_anchor_delta := INF
		for sample: SurfaceSupportSampler3D.Sample in supported_samples:
			var delta := absf(sample.position.y - result.support_anchor_y)
			if delta < closest_anchor_delta:
				closest_anchor_delta = delta
				result.support_surface_name = sample.surface_name

		var centroid := Vector3.ZERO
		for position: Vector3 in supported_positions:
			centroid += position
		centroid /= float(supported_positions.size())
		for position: Vector3 in supported_positions:
			result.max_planarity_error = maxf(
				result.max_planarity_error,
				absf((position - centroid).dot(result.average_support_normal)),
			)

	result.max_unsupported_edge_ratio = _max_edge_unsupported_ratio(grid_samples)

	if result.sample_count == 0 or grid_supported_count == 0 \
		or result.support_ratio + 0.000001 < result.effective_min_support_ratio:
		result.rejection_reason = &"insufficient_support"
		return result
	if result.effective_require_center_support \
		and (not result.center_sample_present or not result.center_supported):
		result.rejection_reason = &"center_unsupported"
		return result
	if result.max_unsupported_edge_ratio - 0.0001 \
		> result.effective_max_unsupported_edge_ratio:
		result.rejection_reason = &"edge_support_exceeded"
		return result
	if result.max_slope_degrees > p_settings.max_ground_slope_degrees + 0.0001:
		result.rejection_reason = &"ground_slope_exceeded"
		return result
	if result.max_planarity_error > result.effective_planarity_error + 0.0001:
		result.rejection_reason = &"planarity_exceeded"
		return result
	if result.max_height_delta > result.effective_world_up_clearance + 0.0001:
		result.rejection_reason = &"support_height_delta_exceeded"
		return result

	result.valid = true
	return result


static func _max_edge_unsupported_ratio(p_samples: Array[SurfaceSupportSampler3D.Sample]) -> float:
	if p_samples.is_empty():
		return 0.0
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for sample: SurfaceSupportSampler3D.Sample in p_samples:
		min_x = minf(min_x, sample.position.x)
		max_x = maxf(max_x, sample.position.x)
		min_z = minf(min_z, sample.position.z)
		max_z = maxf(max_z, sample.position.z)

	# Per footprint edge (min x, max x, min z, max z): x = samples on it,
	# y = unsupported samples on it.
	var edge_counts: Array[Vector2i] = [Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO, Vector2i.ZERO]
	const EPS := 0.01
	for sample: SurfaceSupportSampler3D.Sample in p_samples:
		var on_edge: Array[bool] = [
			absf(sample.position.x - min_x) < EPS,
			absf(sample.position.x - max_x) < EPS,
			absf(sample.position.z - min_z) < EPS,
			absf(sample.position.z - max_z) < EPS,
		]
		for edge: int in range(edge_counts.size()):
			if on_edge[edge]:
				edge_counts[edge] += Vector2i(1, 0 if sample.supported else 1)

	var maximum := 0.0
	for counts: Vector2i in edge_counts:
		if counts.x > 0:
			maximum = maxf(maximum, float(counts.y) / float(counts.x))
	return maximum
