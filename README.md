# Grid Placement Lite — Godot 4 2D & 3D Grid Building System

**Free Lite edition of [Grid Placement](https://christutorials.com/plugins/grid-placement/?utm_source=github&utm_medium=readme) (`v6.3.4`) for Godot 4.5–4.8 (verified on Godot 4.8) — 2D & 3D, pure GDScript source.**

Give your players a runtime **build mode** without spending months writing raycast math, collision/support validation, and grid snapping from scratch — 100% readable pure GDScript source with zero native binaries.

<p align="center">
  <img src="https://img.itch.zone/aW1nLzMwMjExMTU4LmdpZg==/original/uQog2C.gif" alt="Grid Placement for Godot 4: 3D house built piece by piece with live ghost previews" width="640">
</p>

<p align="center">
  <a href="https://christutorials.com/docs/grid-placement/?utm_source=github&utm_medium=readme"><strong>Public Guides &amp; API Docs</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://chris-tutorials.itch.io/grid-placement-godot#game_drop"><strong>Play 5 Free Browser Demos</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://chris-tutorials.itch.io/grid-placement-godot"><strong>Full Edition on itch.io</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://www.patreon.com/christutorials"><strong>Patreon Creator Pro</strong></a>
</p>

---

## What Grid Placement Does

- **Runtime player build mode:** Live valid/blocked ghost previews, grid snapping, multi-cell rotation, move/reposition, and demolish modes.
- **2D & 3D in one plugin:** Works with 2D `TileMapLayer` (square, isometric, hex, and side-scrolling platformer grids) and 3D `GridMap` modular building.
- **Validation & support rules:** Collision checks, tile/surface requirements, wall/face/roof-slope mount snapping, and structural support validation before committing placement.
- **Save/load hooks & clean signals:** Integrates with your own save format, currency/inventory system, or [Item Vault](https://christutorials.com/plugins/item-vault/?utm_source=github&utm_medium=readme) without locking you into a framework.
- **Battle-tested pure GDScript source:** Verified on Godot 4.5–4.8 (including Godot 4.8) and backed by 4,400+ deterministic automated tests in the main repo covering rotation, edge-socket snapping, and rollback safety.

---

## When to Use Grid Placement vs. Built-in TileMapLayer / GridMap

Godot's built-in `TileMapLayer` (2D) and `GridMap` (3D) are designed for **editor-time level authoring**—painting static terrain, auto-tiling, and baking environments. **Grid Placement** sits on top of them to provide the **in-game player building layer** that built-in nodes do not include out of the box:

- **Use built-in `TileMapLayer` / `GridMap` alone** when only developers place tiles in the Godot editor and players never construct, move, rotate, or demolish structures during gameplay.
- **Use Grid Placement** when players need a runtime build mode with live valid/invalid ghost previews, multi-cell footprint collision checks, surface/support/stacking validation rules, wall/face/roof-slope snapping, move/demolish actions, and clean save/load signals across 2D or 3D grids.

For a deeper architectural breakdown across Godot 4 grid-building approaches, see [Grid Building Plugins for Godot 4 Compared](https://christutorials.com/articles/grid-building-plugins-godot-4-compared/?utm_source=github&utm_medium=readme).

---

## Free Lite vs. Full Paid Edition

This repository is an automated one-way release mirror of the verified **Free Lite** build from the main plugin repository.

| Feature | Free Lite (this repo) | Full Paid Edition |
|---|---|---|
| Core 2D & 3D pure GDScript runtime (`addons/grid_placement/`) | Included | Included |
| Ghost previews, snapping, rotation, collision & validation rules | Included | Included |
| Starter templates & minimal Lite demo | Included | Included |
| Public guides & full API reference ([christutorials.com/docs/grid-placement/](https://christutorials.com/docs/grid-placement/?utm_source=github&utm_medium=readme)) | Included | Included |
| All 5 complete editable demo games (2D Top-Down, Isometric, Hex, Platformer, 3D Modular Building) | — | **Included** |
| Ready-made Build Mode UI, One-Click Editor Setup & full terrain brush/template suites | — | **Included** |
| Royalty-free commercial game license | Included | Included |

---

## Quick Start

1. Download the latest zip from **[Releases](https://github.com/ChrisTutorials/grid-placement-lite/releases)** (or copy `addons/grid_placement/` from this repo) into your Godot 4.5–4.8 project's `addons/` folder.
2. Enable **Grid Placement** in **Project → Project Settings → Plugins**.
3. Follow the [Getting Started Guide](https://christutorials.com/docs/grid-placement/v6-3/guides/getting-started/?utm_source=github&utm_medium=readme) or the [3D Grid Placement Setup Guide](https://christutorials.com/articles/how-to-set-up-3d-grid-placement-in-godot/?utm_source=github&utm_medium=readme).

---

## FAQ

**Does Grid Placement replace Godot's `TileMapLayer` or `GridMap` auto-tiling?**
No. `TileMapLayer` and `GridMap` remain your underlying grid/rendering nodes and editor auto-tile tools. Grid Placement adds runtime 2D and 3D player placement, ghost previews, rotation, move/demolish modes, and validation rules on top of them.

**Does it support stacking, multi-cell footprints, and custom placement rules?**
Yes. You can define multi-cell footprints, collision/overlap checks, required tile or surface types, wall/face/roof-slope socket snapping, and structural support or stacking rules before a placement is committed.

**Which Godot versions are supported, and does it require C# or GDExtension?**
Grid Placement (`v6.3.4`) supports **Godot 4.5–4.8 (verified on Godot 4.8)** and ships as **100% pure GDScript source** with zero native binaries, C# dependencies, or GDExtension builds.

**Can I ship a commercial game with the Free Lite or Full Edition?**
Yes. Both the Free Lite edition in this repository and the Full Paid Edition on itch.io include a royalty-free commercial game license.

---

## Complete Godot 4 Systems Suite (Free Lite Editions)

All three Godot 4 systems share clean signal-driven pure GDScript architecture and work independently or together:

| Plugin | Free Lite Repo (GitHub) | Plugin Page & Docs | Full Edition (itch.io) |
|---|---|---|---|
| **Grid Placement** (2D & 3D Building) | [grid-placement-lite](https://github.com/ChrisTutorials/grid-placement-lite) | [Plugin Page](https://christutorials.com/plugins/grid-placement/?utm_source=github&utm_medium=readme) · [Comparison](https://christutorials.com/articles/grid-building-plugins-godot-4-compared/?utm_source=github&utm_medium=readme) | [itch.io](https://chris-tutorials.itch.io/grid-placement-godot) |
| **Calendar Time** (Time, Seasons & Schedules) | [calendar-time-lite](https://github.com/ChrisTutorials/calendar-time-lite) | [Plugin Page](https://christutorials.com/plugins/calendar-time/?utm_source=github&utm_medium=readme) | [itch.io](https://chris-tutorials.itch.io/calendar-time-godot) |
| **Item Vault** (Inventory, Containers & Loot) | [item-vault-lite](https://github.com/ChrisTutorials/item-vault-lite) | [Plugin Page](https://christutorials.com/plugins/item-vault/?utm_source=github&utm_medium=readme) | [itch.io](https://chris-tutorials.itch.io/item-vault-godot) |

---

## Get the Full Edition or the Evergreen 3-Plugin Bundle

<p align="center">
  <a href="https://itch.io/s/229154/godot-4-systems-bundle-building-inventory-calendar">
    <img src="https://christutorials.com/storefront/bundle/godot-4-plugin-bundle-card.png" width="680" alt="Godot 4 Systems Bundle: Grid Placement, Calendar Time, and Item Vault on itch.io">
  </a>
</p>

- **Full Grid Placement on itch.io:** [chris-tutorials.itch.io/grid-placement-godot](https://chris-tutorials.itch.io/grid-placement-godot) — check itch.io for current pricing and seasonal sales.
- **Evergreen 3-Plugin Bundle (Grid Placement + Calendar Time + Item Vault):** [itch.io/s/229154/godot-4-systems-bundle-building-inventory-calendar](https://itch.io/s/229154/godot-4-systems-bundle-building-inventory-calendar)
- **Patreon Creator Pro & Supporters (includes all 3 plugins; paid supporter tiers include download links on Patreon & YouTube Community Posts):** [Patreon Creator Pro](https://www.patreon.com/christutorials) · [YouTube Membership](https://www.youtube.com/c/ChrisTutorialsYT/join) ([Community Posts](https://www.youtube.com/@ChrisTutorialsYT/posts)) · [Ko-fi](https://ko-fi.com/christutorials)
