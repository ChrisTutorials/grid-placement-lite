# Grid Placement Plugin: Integration Examples

These snippets show common ways to connect Grid Placement 6.2.1 to your game code.

Use them as patterns, not as a required architecture. For a first setup, start
with the [Getting Started guide](./guides/getting-started.md).

## Preferred Runtime Shape

Grid Placement 6.2 uses this mental model:

```text
GridPlacementHost = runtime input/dispatch coordinator
PlacementSession = per-player/per-controller placement state
PlacementLevelContext = target TileMapLayer/GridMap + parent for placed objects
PlacementOwner = placer/player ownership context
GridPositioner2D = active 2D target-cell cursor and scene-authored session registration path
```

New integrations use `PlacementSession` directly. Removed `PlacementContainer` compatibility adapters are not part of the current integration surface.

## Scene-Authored Single Session

For the normal 2D scene path, assign the same configuration intentionally:

- add a `GridPlacementHost` and assign its `grid_placement_bundle`;
- assign the same `PlacementSession` to `GridPlacementHost.session` and enable
  `auto_configure`;
- assign `GridPositioner2D.session`;
- author `PlacementLevelContext` and `PlacementOwner` in the active scene.

The host composes services, registers the session, and binds scene consumers at
`_ready`. The positioner configures itself from its session and registers with
the nearest host.

## Configure a Controller-Managed Session in Code

Use explicit setup when a controller manages a session assigned in the
Inspector. Leave `auto_configure` off; configure the host, register the
controller, and bind the scene consumers that use this session:

```gdscript
@export var host: GridPlacementHost
@export var session: PlacementSession
@export var device_id: int = -1

func _ready() -> void:
    assert(host != null and session != null, "Assign the host and session first.")
    host.configure(session)
    host.register_session(self, session, device_id)
    var root: Node = get_tree().current_scene
    host.bind_scene_consumers(root, session)
    host.watch_scene_consumers(root, session)

func _exit_tree() -> void:
    host.unregister_session(self)
```

For a single mouse/keyboard player, `device_id` can stay `-1`. Assign the same
session to its positioner; the positioner registers itself with the nearest
host when it enters the tree.

## React to Placement Results

Use `PlacementState.action_performed` for build results; read success or failure
from the action's `PlacementReport`.

```gdscript
func _ready() -> void:
    var placement_state: PlacementState = session.get_building_state()
    placement_state.action_performed.connect(_on_placement_action)

func _on_placement_action(data: PlacementActionData) -> void:
    if data == null or data.report == null:
        return

    if data.report.is_successful():
        print("Placement succeeded: %s" % data.get_display_name())
    else:
        for issue in data.report.get_issues():
            print("Placement failed: %s" % issue)
```

The important part is to read success/failure from `PlacementReport`. Do not duplicate all rule checks in your UI just to produce an error message.

## Create a RefCounted Helper

For non-node helper objects that need placement services, extend `RefCounted` and resolve them from the `PlacementSession` yourself. (6.1 had a `PlacementInjectable` base for this; it was removed in 6.2.)

```gdscript
extends RefCounted
class_name MyPlacementHelper

var placement_state: PlacementState

func resolve_placement_dependencies(session: PlacementSession) -> bool:
    if session == null:
        return false
    placement_state = session.get_building_state()
    return placement_state != null

func get_runtime_issues() -> Array[String]:
    var issues: Array[String] = []
    if placement_state == null:
        issues.append("Missing placement state")
    return issues
```

Create it with:

```gdscript
var helper := MyPlacementHelper.new()
helper.resolve_placement_dependencies(session)
var issues := helper.get_runtime_issues()
if not issues.is_empty():
    push_warning(str(issues))
```

Use `PlacementLogger`'s static helpers when the helper needs diagnostics; do
not fetch its private logger instance. Do not author new callbacks that accept
`PlacementContainer`; that compatibility type is no longer the current API.

## Read Placement Failure Issues From a Report

```gdscript
func _on_placement_failed(report: PlacementReport) -> void:
    if report == null:
        return

    for issue in report.get_issues():
        print("Placement failed: %s" % issue)
```

Do not re-check all rules in your UI just to produce an error message. Let placement rules remain the source of truth.
