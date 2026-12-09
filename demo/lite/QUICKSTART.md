# Grid Placement Lite — get a 3D scene placing in ten minutes


## 1. What you get in Lite

Lite gives you the placement engine: 3D GridMap (and 2D TileMapLayer) placement,
targeting, validation, manipulation, sessions and persistence. It has no UI
kit, so you bring your own buttons — as this page does.

## 2. Install and enable
1. Extract the zip into your project root, so
   `res://addons/grid_placement/plugin.cfg` exists. The `demo/` folder is
   optional; delete it if you do not want the demo.
2. Open **Project → Project Settings → Plugins**, tick **Grid Placement**, and
   restart the editor if Godot asks. That is the whole install.

**Fast path:** run `addons/grid_placement/templates/lite/grid_lite_starter_3d.tscn` — the next section builds that scene by hand.

No input actions, autoloads or project settings are needed.

## 3. Author the scene

The demo is a scene first: everything it *is* lives in `main.tscn`, and the
script only adds behaviour. Create a new 3D scene with a `Node3D` root named
`Main`, then add these nodes in order.

**World**

1. `Camera3D` framed on the arena, plus a `DirectionalLight3D` and (optionally)
   a `WorldEnvironment`. Nothing about these is scripted.
2. `GridMap` named `Ground`. Set `cell_size = (1, 1, 1)` and assign a
   `MeshLibrary` with a `BoxMesh` tile of size `(0.96, 0.2, 0.96)` (the small
   inset shows cell seams). The demo's library has a second colour so the arena
   is a checkerboard (`assets/ground_mesh_library.tres`); the 8×8 arena is
   painted in the GridMap panel, not in code.
3. `Node3D` named `Objects`. Placeable scenes are parented here.

**UI** (authored nodes, styled by a Theme resource)

4. `CanvasLayer/UI`: a top-left `PanelContainer` with an `HBoxContainer` of
   three toggle `Button`s (Cube, Pillar, Slab) sharing a `ButtonGroup`, plus one
   compact status `Label`. Put a small **?** help button and a "Get the full
   version" button at the top-right edge, clear of the play area. The **?**
   button opens a controls panel (closed by default) and **Close** dismisses it;
   world clicks are ignored while it is open.
5. Assign the Lite starter theme
   `addons/grid_placement/theme/grid_lite_theme.tres` to the HUD root — the
   warm-earth base, pruned to Lite. Replace or extend it; no styling in scripts.

**The Lite nodes**

6. `Node` named `GridPlacementHost` with
   `res://addons/grid_placement/systems/host/grid_placement_host.gd`.
7. `Node` named `PlacementLevelContext` with
   `res://addons/grid_placement/components/placement_level_context.gd`; set
   `target_map_3d` to `Ground` and `objects_parent` to `Objects`.
8. `Node3D` named `GridPositioner3D` with
   `res://addons/grid_placement/systems/grid_targeting/grid_positioner_3d.gd`;
   set `camera` to `Camera3D`, `grid` to `Ground`, and `session` to the common
   `PlacementSession` (empty session = 2 validator blockers).

**The resources** (right-click in FileSystem → New Resource)

9. `GridPlacementBundle` → save as `demo_bundle.tres`; expand `settings` and set
   `dimensions` to **3D**. Leave the rest at defaults.
10. One `ScenePlacementEntry` per block → set `display_name` and `packed_scene`
    (a `PackedScene` rooted at `Node3D`, mesh above the origin so it rests on
    the ground).
11. `PlacementCatalog` → add your entries to `scene_entries`.
12. `PlacementSession` → set `grid_placement_bundle` and `catalog`.
13. On `GridPlacementHost`: set `grid_placement_bundle`, `session`, and tick
    `auto_configure`. The host composes the services and binds the level
    context at `_ready`.

At this point the scene runs; only the interactions are missing.

## 4. Add the behaviour script

Attach this to `Main`. It reads the pointer itself (no InputMap) and calls the
Lite API for every decision. Connect the three buttons to `select_block(0..2)`
in the scene's Node → Signals panel.

```gdscript
@onready var host: GridPlacementHost = $GridPlacementHost
@onready var positioner: GridPositioner3D = $GridPositioner3D

func _ready() -> void:
    positioner.set_input_processing_enabled(false)          # we drive input
    positioner.ray_from_screen_to_cell(Vector2.ZERO)         # prime the raycaster
    positioner.get_raycaster().ground_plane_y = 0.1          # top of the ground pad
    _service().set_active_entry(host.session.catalog.scene_entries[0])

func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseMotion:
        var cell := positioner.ray_from_screen_to_cell(event.position)
        _service().update_preview_cell(cell)                 # green/red ghost
    elif event is InputEventMouseButton and event.pressed \
            and event.button_index == MOUSE_BUTTON_LEFT:
        var cell := positioner.ray_from_screen_to_cell(event.position)
        var report := _service().try_place_report(cell)      # rules + commit
        if not report.is_successful():
            print(report.get_issues())                        # let Lite explain

func _service() -> ObjectPlacementService3D:
    return host.get_object_placement_service_3d_for_session(host.session)
```

Why these lines matter:

- `set_input_processing_enabled(false)` leaves the plugin's input pass off.
- `ground_plane_y` is the cursor ray height — your ground top (demo pads `0.1`).
- `update_preview_cell()` poses the tinted ghost and returns the verdict.
- `try_place_report()` is the whole commit path: rules, occupancy, instancing
  and lifecycle identity. Never re-check rules in your UI.
- To remove, use the id from the report:

```gdscript
var id := report.lifecycle_result.placed_instance_id
PlacementRuntime.new(host).execute(PlacementCommand.remove(id, {}, host.session))
report.placed.queue_free()   # the plugin removes occupancy; your game owns the node
```

## 5. Run the included demo

1. With the plugin enabled, open `demo/lite/main.tscn` and press **F6**.
2. Look at the authored tree: checkered `Ground`, palette/status panel, **?**
   help, `GridPlacementHost`, `PlacementLevelContext`, `GridPositioner3D`.
3. Move the mouse: a green ghost follows the cell. Left-click places; the ghost
   turns red there. Right-click removes the block on that cell.
4. `demo/lite/grid_demo.gd` is the only demo script — behaviour only.

## 6. What the full edition adds

| What | Lite | Full | Why upgrade |
| --- | --- | --- | --- |
| Placement engine, sessions, persistence | Included | Same engine | Nothing — identical |
| UI kit: panel, scene-entry views, terrain palette, mode bar, action log, target informer | Build your own buttons | Ships ready-made | Days of UI work saved |
| Editor setup actions (`Setup Scene`, `Setup UI`) | Absent | One-click | No hand-authoring the rig |
| UI icon set | None | Included | Matching toolbar icons |
| Example scenes | This demo | Full demo set | More starting points |
| Written guides | This page, `INTEGRATION.md` | Full guide set | Deeper reference |