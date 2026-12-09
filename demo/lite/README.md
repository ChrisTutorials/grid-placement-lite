# Grid Placement Lite — 3D GridMap demo

A complete, working 3D placement demo that ships inside the Lite package under
`demo/lite/`. It uses only the Lite addon: no UI kit, no paid modules, no
project settings, and no custom InputMap.

**Start here:** [QUICKSTART.md](QUICKSTART.md) builds the same rig from scratch
in about ten minutes. This README explains the shipped demo itself.

## What it proves

A buyer can wire usable controls on top of the Lite placement engine in a short
script:

- a `GridMap` arena with three primitive block types (Cube, Pillar, Slab);
- a three-button palette that selects the entry to place;
- a live ghost preview that turns green when the Lite validator accepts the
  cell and red when it refuses it;
- left-click places through `ObjectPlacementService3D.try_place_report()`;
- right-click removes through `PlacementCommand.remove()`.

The demo never re-checks placement rules. Ground support, cell occupancy,
footprint and validation all come from the addon, so what the ghost says and
what the click commits cannot disagree.

## How it is built

- `main.tscn` authors everything the demo *is*: the checkered `GridMap` arena
  (cells painted in the editor), camera, lights, palette buttons, labels, and
  the Lite nodes (`GridPlacementHost`, `PlacementLevelContext`,
  `GridPositioner3D`). Button presses are wired to the script with scene
  signal connections.
- The Lite starter theme `addons/grid_placement/theme/grid_lite_theme.tres`
  styles the UI. It is based on the project's warm-earth UI theme with the paid
  UI variations pruned; no styling literals live in scripts.
- `grid_demo.gd` only does runtime behaviour: pointer input, block selection,
  preview/place/remove API calls, and status refresh.

## Run it

The demo needs an enabled Grid Placement plugin and ships at `demo/lite/` next
to `addons/grid_placement/` in the Lite zip.

1. Extract the zip into your project root (or copy both `addons/` and `demo/`).
2. Enable **Project → Project Settings → Plugins → Grid Placement**.
3. Open `demo/lite/main.tscn` and run the current scene (F6).

The demo is optional: deleting `demo/` leaves the addon working.

No input actions are required and nothing is added to your project settings.

## Controls

| Input | Action |
|---|---|
| Hover | Move the ghost preview |
| Left-click | Place the selected block on a valid cell |
| Right-click | Remove the block you placed on that cell |
| Cube / Pillar / Slab | Select the block type |
| `?` | Open the controls popup (closed by default) |
| Get the full version | Opens https://christutorials.com/plugins/grid-placement/ |

The compact status line reports preview validity, the selected block, and the
placed count. The instruction text lives in the `?` popup, not on screen.

## Lite features used

- `GridPlacementHost` with `auto_configure` and a `PlacementSession`
- `GridPlacementBundle` with `dimensions = 3D` and default settings
- `PlacementCatalog` + `ScenePlacementEntry` (scene, display name)
- `PlacementLevelContext` targeting a `GridMap` and an objects parent
- `GridPositioner3D` for camera-to-cell targeting
- `ObjectPlacementService3D`: `set_active_entry`, `update_preview_cell`,
  `try_place_report`, `is_preview_valid`
- `PlacementCommand.remove` + `PlacementRuntime` for removal
- `PlacementReport` / `PlacementLifecycleResult` for result identity
- Lite starter UI theme: `addons/grid_placement/theme/grid_lite_theme.tres`

## Files

```
main.tscn                  authored arena, world, palette, labels, Lite nodes
grid_demo.gd               runtime behaviour only (input, API calls, status)
demo_bundle.tres           3D GridPlacementBundle
demo_catalog.tres          Cube, Pillar, Slab entries
demo_session.tres          session = bundle + catalog
entries/*.tres             one ScenePlacementEntry per block
blocks/*.tscn              primitive block scenes
assets/ground_mesh_library.tres  GridMap ground tiles (two-colour checker)
```

`grid_demo.gd` exposes `select_block(index)`, `preview_at(cell)`,
`place_at(cell)`, `remove_at(cell)`, `placement_count()` and
`is_preview_valid()` so the demo can be driven headlessly by a smoke test.

## Assets and licence

There is no third-party art: every block and ground tile is a Godot primitive
mesh with a material authored in its `.tscn`/`.tres`. The addon licence
(`addons/grid_placement/license.md`) applies; no separate asset licence is
needed, and no asset is redistributed outside this package.

## What the full edition adds

Lite is the placement engine. The full edition adds the buyer-facing toolkit
built on top of it:

- the UI kit: placement panel, scene-entry selection, terrain palette, mode
  switch bar, action log and target informer;
- the **Tools → Grid Placement → Setup Scene / Setup UI** editor actions;
- the UI icon set;
- example scenes and the written guide set.

Nothing in this demo changes when you upgrade: the scene wiring, resources and
script API are the same.

## Verification

From a checkout, `scripts/build_lite.py --verify` extracts the built zip into a
fresh project, imports it, runs the packaged Lite proof, then runs this demo
headless and requires `DEMO_OK` from the installed copy.