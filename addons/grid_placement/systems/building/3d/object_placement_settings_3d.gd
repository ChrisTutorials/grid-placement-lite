## Settings for 3D object placement: preview colors, ground and support
## checks, indicators, and attachment defaults.
class_name ObjectPlacementSettings3D
extends Resource

@export_group("3D - Preview & Grounding")
## Tint of the preview when the object can be placed.
@export var valid_color: Color = Color(0.25, 0.9, 0.35, 0.55)

## Tint of the preview when the object cannot be placed.
@export var invalid_color: Color = Color(0.95, 0.2, 0.2, 0.6)

## How a blocked preview is shown: flat color only, or with stripes.
enum BlockedFeedback { FLAT_COLOR = 0, STRIPES = 1 }
## How a blocked preview is shown. STRIPES adds diagonal bands so players do
## not have to tell red from green.
@export var blocked_feedback: BlockedFeedback = BlockedFeedback.FLAT_COLOR
## Optional texture to use instead of the built-in stripes. Used only with
## STRIPES.
@export var blocked_pattern_texture: Texture2D

## Optional preview look: ghost shading and a ground ring. When empty, the
## preview uses the plain valid/invalid tint.
@export var presentation_profile: PlacementPresentationProfile3D

## Draws a ground ring under smooth placement previews. Needs a
## [member presentation_profile], which sets the ring's colors and shape.
## For grid placement, use
## [member PlacementPresentationProfile3D.enable_contact_ring].
@export var smooth_enable_contact_ring: bool = false

## Extra height added above the surface the object rests on.
@export var surface_offset: float = 0.0

## When on, the whole footprint must have ground or support under it. See
## [member surface_support_mode].
@export var require_ground_cell: bool = true

## Largest ground height difference allowed across the footprint, when
## GridMap tiles decide support.
@export var max_elevation_delta: float = 1.0

## GridMap-only. When true, every column under a footprint must share one
## surface height, so any step refuses placement, whatever max_elevation_delta
## says. Off by default; a game with uneven ground or sloped meshes leaves it off.
@export var require_level_footprint: bool = false

## When on, placing an EDGE piece on an edge that holds a different piece of
## the same family swaps them, such as a window wall over a plain wall.
## Placing the same piece twice is still blocked.
@export var allow_same_type_edge_replace: bool = true

## What decides whether CELL pieces have ground under them.
enum SurfaceSupportMode {
	GRIDMAP_ONLY = 0,
	PHYSICS_WITH_GRIDMAP_FALLBACK = 1,
	PHYSICS_REQUIRED = 2,
}

## How 3D placement indicators are drawn. Only affects their look.
enum IndicatorPresentation {
	## Drawn on the surface the piece mounts to, hidden behind the ghost.
	MOUNT_SURFACE = 0,
	## Drawn on top of the ghost so they are always visible.
	OVERLAY = 1,
	## Not drawn. The ghost's valid/invalid tint still shows.
	HIDDEN = 2,
}

@export_group("3D - Surface Support")
## What decides whether CELL pieces have ground under them. GridMap Only
## (default) uses GridMap tiles. The physics modes cast rays against
## colliders on [member support_collision_mask], with or without falling back
## to GridMap tiles.
@export_enum("GridMap Only:0", "Physics With GridMap Fallback:1", "Physics Required:2") \
	var surface_support_mode: int = SurfaceSupportMode.GRIDMAP_ONLY

## Steepest ground slope, in degrees, that counts as support.
@export_range(0.0, 90.0, 0.1) var max_ground_slope_degrees: float = 45.0

## Share of sample points under the footprint that must hit support (1.0 is
## all of them). Entries can override this with
## [member ScenePlacementEntry.custom_min_support_ratio].
@export_range(0.0, 1.0, 0.01) var min_support_ratio: float = 1.0

## How uneven the ground under the footprint may be: the largest distance of
## any sample point from the average ground plane.
@export_range(0.0, 10.0, 0.01, "or_greater") var max_support_planarity_error: float = 0.15

