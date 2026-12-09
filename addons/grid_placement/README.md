# Grid Placement Lite 6.3.4

The free Grid Placement engine for Godot 4: 2D `TileMapLayer` and 3D `GridMap`
placement, targeting, validation, manipulation, sessions and persistence,
without the paid UI kit.

**Documentation:** https://christutorials.com/docs/grid-placement/
**Full version:** https://christutorials.com/plugins/grid-placement/

This README ships inside `addons/grid_placement` in the Lite package. It
describes what Lite includes and the shortest setup path.

## Requirements

- **Godot:** 4.5 or later
- **Language:** GDScript only; the plugin does not ship a C# port.
- **2D surface:** `TileMapLayer`
- **3D surface:** `GridMap`

## Install

1. Extract the zip into your Godot project root, so
   `res://addons/grid_placement/plugin.cfg` exists. The `demo/` folder is
   optional and can be deleted.
2. Open **Project → Project Settings → Plugins** and enable **Grid Placement**.
3. Restart the editor if Godot asks.

Lite installs to `addons/grid_placement/`, the same folder as the full edition,
so upgrading is an install over the top: no path change, no code change. Do not
install both at once.

## What Lite includes

- 2D placement on `TileMapLayer` and 3D placement on `GridMap`, GRID and SMOOTH.
- Targeting, previews, validation, placement rules and mounts.
- Sessions, services, the placement host, and scene-owned runtime wiring.
- Manipulation: move, rotate, demolish, and persistence.
- Logging and diagnostics.
- A starter UI theme at
  `addons/grid_placement/theme/grid_lite_theme.tres`.

## What the full edition adds

| What | Lite | Full | Why upgrade |
| --- | --- | --- | --- |
| Placement engine, sessions, persistence | Included | Same engine | Nothing — identical |
| UI kit: panel, scene-entry views, terrain palette, mode bar, action log, target informer | Build your own buttons | Ships ready-made | Days of UI work saved |
| Editor setup actions (`Setup Scene`, `Setup UI`) | Absent | One-click | No hand-authoring the rig |
| UI icon set | None | Included | Matching toolbar icons |
| Example scenes | This demo | Full demo set | More starting points |
| Written guides | This README, `INTEGRATION.md` | Full guide set | Deeper reference |

## Set up in minutes

Instance `addons/grid_placement/templates/lite/grid_lite_starter_3d.tscn`
into your scene and run it: host, session, level context, positioner,
bundle/catalog/session, ground library and theme are already wired
(`lite_bundle.tres`, `lite_catalog.tres`, `lite_session.tres`). The
step-by-step hand-built version lives in `demo/lite/QUICKSTART.md` (§3) with
the full check in `templates/lite/README.md`.

## Starter UI theme

`addons/grid_placement/theme/grid_lite_theme.tres` is a self-contained Theme
(the project's warm-earth UI theme with paid variations pruned). It styles
`Label`, `Button`, panels and popups and defines `Status`, `HelpTitle` and
`SmallButton` variations for `theme_type_variation`. Assign it to a `Control`
ancestor. It uses the project's default font and ships no font files.

## Optional demo

`demo/lite/main.tscn` is a complete 3D GridMap placement demo that runs with
only this addon: an authored arena, three primitive block types, a ghost
preview, left-click place and right-click remove. Open it and press **F6**.

The demo is optional. It uses no paid UI, and you can delete `demo/` without
affecting the addon. Start with `demo/lite/QUICKSTART.md` for the step-by-step
setup or `demo/lite/README.md` for what it proves.

## License

See `license.md`.
