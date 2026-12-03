# Grid Placement Integration Guide

This file is shipped with `addons/grid_placement`. It is the shortest reliable
onboarding path for a human or coding agent integrating the plugin without
editing addon internals.

## Supported shape

Use this runtime composition for a 2D integration:

```text
GridPlacementHost       runtime input and dispatch coordinator
PlacementSession        per-player placement state; owns the placer
PlacementLevelContext   target TileMapLayer/GridMap + objects_parent
GridPositioner2D        current target-cell cursor (+ optional placer_root)
Camera2D                the camera 2D pointer projection goes through
```

No `PlacementOwner` node is part of a new setup. A legacy 6.2 scene that still
has one keeps working; `GridPositioner2D/3D.placer_root` (or
`PlacementSession.set_placer_root()`) is the current way to name an actor, and
leaving it empty is the supported actor-free shape.

## The public setup path

This is the customer path, and the two editor actions do the wiring:

1. Extract `plugin.tar.gz` so `addons/grid_placement/` sits in the project root,
   enable **Project → Project Settings → Plugins → Grid Placement**, and run
   **Project → Tools → Grid Placement/Setup Default Input Actions** (restart the
   editor when it created actions).
2. **Project → Tools → Grid Placement/Setup Scene**, then pick the scene type.
   That builds the rig above and writes `session_*.tres`, `catalog_*.tres` and
   `bundle_*.tres` beside the scene (or in `res://grid_placement/` when the
   scene is unsaved, which the report states).
3. **Project → Tools → Grid Placement/Setup UI** adds the starter panel. It
   needs `templates.tar.gz` extracted to `templates/grid_placement_templates/`;
   without it the report names that archive and says the setup is incomplete.
   A custom panel can skip this action.
4. Add your level surface content (TileSet tiles or GridMap cells + MeshLibrary)
   and one entry (`ScenePlacementEntry` with `packed_scene` and a
   `PlacementProfile`) to the session catalog.
5. **Project → Tools → Grid Placement/Validate Current Scene Setup** reports
   `Rig configured`, `Available workflows`, `Ready to place` and one next step,
   then the individual `[ERROR]` / `[OPTIONAL]` diagnostics. Fix every `[ERROR]`
   before debugging placement behavior.

Hand wiring (no Setup Scene) is the advanced path for controller-owned
sessions: add `GridPlacementHost`, `PlacementSession`, `PlacementLevelContext`,
`GridPositioner2D`, a `Camera2D`, then call `configure()`,
`register_session()`, `bind_scene_consumers()` and `watch_scene_consumers()`
from that controller with `auto_configure` off.

Background reading:

- [Getting Started (6.3)](./guides/v6-3/getting-started.md) — this path, step by
  step, with the failure modes.
- [Placer Ownership](./guides/v6-3/placer-ownership.md) and
  [Actor-Free Placement](./guides/v6-3/actor-free-placement.md).
- Published guide set for the shipped release:
  https://christutorials.com/docs/grid-placement/v6-2/guides/getting-started/

The editor validator reports required wiring separately from optional starter
UI and level content. It only inspects the edited scene and never changes it.

## Ownership

Grid Placement is authoritative for placement mechanics, not for the consuming
game's simulation. It decides placement-session state, candidate transforms and
placement validity. The consuming game remains authoritative for gameplay
entities and consequences such as resources, construction, ownership,
persistence and destruction.

### Simple path (plugin instantiates)

Leave instantiation to Grid Placement: the plugin creates committed scenes,
records placement identity and occupancy, and emits results. The game observes
`PlacementReport`/lifecycle results and updates its own state in response.

### External authority path (game instantiates/owns)

The game keeps its own authoritative entity model and uses Grid Placement as
the placement UX/rules layer. Read the stable `PlacementLifecycleResult`
(`attempt_id`, `placed_instance_id`, opaque `correlation_context`); the
game's own entity ID can live in its own save or a side table keyed by the
plugin placement ID, and presentation can be created or updated from game
state. Move/demolish use the
same boundary: `ManipulationState.pre_move` / `pre_demolish` are veto windows,
and consequences run after `FINISHED` through `Refunder.on_demolish_confirmed`.

## Check setup from code

Use the session already assigned to the host. The issue list gives a short
pass/fail check; the diagnostic string explains what to fix:

```gdscript
func check_setup(session: PlacementSession) -> bool:
    var valid := PlacementConfigurationValidator.validate_editor(session, false)
    if not valid:
        push_error(PlacementConfigurationValidator.editor_diagnostic(session))
    return valid
```

Use `get_editor_issues(session)` when you need the individual messages.
`validate_editor(session, false)` returns a boolean without logging.
`PlacementReport` carries the result of plugin-created placement actions; do not
copy placement rules into UI code.

To check the public addon archive from the repository root, build it and load it
in a clean Godot project:

```bash
# Replace this example path with a writable output path.
bash scripts/release/build_public_plugin_archive.sh /path/to/grid-placement-plugin.tar.gz
```

Copy the archive's `addons/grid_placement` folder into the clean project, enable
`res://addons/grid_placement/plugin.cfg`, and run the scene validator. The
plugin should work without the repository's demos, tests, or development tools.

## Verification checklist

- `plugin.cfg` is enabled in the target project.
- Default input actions exist and have bindings.
- `PlacementLevelContext.target_map` (2D) or `target_map_3d` (3D), plus `objects_parent`, are assigned.
- `GridPlacementHost.session` is assigned with `auto_configure` enabled, or a controller configures and registers the host.
- A `Camera2D` is present and enabled (2D), or `GridPositioner3D.camera` is assigned (3D).
- The level surface has painted tiles/cells: an empty surface refuses every placement.
- `ScenePlacementEntry.packed_scene` is set and at least one `PlacementProfile` is listed, or the entry has no panel tab.
- `GridPositioner2D.session` is assigned for 2D; use `GridPositioner3D.session` for 3D.
- The current-scene validator reports `Ready to place: yes`.
- A test placement succeeds before adding optional systems.

Use the editor menu for scene-specific diagnostics; use
`PlacementConfigurationValidator` for deterministic scripted diagnostics.
