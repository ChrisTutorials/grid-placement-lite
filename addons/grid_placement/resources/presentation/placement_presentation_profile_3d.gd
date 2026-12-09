## Optional look for the 3D placement preview: how the ghost is shaded and a
## ring on the ground under it.
##
## Assign it in [member ObjectPlacementSettings3D.presentation_profile]. It
## only changes how the preview looks, never where or whether an object can
## be placed. Without a profile the preview uses the plain valid/invalid tint.
class_name PlacementPresentationProfile3D
extends Resource

@export_group("Preview ghost")
## Multiplies the opacity of the ghost's valid and invalid colors.
@export_range(0.0, 2.0, 0.05) var ghost_alpha_scale: float = 1.0
## How strongly the ghost is tinted with the valid or invalid color. 1.0 is
## a flat tint; lower values show more of the object's own materials.
@export_range(0.0, 1.0, 0.05) var ghost_detail_tint: float = 0.65
## Emission added to valid previews (alpha is the energy multiplier; 0
## disables). Keeps the ghost readable over dark, textured surfaces.
@export var ghost_valid_emission: Color = Color(0.0, 0.0, 0.0, 0.0)
## Emission added to blocked previews (alpha is the energy multiplier).
@export var ghost_blocked_emission: Color = Color(0.0, 0.0, 0.0, 0.0)
## Rim light strength (0 disables). A rim reads the piece silhouette against
## busy backgrounds without obscuring its surface.
@export_range(0.0, 1.0, 0.01) var ghost_rim_strength: float = 0.0
## How much the rim is tinted by the surface albedo (0 is white, 1 is albedo).
@export_range(0.0, 1.0, 0.01) var ghost_rim_tint: float = 0.5
## Draws the preview ghost through foreground geometry when true (useful for
## fixed isometric cameras). Set false in freelook 3D scenes so previews
## respect depth and tuck cleanly behind overhangs and walls in front of them.
@export var ghost_no_depth_test: bool = true
## Draws ground verdict indicator quads through foreground geometry when true
## (useful for fixed isometric cameras). Set false in freelook 3D scenes so
## floor quads are occluded by walls and posts in front of them.
@export var indicator_no_depth_test: bool = true

@export_group("Contact ring")
## Draws a ring on the ground under grid placement previews. For smooth
## placement, use [member ObjectPlacementSettings3D.smooth_enable_contact_ring];
## it uses the ring colors and shape set here.
@export var enable_contact_ring: bool = false
## Ring color while the pending placement is valid.
@export var ring_valid_color: Color = Color(0.45, 1.0, 0.55, 0.5)
## Ring color while the pending placement is blocked.
@export var ring_blocked_color: Color = Color(1.0, 0.3, 0.25, 0.65)
## Inner radius fraction of the ring (0.78 leaves a 22% band at the edge).
@export_range(0.6, 0.99, 0.01) var ring_inner: float = 0.78
## Ring edge softness in UV units.
@export_range(0.001, 0.5, 0.005) var ring_softness: float = 0.06
## Extra radius beyond the preview's horizontal extent, in meters.
@export_range(0.0, 3.0, 0.01) var ring_pad: float = 0.25
## Pulse speed in radians per second; 0 disables the pulse.
@export_range(0.0, 8.0, 0.05) var ring_pulse_speed: float = 2.5
## Pulse depth as a fraction of ring alpha.
@export_range(0.0, 1.0, 0.01) var ring_pulse_amount: float = 0.25
## Optional custom ring shader. It must expose the `ring_color`, `ring_inner`,
## `ring_softness`, `pulse_speed`, and `pulse_amount` uniforms.
@export var ring_shader: Shader
