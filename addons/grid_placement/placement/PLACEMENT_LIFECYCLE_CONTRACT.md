# Placement lifecycle contract v1

`PlacementLifecycleResult` is the versioned, placement-domain value returned by
new lifecycle-aware integrations. It is a contract value, not a second
placement authority: geometry, occupancy, committed records, and save/restore
remain owned by the existing placement services and `PlacementWorldRegistry`.

## Identity fields

- `definition_key`: the entry definition/resource key.
- `attempt_id`: one fresh ID for every started operation, including retries.
- `reservation_id`: optional plugin-owned reservation identity.
- `placed_instance_id`: stable identity of a committed placement.
- `world_id`: placement-world/map identity.
- `session_id`: runtime placement-session identity.

Godot instance IDs, paths, names, transforms, and hashes are diagnostics only.

## Result fields

The v1 value contains schema version, operation, dimension, coordinate mode,
mount mode, authoritative geometry, typed outcome/reason, transition evidence,
opaque caller correlation context, and separated diagnostics. `to_json()` uses
an explicit `godot_variant` encoding for supported geometry values so
coordinates, footprints, and orientations survive a JSON round trip.

Terminalization is exactly-once by contract. A second terminalization preserves
the first authoritative outcome, marks `terminalization_violation`, and records
the attempted transition as a diagnostic. Rejection and cancellation are
separate outcomes.

`PlacementReport` and `HostDispatchResult` retain their existing public fields
for compatibility and expose `get_lifecycle_result()` as the canonical view.
`HostDispatchResult.empty()` is a no-dispatch sentinel, not a terminal
cancellation: it has no attempt id and is not published as a lifecycle event.
Its `no_dispatch_reason` records the host-observed cause without minting a
lifecycle outcome. Consumers must check `is_empty` before reading the embedded
compatibility lifecycle value.

## Consumer boundary

Grid Placement is authoritative for placement mechanics, not for the consuming
game's simulation. It decides placement-session state, candidate transforms and
placement validity. The consuming game remains authoritative for gameplay
entities and consequences such as resources, construction, ownership,
persistence and destruction.

Plugin lifecycle IDs (`attempt_id`, `placed_instance_id`) are not game entity
IDs. Games should correlate them with their own entity IDs through
`correlation_context` or a side table; never use a plugin lifecycle ID as the
canonical game entity ID.

`REASON_RULE_VALIDATION` means placement mechanics rejected the operation;
`REASON_CONSUMER_REJECTION` means an explicit game veto. The plugin never writes
the game save: `snapshot_lifecycle()`/`restore_lifecycle()` cover plugin
identity only.

`correlation_context` is copied and echoed value-equivalently; Grid Placement
never interprets it. A game host (or another consumer) may wrap the complete
result without giving Grid Placement ownership of pawn, action, task,
inventory, GOAP, simulation-run, or cross-plugin identities.

## Completed scope (as of #782 closure)

The lifecycle wiring described below is complete across the 2D/3D × GRID/SMOOTH
paths:

- Service-level attempt allocation and typed result propagation: commit,
  reject, cancel, remove, move, and demolish all terminalize a canonical
  `PlacementLifecycleResult` (attempt/reservation/placed-instance/world/session
  identity, geometry, correlation, typed outcome/reason) exactly once.
- `PlacementRuntime.execute(PlacementCommand)` is the headless entry point for
  backends (e.g. an external game's simulation host) that submit explicit
  placement commands and receive a persistence-safe `HostDispatchResult`
  without driving input or UI. It dispatches strictly on the session's
  `placement_coordinate_mode` and never re-routes a command to the other mode:

  | Session | Commit target | Path |
  |---|---|---|
  | 2D SMOOTH | `Vector2` world position | `SmoothPlacementService`; scene-free |
  | 2D GRID | `Vector2i` cell | the session's GRID rule pipeline (`ObjectPlacementService.try_build`), seated on the session's `GridPositioner2D` and target map, both restored afterwards |
  | 3D SMOOTH | `Vector3` world position | `SmoothPlacementService3D` |
  | 3D GRID | `Vector3i` cell (ground cells are `y = 0`) | `ObjectPlacementService3D`; positioner-free; commits the command's entry and hands back the player's selection |

  A target of the wrong type is rejected with `REASON_INVALID_DEFINITION`; a
  mode whose service or scene wiring is missing is rejected with
  `REASON_MISSING_DEPENDENCY`. Scene-free backends use SMOOTH.
- `PlacementLifecycleBus` is the single plugin-owned emission point; the host
  records every dispatch result through it. Save/restore preserves
  placed-instance identity without collision or silent regeneration (Lane 4).
- Edge and face placement surface the same typed `PlacementReport` evidence as
  cell placement (`try_place_report_edge`/`try_place_report_face`).

## Integration guide

A consumer (another host, telemetry, or a game integration) observes lifecycle
results without giving Grid Placement ownership of game identity:

1. Resolve the host's plugin-owned bus: `host.get_lifecycle_bus()`.
2. Connect to `lifecycle_result_emitted(result: PlacementLifecycleResult)`.
3. Translate the typed result into your own envelope; never feed game identity
   back into Grid Placement — `correlation_context` is the only opaque channel
   and is echoed value-equivalently, never interpreted.
4. For headless/backend placement, build a `PlacementCommand` and call
   `PlacementRuntime.execute(cmd)`; the returned `HostDispatchResult` carries
   the canonical terminal result.

The bus is additive 6.0 surface: it never changes dispatch behavior and
emitting a result never mutates plugin or consumer state.

## Event ordering

- `lifecycle_result_emitted` fires once per recorded host dispatch, including
  rejected, cancelled, and restored outcomes. A single dispatch produces at
  most one terminal emission.
- Ordering follows host dispatch order within a session; consumers must not
  assume cross-session ordering (sessions are isolated in the runtime seam).
- Terminalization is exactly-once by contract; a second terminalization is a
  reported violation, never a duplicate emission.

## Connection ownership and teardown

`PlacementLifecycleBus` is a `RefCounted` held by the host. On host
`_dispose_services()` the bus reference is released and all signal connections
auto-clean. Consumers are responsible for disconnecting their own connections
on their own teardown; the host never retains consumer callables.

## Versioning & migration

The contract value is versioned via `schema_version`. Additive changes extend
the value without breaking existing consumers; `PlacementReport` and
`HostDispatchResult` retain their public fields for compatibility and expose
`get_lifecycle_result()` as the canonical view. See the migration guide for the
6.0 consumer transition.
