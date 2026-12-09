# Grid Placement Lite starter (3D)

A ready-made 3D starter scene for the free Lite engine. It is a template,
not a paid feature: instance it into your project and it is already wired.

## Files

- `grid_lite_starter_3d.tscn` — authored scene: checkered `GridMap` arena,
  camera, lights, `GridPlacementHost`, `PlacementLevelContext`,
  `GridPositioner3D`, palette buttons and status label (themed by
  `res://addons/grid_placement/theme/grid_lite_theme.tres`).
- `grid_lite_starter.gd` — behaviour only: pointer input, block selection,
  preview/place/remove calls. Copy it onto your scene root or adapt it.
- `lite_bundle.tres` / `lite_catalog.tres` / `lite_session.tres` —
  `GridPlacementBundle` (3D), `PlacementCatalog`, `PlacementSession`.
- `entries/` + `blocks/` — Cube, Pillar, Slab `ScenePlacementEntry`
  resources and their `PackedScene` blocks.
- `assets/ground_mesh_library.tres` — two-colour ground tile library.

## Use

1. Enable **Project → Project Settings → Plugins → Grid Placement**.
2. In the FileSystem, open
   `addons/grid_placement/templates/lite/grid_lite_starter_3d.tscn`
   and press **F6** (or instance it, then run).

No node or resource wiring is needed: host, session, level context,
positioner, bundle, catalog and theme are prewired. To customise, instance
the scene into your project and edit the instance — or copy its scene and
resources into your project (same paths, no code change).

Controls: hover previews a cell, left-click places the selected block,
right-click removes the block on that cell, Cube/Pillar/Slab select the
block type.
