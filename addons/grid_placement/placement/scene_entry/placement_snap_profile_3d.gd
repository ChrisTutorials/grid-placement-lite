## How a 3D scene_entry attaches to the grid and to other placed pieces.
##
## Assign it in [member ScenePlacementEntry.snap_profile_3d]. [member family]
## says what this piece is; [member snaps_with] lists the families it may
## attach to. The piece being placed checks its own [member snaps_with]
## against the [member family] of pieces already placed. Family names are up
## to you ("floor", "wall", "wall_exterior", ...).
##
## See the 3D object placement guide
## ([code]addons/grid_placement/guides/3d-object-placement.md[/code]).
class_name PlacementSnapProfile3D
extends Resource

## Where a piece attaches:
## - CELL: fills whole grid cells, such as foundations, floors, and furniture.
## Turn off [member occupy_columns] for pieces stacked on an existing
## footprint, such as roofs and gable ends.
## - EDGE: sits on one of the four edges of a cell, such as wall panels and
## fences. The piece turns to run along the edge.
## - FACE: hangs on a wall face at [member mount_height], such as paintings,
## shelves, and sconces. The piece turns to face out from the wall.
## - CORNER: sits where four cells meet, such as corner posts.
## - TOP: sits on top of an EDGE wall, such as roof planes and gables. A wall
## and the piece on top of it can both be placed.
enum SnapMode { CELL, EDGE, FACE, CORNER, TOP }
## Which way an EDGE piece's decorated (+Z) side faces. DEFAULT runs along
## the edge, for symmetric pieces. OUTWARD faces away from the host cell and
## INWARD faces toward it.
enum EdgeDressing { DEFAULT, OUTWARD, INWARD }

## Sockets a piece offers in SMOOTH (free) placement. Combine flags.
enum SmoothSocketKind { NONE = 0, ENDS = 1, PERIMETER = 2, FACE = 4, UP = 8 }

@export_group("Attachment")
## Where this piece attaches. See [enum SnapMode].
@export var snap_mode: SnapMode = SnapMode.CELL

## Whether a piece must attach to a compatible piece. INHERIT uses
## [member ObjectPlacementSettings3D.default_attachment_requirement]. OPTIONAL
## allows free placement. REQUIRED needs a compatible piece to attach to.
enum AttachmentRequirement { INHERIT = 0, OPTIONAL = 1, REQUIRED = 2 }

## How many pieces a CORNER piece needs next to it when attachment is
## REQUIRED. ANY_ONE needs one compatible piece. TWO_ORTHOGONAL needs two at
## right angles. INHERIT uses
## [member ObjectPlacementSettings3D.default_corner_host_topology].
enum CornerHostTopology { INHERIT = 0, ANY_ONE = 1, TWO_ORTHOGONAL = 2 }

## Whether this piece must attach to a compatible piece. INHERIT uses the
## default from [ObjectPlacementSettings3D]. See [enum AttachmentRequirement].
@export_enum("Inherit:0", "Optional:1", "Required:2") \
	var attachment_requirement: int = AttachmentRequirement.INHERIT

## CORNER only. How many compatible pieces must be next to this one when
## attachment is REQUIRED. See [enum CornerHostTopology].
@export_enum("Inherit:0", "Any One:1", "Two Orthogonal:2") \
	var corner_host_topology: int = CornerHostTopology.INHERIT

@export_group("Grid Support")
## CELL only. When on (default), the piece claims its cells and blocks other
## CELL pieces there. Turn off for layers that share cells with other pieces,
## such as floors under furniture or roofs over rooms. Other pieces can still
## attach to it.
@export var occupy_columns: bool = true

## CELL only. When on (default), every cell under the piece needs a GridMap
## ground tile. Applies only if
## [member ObjectPlacementSettings3D.require_ground_cell] is also on. Turn off
## for pieces held up by their neighbors rather than the ground, such as
## walls.
@export var require_ground_cell: bool = true

## CELL only. When on, every cell of a multi-cell piece needs its own
## compatible neighbor, and the cells without one are marked. When off
## (default), one compatible neighbor anywhere around the piece is enough.
@export var require_all_cells_attached: bool = false

## CELL only. When on, every cell of the piece needs a wall (an EDGE piece
## with family "wall") within 2 cells, counting diagonals. Use it for raised
## pieces such as roof slopes so they show as invalid until walls hold them
## up. This is a simple distance check, not a structural simulation.
@export var require_wall_support: bool = false

