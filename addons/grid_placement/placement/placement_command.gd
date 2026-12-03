## A backend/programmatic placement request.
##
## This is the headless entry point for consumers (an external game backend,
## a simulation host, or any automation) that need to submit an explicit
## placement command and receive a stable, typed, persistence-safe
## [PlacementLifecycleResult] without driving the placement UI or inspecting
## Godot nodes.
##
## The command is intentionally generic: Grid Placement never learns about
## pawns, GOAP, Bevy, or any gameplay policy. The caller attaches whatever
## correlation tokens it needs via [member correlation_context] — that
## dictionary is carried verbatim on the committed lifecycle result.
class_name PlacementCommand
extends Resource

## The lifecycle operation to perform. Maps directly to a
## [PlacementLifecycleResult] operation constant (StringName).
var operation: StringName

## The scene_entry definition to attempt to commit.
var scene_entry: ScenePlacementEntry

## For SMOOTH placement: the world-space target position.
## For GRID placement: the target cell (as [Vector2i]).
var target: Variant

## Optional rotation/orientation in radians.
##
## AUTHORITATIVE: this value alone determines the validation geometry, the
## committed transform, the rectangular footprint geometry, and the lifecycle
## geometry. A command no longer inherits the live UI preview's pose, so the
## same command produces the same result whatever the player has selected or
## rotated. [code]0.0[/code] means zero rotation, not "unspecified".
##
## The axis depends on the lane: rotation about +Z for 2D, yaw about +Y for
## 3D (positive = clockwise seen from above, matching the 3D rotate gesture).
##
## On a GRID session the angle must be a multiple of the increment that lane
## can represent — the session's
## [member ManipulationSettings.rotate_increment_degrees] for 2D, 90 degrees
## for 3D. A non-finite or off-lattice angle is rejected with
## [constant PlacementLifecycleResult.REASON_INVALID_DEFINITION] and a
## [code]pose_error[/code] diagnostic, before anything is mutated. SMOOTH
## sessions accept any finite value.
var rotation: float = 0.0

## Opaque caller metadata (a game backend may attach simulation_run_id,
## pawn_id, goal_id, plan_id, action_attempt_id, task_id,
## construction_site_id, etc.). This is NOT inspected by Grid Placement — it
## is surfaced verbatim on the committed
## [PlacementLifecycleResult.correlation_context].
var correlation_context: Dictionary = {}

## The owning session. When null the host resolves the active/default session.
var session: PlacementSession = null


## Builds a COMMIT placement command — the canonical placement lifecycle
## operation. On success the result is terminalized to COMMITTED.
static func commit(
	p_entry: ScenePlacementEntry,
	p_target: Variant,
	p_correlation_context: Dictionary = {},
	p_session: PlacementSession = null,
) -> PlacementCommand:
	var cmd := PlacementCommand.new()
	cmd.operation = PlacementLifecycleResult.OP_COMMIT
	cmd.scene_entry = p_entry
	cmd.target = p_target
	cmd.correlation_context = p_correlation_context
	cmd.session = p_session
	return cmd


## Builds a CANCEL placement command. On success the result is terminalized
## to CANCELLED with the provided reason.
static func cancel(
	p_entry: ScenePlacementEntry,
	p_correlation_context: Dictionary = {},
	p_session: PlacementSession = null,
) -> PlacementCommand:
	var cmd := PlacementCommand.new()
	cmd.operation = PlacementLifecycleResult.OP_CANCEL
	cmd.scene_entry = p_entry
	cmd.target = null
	cmd.correlation_context = p_correlation_context
	cmd.session = p_session
	return cmd


## Builds a REMOVE placement command. On success the result is terminalized
## to COMMITTED (removal is a committed state change) with the placed instance
## identified so the consumer can evict its mirror.
static func remove(
	p_placed_instance_id: StringName,
	p_correlation_context: Dictionary = {},
	p_session: PlacementSession = null,
) -> PlacementCommand:
	var cmd := PlacementCommand.new()
	cmd.operation = PlacementLifecycleResult.OP_REMOVE
	cmd.scene_entry = null
	cmd.target = null
	cmd._placed_instance_id = p_placed_instance_id
	cmd.correlation_context = p_correlation_context
	cmd.session = p_session
	return cmd

# Internal carrier for the placed-instance target of removal.
var _placed_instance_id: StringName = &""
