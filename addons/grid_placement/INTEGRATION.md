# Grid Placement Lite integration

This file ships with `addons/grid_placement` in the Lite edition. It is the
shortest reliable way to wire the engine without the paid UI kit or editor
setup actions.

**Documentation:** https://christutorials.com/docs/grid-placement/
**Full version:** https://christutorials.com/plugins/grid-placement/

## Starter template

`addons/grid_placement/templates/lite/grid_lite_starter_3d.tscn` is the
one-click version of the shape above: host, level context, positioner, a
painted `GridMap`, the Lite theme and the three session resources
(`lite_bundle.tres`, `lite_catalog.tres`, `lite_session.tres`) already
wired. Open it, press **F6**, and copy the nodes into your own scene. The
same resources are the starting point for 2D — swap in the 2D positioner and
level context and point them at a `TileMapLayer`.
## Supported shape

Lite ships the runtime, not the panel. Author this scene shape yourself:

```text
GridPlacementHost       runtime input and dispatch coordinator
PlacementSession        per-player placement state; owns the placer
PlacementLevelContext   target TileMapLayer/GridMap + objects_parent
GridPositioner2D/3D     current target-cell cursor
Camera2D/Camera3D       pointer projection for the positioner
```

No `PlacementOwner` node is needed in a new setup. Name an actor with
`GridPositioner2D/3D.placer_root` or `PlacementSession.set_placer_root()`, or
leave it empty for actor-free placement.

## Setup

1. Extract the zip into the project root and enable **Grid Placement** in
   **Project Settings → Plugins**.
2. Add a `GridPlacementHost` node and assign a `GridPlacementBundle` and a
   `PlacementSession`. Enable `auto_configure` to compose and register in
   `_ready`.
3. Add a `PlacementLevelContext`: set `target_map` (2D) or `target_map_3d`
   (3D), plus `objects_parent`.
4. Add a `GridPositioner2D/3D` and assign its `camera`, `grid`/`map`, and
   `session`.
5. Create the session resources: a `GridPlacementBundle` (set
   `settings.dimensions`), a `PlacementCatalog` with one or more
   `ScenePlacementEntry` resources, and a `PlacementSession` pointing at both.
6. Paint level content: TileMapLayer tiles or GridMap cells. An empty surface
   refuses every placement.

The included `demo/lite/main.tscn` is a working example of this shape for 3D.

## Drive placement from your own input

The demo reads the pointer itself instead of using the editor actions:

```gdscript
var service := host.get_object_placement_service_3d_for_session(host.session)
service.set_active_entry(entry)
service.update_preview_cell(cell)      # tinted ghost + validity
var report := service.try_place_report(cell)
```

Remove through the lifecycle command:

```gdscript
PlacementRuntime.new(host).execute(
    PlacementCommand.remove(report.lifecycle_result.placed_instance_id, {}, host.session))
```

Read success and issues from `PlacementReport`; do not re-check placement rules
in your UI.

## Theme

`addons/grid_placement/theme/grid_lite_theme.tres` is the starter UI theme
(warm-earth base, paid variations pruned). Assign it to a `Control` ancestor for
matching labels, buttons, panels and popups.

## Verification checklist

- `plugin.cfg` is enabled in the target project.
- Level context assigns exactly one surface and an `objects_parent`.
- A painted surface exists under the target cells.
- Each `ScenePlacementEntry` has a `packed_scene`.
- `PlacementSession.catalog` contains the entries you select.
- A test placement succeeds before adding optional systems.