## CELL only. When on, every cell of the piece must be within 4 cells of a
## piece with family "roof", counting diagonals. Use it for gable ends so
## they need a roof to close off. Do not set it on roof slopes, or the first
## slope could never be placed.
@export var require_roof_span: bool = false

## CELL only. When on, every cell of the piece needs a provider underneath it:
## a placed piece whose family is in [member snaps_with] (such as a room on a
## foundation), or the level's own ground when [member snaps_with] lists
## [constant GROUND_FAMILY] (such as a crate that stands on the ground or
## stacks on another crate). Only that column counts, not the cells next door.
## Use it for pieces meant to rest on top of another placed piece.
@export var require_column_support: bool = false

## CELL only. When on, the level's wall holds this piece: it may sit above the
## ground with nothing underneath, and it books its own storey instead of the
## whole column. Use it for rooms in fixed wall slots. Bound the legal slots
## with a [PlacementCellPolicy3D]; without one any cell above the ground is
## accepted. Leave [member require_column_support] off so no provider is
## demanded.
@export var wall_slot: bool = false

## FACE only. How high the piece hangs, in GridMap cell heights above the
## surface of the piece it hangs on. 0 is that surface.
@export var mount_height: int = 1

## When on, FACE pieces (such as paintings) can hang on this piece's sides.
## Works for CELL pieces with rectangular footprints and for EDGE pieces.
@export var provides_mount_faces: bool = false

## Deprecated: use [member edge_dressing]. When [member edge_dressing] is
## DEFAULT, turning this on acts like OUTWARD.
@export var edge_outward_facing: bool = false
## EDGE only. Which way the piece's decorated side faces. See
## [enum EdgeDressing].
@export var edge_dressing: EdgeDressing = EdgeDressing.DEFAULT
## EDGE only. When on, every cell the piece spans on its host side must have
## a piece with family "floor". Use it for walls that must stand on a floor.
@export var require_edge_span_floor_support: bool = false

@export_group("Family")
## What this piece is, for other pieces to attach to (for example "floor").
@export var family: StringName = &""

## Reserved name for the level's own ground. List it in [member snaps_with] to
## let a piece rest on the terrain as well as on a placed piece, such as a
## crate that may stand on the ground or stack on another crate. It reads the
## GridMap ground tiles the column rests on, the same read
## [member require_ground_cell] uses; a level whose support comes from physics
## alone offers no ground.
const GROUND_FAMILY: StringName = &"ground"

## Families this piece may attach to. Order does not matter.
## [constant GROUND_FAMILY] is reserved and means the level's own ground.
@export var snaps_with: Array[StringName] = []

## Pieces with the same replace group can be placed over each other to swap
## one for the other. When empty (default), [member family] is used. Set it
## when pieces have different families but should still swap, such as door
## frames (family "door") replacing wall panels (family "wall").
@export var replace_group: StringName = &""


## Deprecated: use [member attachment_requirement]. When
## [member attachment_requirement] is INHERIT, turning this on acts like
## REQUIRED. Kept so older profiles load unchanged.
@export var require_adjacent_snap: bool = false


## Resolves this profile to an [enum AttachmentRequirement] value. Explicit
## per-entry values win; the legacy require_adjacent_snap=true still means
## REQUIRED; otherwise the settings default applies (OPTIONAL when no
## settings are reachable, preserving historical free placement).
func resolve_attachment(p_settings: ObjectPlacementSettings3D) -> int:
	if attachment_requirement != AttachmentRequirement.INHERIT:
		return attachment_requirement
	if require_adjacent_snap:
		return AttachmentRequirement.REQUIRED
	if p_settings != null:
		return p_settings.default_attachment_requirement
	return AttachmentRequirement.OPTIONAL


## Resolves this profile to a [enum CornerHostTopology] value. Explicit
## per-entry values win; otherwise the settings default applies
## (TWO_ORTHOGONAL when no settings are reachable, preserving the strict
## historical CORNER contract).
func resolve_corner_topology(p_settings: ObjectPlacementSettings3D) -> int:
	if corner_host_topology != CornerHostTopology.INHERIT:
		return corner_host_topology
	if p_settings != null:
		return p_settings.default_corner_host_topology
	return CornerHostTopology.TWO_ORTHOGONAL


