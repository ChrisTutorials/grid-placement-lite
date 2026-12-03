# Grid Placement

**Version:** v6.3.3
**Documentation:** https://christutorials.com/docs/grid-placement/v6-2/

Grid Placement is a Godot 4 addon for placing and manipulating objects on 2D `TileMapLayer` and 3D `GridMap` surfaces. It also supports terrain painting on 2D `TileMapLayer` and on 3D `GridMap` cells by catalog terrain name.

This README ships inside `addons/grid_placement`, so it focuses on the product contract and the shortest setup path.

## Requirements

- **Godot:** 4.5 or later
- **Language:** GDScript only; the plugin does not support a C# port.
- **2D surface:** `TileMapLayer`
- **3D surface:** `GridMap` for object placement and terrain painting

## Supported features

### 2D

- Object placement with preview, validation, commit, move, rotate, flip, and demolish.
- Terrain painting with `SINGLE`, `LINE`, `RECTANGLE_FILL`, `RECTANGLE_OUTLINE`, and `FLOOD_FILL` brushes.
- Object `LINE` placement when enabled by the active profile/category.
- Top-down, isometric, platformer, and hex workflows.
- Directional sprite and connected/fence presentation workflows when configured by the game.

### 3D

- GRID and SMOOTH object placement.
- CELL, EDGE, FACE, CORNER, and TOP mounting for supported modular structures.
- Multi-cell footprints, yaw rotation, occupancy, collision/validation feedback, and manipulation.
- Configurable ground/slope/support validation; structural GRID pieces remain world-up by default.
- Configurable partial-support policy for entries that need different overhang/support rules.
- Optional SMOOTH world-space sockets for object-to-object joins.
- `GridMap` terrain painting: paint, replace, and erase cells by catalog terrain name with single-cell, `LINE`, `RECTANGLE_FILL`, and `RECTANGLE_OUTLINE` drags.
- Save/restore/continue for supported 3D placement records.

### Shared runtime

- `GridPlacementHost` and per-player/per-controller `PlacementSession` state.
- `ScenePlacementEntry` catalogs and reusable `PlacementProfile` rules/categories.
- Custom rules and game-owned world-facts integration.
- Per-session unlock/catalog filtering and multi-session/split-screen setups.
- Optional id-keyed demolish refunds.
- Starter scenes/UI templates and six reference demos.

## Not included in the current plugin

- 3D `GridMap` `FLOOD_FILL` painting (unsupported; the request is rejected and cells stay unchanged).
- Terrain deformation/foundation generation.
- Automatic terrain-conforming pitch/roll for structural GRID pieces.
- A complete inventory/economy/save system for your game.
- A finished UI that must be used unchanged.

Grid Placement is authoritative for placement mechanics, not for the consuming
game's simulation. It decides placement-session state, candidate transforms and
placement validity. The consuming game remains authoritative for gameplay
entities and consequences such as resources, construction, ownership,
persistence and destruction.

## Installation

1. Extract `plugin.tar.gz` so `addons/grid_placement` sits in your project root.
2. Extract `templates.tar.gz` so `templates/grid_placement_templates` sits beside it — the starter UI (**Setup UI**) and starter scenes need it. Skip it only if you supply your own panel.
3. Enable **Grid Placement** in **Project Settings → Plugins**.
4. Run **Project → Tools → Grid Placement → Setup Default Input Actions**.
5. Restart the editor when the dialog says actions were created.
6. Follow the [6.3 Getting Started guide](./guides/v6-3/getting-started.md) (repository Markdown: `guides/v6-3/getting-started.md`). The published set for the shipped 6.2 release is https://christutorials.com/docs/grid-placement/v6-2/guides/getting-started/.

## First successful placement

The two editor actions build the rig, so start there instead of wiring nodes by hand:

1. **Project → Tools → Grid Placement → Setup Scene**, then pick the scene type. That adds `GridPlacementHost`, `World`, the `TileMapLayer`/`GridMap` surface, `Objects`, `PlacementLevelContext`, the positioner and (2D) a `Camera2D`, and writes `session_*.tres` / `catalog_*.tres` / `bundle_*.tres` beside the scene.
2. **Project → Tools → Grid Placement → Setup UI** adds the starter panel bound to that session. It reports **incomplete**, naming `templates.tar.gz`, when the template set is missing.
3. Bring your own level content: a `TileSet` with painted tiles, or a `MeshLibrary` with painted `GridMap` cells. An unpainted surface refuses every placement.
4. Add one `ScenePlacementEntry` (with `packed_scene` and one `PlacementProfile`) to the session catalog.
5. **Project → Tools → Grid Placement → Validate Current Scene Setup** must report `Ready to place: yes` before you debug anything else.
6. Place that object successfully before adding terrain brushes, manipulation, persistence, custom rules, or multiplayer.

For 2D, `PlacementLevelContext.target_map` points at the `TileMapLayer` and `objects_parent` points at the `Node2D` that receives placed scenes. For 3D, `PlacementLevelContext.target_map_3d` points at the `GridMap` and `objects_parent` points at the `Node3D` that receives placed scenes. Assign exactly one surface; see the dedicated [3D Object Placement guide](./guides/3d-object-placement.md). With `session` assigned and `auto_configure` enabled, the host starts itself and the level needs no script.

## Core concepts

| Concept | Purpose |
| --- | --- |
| `GridPlacementHost` | Runtime placement entry point and session coordinator. |
| `PlacementSession` | Per-player/per-controller selection, targeting, settings, and action state; owns the placer. |
| `PlacementLevelContext` | Connects a level surface and placed-object parent to the runtime. |
| `ScenePlacementEntry` | Describes one entry scene and its placement-specific configuration. |
| `PlacementProfile` | Reusable category/tool/rule configuration. |
| `Manipulatable` | Opts a placed object into supported manipulation actions. |

`PlacementOwner` is a deprecated 6.2 node kept for legacy scenes; new setups name the actor with `GridPositioner2D/3D.placer_root` or `PlacementSession.set_placer_root()`, or leave it empty for actor-free placement.

## Guides

- [Guide index](./guides/_index.md)
- [6.3 Getting Started](./guides/v6-3/getting-started.md) — download to first placement
- [Placer Ownership (6.3)](./guides/v6-3/placer-ownership.md)
- [Actor-Free Placement (6.3)](./guides/v6-3/actor-free-placement.md)
- [Getting Started (6.2, published)](./guides/getting-started.md)
- [Placement Workflow](./guides/placement-workflow.md)
- [Grid vs Smooth Placement](./guides/grid-vs-smooth-placement.md)
- [3D Object Placement](./guides/3d-object-placement.md)
- [Surface and Brush Reference](./guides/surface-and-brush-reference.md)
- [Save and Load](./guides/save-and-load.md)
- [6.1 to 6.2 Migration Guide](./guides/v6-2-migration-guide.md)
- [5.x to 6.0 Migration Reference](./guides/migration-guide.md)
- [Troubleshooting](./guides/troubleshooting.md)

Legacy 5.x documentation is preserved under `guides/v5/`; use the current guides for the 6.2 API.

## Troubleshooting quick checks

- Plugin enabled in **Project Settings → Plugins**.
- Default input actions installed.
- Active session registered with the host.
- Level surface/context and placed-object parent are assigned.
- A `Camera2D` exists and is enabled (2D), or `GridPositioner3D.camera` is assigned (3D).
- The level surface has painted tiles/cells.
- The entry you are looking for has a `PlacementProfile`, or it has no panel tab.
- Collision layers/masks match the targeting and validation setup.
- UI controls are not unintentionally consuming placement input.

## License

See `license.md` in this folder.
