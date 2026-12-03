class_name PlacementActionData
extends RefCounted
## Describes one object-placement or terrain-paint action, including its
## [PlacementReport] and the resource or terrain cell involved.

const INVALID_CELL := Vector2i(-1, -1)

## The resource defining the rules and scene to instance for a scene_entry object
var scene_entry: ScenePlacementEntry

## The active resource used for the build action. May be a ScenePlacementEntry.
## Terrain-name painting keeps the TileSet as SSOT and does
## not attach a duplicate terrain resource.
var build_resource: Resource

## The placement report from the attempted action
var report : PlacementReport

## Type of build operation (SINGLE, DRAG, TERRAIN, or AREA)
var build_type: PlacementEnums.PlacementType = PlacementEnums.PlacementType.SINGLE

## Semantic terrain name for tile-paint actions (TERRAIN). The TileSet is the
## SSOT for terrain identity, so no separate terrain resource is attached;
## the name is the user-facing label for action-log output and similar
## listeners. Empty for non-terrain build types.
var terrain_name: StringName = StringName()

## Grid cell where terrain was painted (TERRAIN actions only). This enables
## per-cell cost deduction, undo journaling, and effects. For non-terrain actions,
## this value is INVALID_CELL.
var terrain_cell: Vector2i = INVALID_CELL

## Number of cells painted in this terrain operation (TERRAIN actions only).
## 0 with a successful report and placed == null acknowledges an unchanged paint.
## Otherwise 0 means the count is unknown (legacy callers). >1 means
## a multi-cell brush (LINE, RECTANGLE_FILL, FLOOD_FILL) was used.
var terrain_cell_count: int = 0

## Bulk object summary counts (AREA summaries only). attempted_count is how
## many cells the shape commit tried; placed_count is how many actually
## placed. Both 0 means this is not a bulk summary (single item or
## backward-compat path).
var attempted_count: int = 0
var placed_count: int = 0

## First-issue text per blocked cell of a bulk summary (AREA summaries
## only). Sweeps skip invalid tiles but must not hide them: listeners
## combine these by normalized reason so one line names what failed and
## how often. Empty for full successes and backward-compat callers.
var blocked_issues: Array[String] = []

func _init(
	p_entry: ScenePlacementEntry,
	p_report: PlacementReport,
	p_build_type: PlacementEnums.PlacementType = PlacementEnums.PlacementType.SINGLE,
	p_build_resource: Resource = null,
	p_terrain_name: StringName = StringName(),
	p_terrain_cell: Vector2i = INVALID_CELL,
	p_terrain_cell_count: int = 0
):
	scene_entry = p_entry
	report = p_report
	build_type = p_build_type
	build_resource = p_build_resource if p_build_resource != null else p_entry
	terrain_name = p_terrain_name
	terrain_cell = p_terrain_cell
	terrain_cell_count = p_terrain_cell_count

## Returns the user-facing display name for this action. For tile-paint terrain
## actions, the semantic terrain name is preferred. Falls back to the built
## resource / scene_entry so scene-based placements keep their existing labels.
func get_display_name() -> String:
	if build_type == PlacementEnums.PlacementType.TERRAIN and not terrain_name.is_empty():
		return String(terrain_name)
	var resource: Resource = get_built_resource()
	if resource != null and "display_name" in resource and resource.display_name != null and str(resource.display_name) != "":
		return str(resource.display_name)
	return String()

## Returns the active build resource for this action, falling back to
## [member scene_entry] when no explicit resource was provided. This is the
## preferred way for listeners to read the user's selection across resource
## backed build types.
func get_built_resource() -> Resource:
	return build_resource if build_resource != null else scene_entry

## Returns true for terrain paint rather than scene object placement.
func is_tile_paint() -> bool:
	return build_type == PlacementEnums.PlacementType.TERRAIN

## The plugin attempt id of the operation this action describes, or empty when
## the action produced no lifecycle result. Lets a listener join a free-text
## line to the typed [PlacementLifecycleResult] that carries the same id.
func get_attempt_id() -> StringName:
	if report == null:
		return &""
	var lifecycle := report.get_lifecycle_result()
	return lifecycle.attempt_id if lifecycle != null else &""

## Returns the preview instance from the build action if it exists
func get_preview() -> Node:
	return report.preview_instance if report != null && report.preview_instance != null else null

## Returns the global position of the placed 2D object. Requires a successful
## action whose [member PlacementReport.placed] node is a [Node2D].
func get_placed_position() -> Vector2:
	assert(report != null, "Report must be set properly to pull the placed position from report.placed")
	return report.placed.global_position
## Static factories -- the SSOT constructors for PlacementActionData.
## Call sites in production systems should use these instead of `_init`
## so future signature changes happen in one place. The `_init` constructor
## is preserved unchanged to keep backward-compat with any consumer still
## using positional construction.

## Builds a [PlacementActionData] for a terrain-paint action (TERRAIN build type
## or a brush variant). scene_entry and build_resource are null -- the TileSet
## is the SSOT for terrain identity, so no extra resource is attached.
static func build_terrain_action(
	p_report: PlacementReport,
	p_build_type: PlacementEnums.PlacementType,
	p_terrain_name: StringName,
	p_terrain_cell: Vector2i,
	p_terrain_cell_count: int
) -> PlacementActionData:
	return PlacementActionData.new(null, p_report, p_build_type, null, p_terrain_name, p_terrain_cell, p_terrain_cell_count)

## Builds a [PlacementActionData] for an object placement action (SINGLE, DRAG,
## AREA). Mirrors the positional shape of the previous in-place calls so the
## switchover is a 1-line edit per call site.
static func build_object_action(
	p_entry: ScenePlacementEntry,
	p_report: PlacementReport,
	p_build_type: PlacementEnums.PlacementType,
	p_build_resource: Resource,
	p_terrain_name: StringName,
	p_terrain_cell: Vector2i,
	p_terrain_cell_count: int
) -> PlacementActionData:
	return PlacementActionData.new(p_entry, p_report, p_build_type, p_build_resource, p_terrain_name, p_terrain_cell, p_terrain_cell_count)

## Builds a [PlacementActionData] summarizing one bulk object commit (a shape
## drag that attempted [param p_attempted] cells and actually placed
## [param p_placed]). Per-item AREA events still fire for machine consumers
## (cost stamping reads each placed node); human-facing listeners key on the
## counts to render one summary line instead of per-item spam.
static func build_bulk_object_action(
	p_entry: ScenePlacementEntry,
	p_report: PlacementReport,
	p_attempted: int,
	p_placed: int,
	p_blocked_issues: Array[String] = []
) -> PlacementActionData:
	var data := PlacementActionData.new(
		p_entry, p_report, PlacementEnums.PlacementType.AREA,
		p_entry, StringName(), INVALID_CELL, 0)
	data.attempted_count = p_attempted
	data.placed_count = p_placed
	data.blocked_issues = p_blocked_issues
	return data
