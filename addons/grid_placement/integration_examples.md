# Grid Placement Lite: integration examples

Short patterns for connecting Lite to your game code. Full setup steps are in
`INTEGRATION.md`; the API reference is at
https://christutorials.com/docs/grid-placement/.

## Preferred runtime shape

```text
GridPlacementHost = runtime input/dispatch coordinator
PlacementSession  = per-player/per-controller placement state
PlacementLevelContext = target TileMapLayer/GridMap + placed-object parent
GridPositioner2D/3D = active target-cell cursor
```

New integrations use `PlacementSession` directly. There is no `PlacementOwner`
node in a new setup; the session's placer root is optional.

## Scene-authored single session

- Add `GridPlacementHost` and assign its `grid_placement_bundle`.
- Assign the same `PlacementSession` to `GridPlacementHost.session` and enable
  `auto_configure`.
- Assign `GridPositioner2D/3D.session`.
- Author `PlacementLevelContext` in the scene.

The host composes services, registers the session and binds scene consumers at
`_ready`. The positioner configures itself from its session.

## Controller-managed session

Use explicit setup when a controller manages the session. Leave
`auto_configure` off; configure the host, register the controller, and bind the
scene consumers:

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

## React to placement results

Use `PlacementState.action_performed` for build results; read success or failure
from the action's `PlacementReport`:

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

Do not duplicate rule checks in your UI; the report is authoritative.

## RefCounted helper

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

Use `PlacementLogger` static helpers for diagnostics.

## Read failure issues

```gdscript
func _on_placement_failed(report: PlacementReport) -> void:
    if report == null:
        return
    for issue in report.get_issues():
        print("Placement failed: %s" % issue)
```
