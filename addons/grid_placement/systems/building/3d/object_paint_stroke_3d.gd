## Press-and-hold paint for 3D socket and single-cell entries. The stroke owns
## the sweep: each newly reached mount stamps one piece through the service,
## invalid mounts are skipped and their first issue recorded, and valid ones
## repose the hover preview onto the stamped mount so it flips red. The host
## owns the cursor picks (which mount the pointer means), the feedback puff,
## and the action log; this stroke owns what commits.
class_name ObjectPaintStroke3D
extends RefCounted

## Stroke kinds. Each names the mount a sweep step stamps.
const KIND_NONE := &""
const KIND_CELL := &"cell"
const KIND_FACE := &"face"
const KIND_CORNER := &"corner"

var _active := false
var _kind: StringName = KIND_NONE
var _last_a: Vector3i = GridPositioner3D.MISS
var _last_b: Vector3i = Vector3i.ZERO
var _attempted := 0
var _stamped := 0
var _max_cells := 0
var _capped := false
var _last_success: PlacementReport = null
var _last_report: PlacementReport = null
var _failures: Array[String] = []


## Stroke kind for [param p_entry]: face and corner mounts and single cells
## paint. EDGE mounts drag-then-commit through the fill path and TOP mounts
## (precise hosts, cannot span) do not paint. No entry paints nothing.
static func kind_for_entry(p_entry: ScenePlacementEntry) -> StringName:
	if p_entry == null:
		return KIND_NONE
	if p_entry.snap_profile_3d == null:
		return KIND_CELL
	match p_entry.snap_profile_3d.snap_mode:
		PlacementSnapProfile3D.SnapMode.FACE:
			return KIND_FACE
		PlacementSnapProfile3D.SnapMode.CORNER:
			return KIND_CORNER
		PlacementSnapProfile3D.SnapMode.EDGE, PlacementSnapProfile3D.SnapMode.TOP:
			return KIND_NONE
	return KIND_CELL


## Whether [param p_settings] allow paint strokes. The caller passes the
## settings its game authored, so a game that toggles them at runtime sees the
## change here. Absent settings fail open to the default-on behavior the setting
## documents.
static func enabled_for(p_settings: ObjectPlacementSettings3D) -> bool:
	return p_settings == null or p_settings.enable_paint_strokes


## Opens a stroke of [param p_kind] at the pressed mount. [param p_settings]
## is the game's authored settings for the switch in [method enabled_for].
## [param p_max_cells] is the authored cap on pieces one stroke stamps; 0 leaves
## the plugin's runtime ceiling in force. Returns false when paint strokes are
## switched off, so the caller logs its press alone.
func begin(p_service: ObjectPlacementService3D, p_settings: ObjectPlacementSettings3D, p_kind: StringName, p_a: Vector3i, p_b: Vector3i, p_max_cells: int) -> bool:
	if not enabled_for(p_settings):
		return false
	_active = true
	_kind = p_kind
	_last_a = p_a
	_last_b = p_b
	_max_cells = p_max_cells
	_attempted = 0
	_stamped = 0
	_capped = false
	_last_success = null
	_last_report = null
	_failures = []
	return true


## Stamps the mount a sweep step reached. Returns the stamp when the service
## tried one, null when the mount repeats, the stroke is another kind, or
## validation skipped it (its first issue is recorded for the gesture
## summary). Reaching the budget marks the stroke capped; the caller ends it.
func offer(p_service: ObjectPlacementService3D, p_kind: StringName, p_a: Vector3i, p_b: Vector3i) -> PlacementReport:
	if not _active or p_kind != _kind:
		return null
	if p_a == _last_a and p_b == _last_b:
		return null
	_last_a = p_a
	_last_b = p_b
	_attempted += 1
	if _stamped >= _cell_limit():
		_capped = true
		return null
	var entry := p_service.get_active_entry()
	if entry == null:
		return null
	var stamp := _stamp(p_service, p_kind, p_a, p_b, entry)
	if stamp == null:
		return null
	_last_report = stamp
	if stamp.is_successful() and stamp.placed != null:
		_stamped += 1
		_last_success = stamp
		ObjectPlacementPress3D.preview_snap_mount(p_service, p_a, p_b)
	else:
		_note_failure(stamp.get_issues())
	return stamp


## Validates then places one mount of [param p_kind]. Null when validation
## skipped it; the first issue is recorded.
func _stamp(p_service: ObjectPlacementService3D, p_kind: StringName, p_a: Vector3i, p_b: Vector3i, p_entry: ScenePlacementEntry) -> PlacementReport:
	match p_kind:
		KIND_FACE:
			var face_issues := p_service.validate_face(p_a, p_b, p_entry)
			if face_issues.is_empty():
				return p_service.try_place_report_face(p_a, p_b)
			_note_failure(face_issues)
		KIND_CORNER:
			var corner_issues := p_service.validate_corner(p_a, p_b, p_entry)
			if corner_issues.is_empty():
				return p_service.try_place_report_corner(p_a, p_b)
			_note_failure(corner_issues)
		KIND_CELL:
			var cell_issues := p_service.validate_cell(p_a, p_entry)
			if cell_issues.is_empty():
				return p_service.try_place_report(p_a)
			_note_failure(cell_issues)
	return null


## Records the primary issue of a skipped or failed stamp for the gesture
## summary. Sweeps keep painting valid mounts; the release names what failed
## instead of hiding it.
func _note_failure(p_issues: Array[String]) -> void:
	if p_issues.is_empty():
		return
	_failures.append(p_issues[0])


func is_active() -> bool:
	return _active


func kind() -> StringName:
	return _kind


## True once the stroke reached its cap and the caller should end it.
func is_capped() -> bool:
	return _capped


func attempted() -> int:
	return _attempted


func stamped() -> int:
	return _stamped


func last_success() -> PlacementReport:
	return _last_success


func last_report() -> PlacementReport:
	return _last_report


func failures() -> Array[String]:
	return _failures.duplicate()


## Closes the stroke. Paint commits live, so closing never reverts; the caller
## summarizes before it finishes. Recorded failures and the last reports stay
## readable for the gesture summary.
func finish() -> void:
	_active = false
	_kind = KIND_NONE
	_last_a = GridPositioner3D.MISS
	_last_b = Vector3i.ZERO
	_capped = false


## The piece cap for this stroke: the authored cap, or the runtime ceiling
## when none was given.
func _cell_limit() -> int:
	return _max_cells if _max_cells > 0 else BrushShapeGenerator.MAX_BRUSH_CELLS