## Largest height difference in the ground under an upright piece, for
## physics support.
@export_range(0.0, 1000.0, 0.01, "or_greater") var world_up_clearance: float = 0.6

## When on, the center of the footprint must have support.
@export var require_center_support: bool = false

## Largest share of any footprint edge that may hang over empty space.
@export_range(0.0, 1.0, 0.01) var max_unsupported_edge_ratio: float = 1.0

## Physics layers that count as ground in the physics support modes.
@export_flags_3d_physics var support_collision_mask: int = 0xFFFFFFFF

## When on, objects tilt to match sloped ground. Good for small props; leave
## off for buildings so they stay upright.
@export var align_to_support_plane: bool = false

@export_group("3D - Surface Scan")
## Highest GridMap layer (y) searched when finding the ground in a column.
@export var surface_scan_max_y: int = 8

## Lowest GridMap layer (y) searched when finding the ground in a column.
@export var surface_scan_min_y: int = 0

@export_group("3D - Indicator Presentation")
## How 3D placement indicators are drawn. Overlay (default) draws them on
## top of the ghost so the target cell footprint stays readable even when the
## ghost volume covers it. Mount Surface draws them where the piece mounts,
## which the ghost can occlude. Hidden draws none; the ghost's tint still
## shows valid or invalid.
@export_enum("Mount Surface:0", "Overlay:1", "Hidden:2") \
	var indicator_presentation: int = IndicatorPresentation.OVERLAY

@export_group("3D - Attachment Policy")
## Whether pieces must attach to a compatible piece, for snap profiles set
## to Inherit. Optional allows free placement.
@export_enum("Optional:1", "Required:2") \
	var default_attachment_requirement: int = PlacementSnapProfile3D.AttachmentRequirement.OPTIONAL

## How many compatible pieces a CORNER piece needs next to it, for snap
## profiles set to Inherit. Any One needs one. Two Orthogonal (default) needs
## two at right angles.
@export_enum("Any One:1", "Two Orthogonal:2") \
	var default_corner_host_topology: int = PlacementSnapProfile3D.CornerHostTopology.TWO_ORTHOGONAL

@export_group("3D - Paint Strokes")
## When on, holding the confirm button and sweeping the cursor places a piece
## at each new valid spot, for single-cell and mounted pieces such as walls.
## A click without moving still places one. Turn off for click-only
## placement.
@export var enable_paint_strokes := true


static var _invalid_stripe_tex: Texture2D

## Shared procedural pattern; no per-frame image allocation or external asset.
static func invalid_stripe_texture() -> Texture2D:
	if _invalid_stripe_tex == null:
		var img: Image = Image.create(64, 64, false, Image.FORMAT_RGBA8)
		for y in 64:
			for x in 64:
				var light: bool = (x + y) % 32 < 16
				img.set_pixel(x, y, Color.WHITE if light else Color(0.18, 0.18, 0.18, 1.0))
		_invalid_stripe_tex = ImageTexture.create_from_image(img)
	return _invalid_stripe_tex


func get_blocked_pattern_texture() -> Texture2D:
	if blocked_feedback != BlockedFeedback.STRIPES:
		return null
	return blocked_pattern_texture if blocked_pattern_texture != null else invalid_stripe_texture()


## Each caller retains its material; GRID and SMOOTH share the same settings.
func create_blocked_overlay() -> StandardMaterial3D:
	var overlay: StandardMaterial3D = StandardMaterial3D.new()
	overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	overlay.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	overlay.render_priority = 1
	overlay.albedo_color = invalid_color
	overlay.albedo_color.a *= 0.65
	overlay.albedo_texture = get_blocked_pattern_texture()
	# World projection keeps pattern scale consistent on differently sized
	# meshes, including imported models without useful UVs.
	overlay.uv1_triplanar = true
	overlay.uv1_world_triplanar = true
	overlay.uv1_scale = Vector3.ONE * 1.5
	return overlay