func effective_edge_dressing() -> int:
	if edge_dressing != EdgeDressing.DEFAULT:
		return edge_dressing
	return EdgeDressing.OUTWARD if edge_outward_facing else EdgeDressing.DEFAULT


## True when this profile requires attachment under the given settings.
func requires_attachment(p_settings: ObjectPlacementSettings3D) -> bool:
	return resolve_attachment(p_settings) == AttachmentRequirement.REQUIRED

@export_group("Seam Closure")
## CELL only. When on, the piece shifts toward a compatible neighbor so their
## meshes meet on the shared grid line with no gap. Needs
## [member ScenePlacementEntry.seam_bounds_3d]; without it nothing changes.
## Meshes centered on their origin do not move.
@export var seam_close_to_partner: bool = false

@export_group("Smooth Sockets")
## SMOOTH only. Sockets this piece offers to other pieces once placed.
## Combine flags, for example PERIMETER and UP for a floor. NONE offers none.
@export_flags("Ends:1", "Perimeter:2", "Face:4", "Up:8") \
	var smooth_sockets: int = SmoothSocketKind.NONE

## SMOOTH only. How close, in world units, this piece must be to a socket to
## snap to it. 0 turns snapping off.
@export var smooth_snap_radius: float = 0.0

## SMOOTH only. Half the length (ENDS) or half the side (PERIMETER) of this
## piece's sockets, in world units.
@export var smooth_socket_extent: float = 0.5


@export_group("Face Mounts")
## FACE only. Optional name of a Node3D child that marks the point to put
## against the wall. Its origin lands on the wall's face socket and its -Z
## axis points out from the wall. When both pieces have markers, the piece
## sits exactly flush.
@export var face_mount_anchor: StringName = &""

## FACE only. When on, the piece mounts on the side of the wall that was
## clicked. Use it for one-sided pieces such as shutters and paintings. Leave
## off for thin walls that pieces straddle.
@export var face_mount_outward: bool = false


## Turn on only if this piece's mesh looks the same from every side. FACE
## pieces can then hang on any side using one face socket. Leave off for
## other meshes, such as rectangular walls, or hung pieces can end up inside
## the mesh.
@export var face_socket_symmetric: bool = false


## Returns true when [param p_family] is one this profile accepts.
func accepts_family(p_family: StringName) -> bool:
	return p_family != &"" and snaps_with.has(p_family)


## Replacement equivalence class: [member replace_group] when authored,
## else [member family]. The occupied-socket replace gates compare these,
## so grouped and ungrouped entries interoperate through the family name.
func effective_replace_group() -> StringName:
	return replace_group if replace_group != &"" else family


func provides_smooth_role(p_role: int) -> bool:
	match p_role:
		SmoothSocketRegistry3D.Role.END:
			return (smooth_sockets & SmoothSocketKind.ENDS) != 0
		SmoothSocketRegistry3D.Role.PERIMETER:
			return (smooth_sockets & SmoothSocketKind.PERIMETER) != 0
		SmoothSocketRegistry3D.Role.FACE:
			return (smooth_sockets & SmoothSocketKind.FACE) != 0
		SmoothSocketRegistry3D.Role.UP:
			return (smooth_sockets & SmoothSocketKind.UP) != 0
		_:
			return false


## Roles this entry may consume while placing in SMOOTH.
## PERIMETER consumption is independent of ENDS — a ceiling panel that
## publishes PERIMETER can consume PERIMETER without also publishing ENDS.
func consume_smooth_roles() -> Array[int]:
	var roles: Array[int] = []
	if (smooth_sockets & SmoothSocketKind.ENDS) != 0:
		roles.append(SmoothSocketRegistry3D.Role.END)
	if not snaps_with.is_empty() and (smooth_sockets & (SmoothSocketKind.ENDS | SmoothSocketKind.PERIMETER)) != 0:
		roles.append(SmoothSocketRegistry3D.Role.PERIMETER)
	if (smooth_sockets & SmoothSocketKind.UP) != 0 \
		and (smooth_sockets & SmoothSocketKind.PERIMETER) == 0 \
		and (smooth_sockets & SmoothSocketKind.ENDS) == 0:
		roles.append(SmoothSocketRegistry3D.Role.UP)
	if (smooth_sockets & SmoothSocketKind.FACE) != 0:
		roles.append(SmoothSocketRegistry3D.Role.FACE)
	return roles
