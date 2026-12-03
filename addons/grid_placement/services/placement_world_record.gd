## One committed Grid Placement object in a placement world.
## This deliberately excludes arbitrary scene and physics objects.
class_name PlacementWorldRecord
extends RefCounted

enum Dimension { TWO_D, THREE_D }
enum CoordinateMode { GRID, SMOOTH }

## Wire names for [member coordinate_mode] in the saved world record.
const COORDINATE_MODE_GRID := "grid"
const COORDINATE_MODE_SMOOTH := "smooth"

var placement_instance_id: StringName
var scene_entry: ScenePlacementEntry
var dimension: int
var coordinate_mode: int
var mount_data: Dictionary
## Dimension-specific immutable conflict evidence (for example a 3D AABB or
## 2D Rect2).
var occupancy_evidence: Variant
var root_ref: WeakRef
var generation: int
## The committed runtime transform. Mount records keep their orientation here
## even though their socket evidence is intentionally excluded from the
## cross-mode AABB projection.
var transform: Variant
var orientation: Variant
## Explicit projection ledger. A single record may own GRID, SMOOTH, mount,
## identity, and callback projections at the same time.
var projections: PlacementWorldProjections = PlacementWorldProjections.new()
## Callback invoked by the registry when this root exits its generation.
## Signature: (p_record, p_force) -> bool. When p_force is true the root is
## already dead (tree-exit or dead-record sweep): the adapter must drop its
## projection unconditionally, and the registry ignores a refusal. A veto may
## only refuse the live (p_force == false) path. Deliberately kept off the
## save representation.
var removal_callback: Callable
var exit_callback: Callable

## Stable mount classification and target evidence for consumers that should
## not parse the serialized mount dictionary themselves.
var mount_classification: StringName = &""
var mount_target_evidence: Dictionary = {}


func _init(
	p_id: StringName,
	p_root: Node,
	p_entry: ScenePlacementEntry,
	p_dimension: int,
	p_coordinate_mode: int,
	p_mount_data: Dictionary,
	p_occupancy_evidence: Variant,
	p_generation: int,
	p_transform: Variant = Transform3D.IDENTITY,
	p_projections: Variant = null,
	p_removal_callback: Callable = Callable(),
) -> void:
	placement_instance_id = p_id
	scene_entry = p_entry
	dimension = p_dimension
	coordinate_mode = p_coordinate_mode
	mount_data = p_mount_data.duplicate(true)
	occupancy_evidence = p_occupancy_evidence
	root_ref = weakref(p_root)
	generation = p_generation
	transform = p_transform
	orientation = p_transform.basis if p_transform is Transform3D else p_transform
	projections = PlacementWorldProjections.from_variant(p_projections)
	removal_callback = p_removal_callback
	mount_classification = StringName(str(mount_data.get("type", "")))
	mount_target_evidence = mount_data.duplicate(true)


func root() -> Node:
	return root_ref.get_ref() as Node


func clone_for_generation(p_generation: int) -> PlacementWorldRecord:
	var copy := PlacementWorldRecord.new(
		placement_instance_id,
		root(),
		scene_entry,
		dimension,
		coordinate_mode,
		mount_data,
		occupancy_evidence,
		p_generation,
		transform,
		projections,
		removal_callback,
	)
	return copy


## Save-safe record data. Runtime roots, callbacks, and projection objects are
## intentionally omitted; the restore coordinator rebuilds those projections.
func to_save_data() -> Dictionary:
	var data := {
		SceneEntryInstance.Names.PLACEMENT_INSTANCE_ID: String(placement_instance_id),
		SceneEntryInstance.Names.DIMENSION: "3d" if dimension == Dimension.THREE_D else "2d",
		SceneEntryInstance.Names.COORDINATE_MODE: coordinate_mode_to_wire(coordinate_mode),
		SceneEntryInstance.Names.MOUNT: mount_data.duplicate(true),
		SceneEntryInstance.Names.TRANSFORM: var_to_str(transform),
		SceneEntryInstance.Names.ORIENTATION: var_to_str(orientation),
	}
	var consumed := str(projections.get_projection(&"smooth_consumed", ""))
	if not consumed.is_empty():
		data[SceneEntryInstance.Names.SMOOTH_CONSUMED] = consumed
	return data


## Wire name stored for [param p_mode].
static func coordinate_mode_to_wire(p_mode: CoordinateMode) -> String:
	return COORDINATE_MODE_SMOOTH if p_mode == CoordinateMode.SMOOTH else COORDINATE_MODE_GRID


## True when [param p_name] is a stored coordinate mode. Anything else is
## corrupt save data, never a third mode.
static func is_wire_coordinate_mode(p_name: String) -> bool:
	return p_name == COORDINATE_MODE_GRID or p_name == COORDINATE_MODE_SMOOTH


## Parse a name already accepted by [method is_wire_coordinate_mode].
static func coordinate_mode_from_wire(p_name: String) -> CoordinateMode:
	return CoordinateMode.SMOOTH if p_name == COORDINATE_MODE_SMOOTH else CoordinateMode.GRID
