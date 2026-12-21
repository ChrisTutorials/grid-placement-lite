# Grid Placement Lite — Godot 4 2D & 3D Grid Building System

**Free Lite edition of [Grid Placement](https://christutorials.com/plugins/grid-placement/) (`v6.3.4`) for Godot 4.5–4.8 (2D & 3D).**

Give your players a runtime **build mode** without spending months writing raycast math, collision/support validation, and grid snapping from scratch — 100% readable GDScript with zero native binaries.

## Links, Demos & Full Edition

- **Plugin Overview & Playable Web Demos:** [Grid Placement on ChrisTutorials.com](https://christutorials.com/plugins/grid-placement/)
- **Setup Guides & GDScript API Reference:** [Grid Placement Docs](https://christutorials.com/docs/grid-placement/)
- **Lite vs. Full Feature Comparison:** [Grid Placement Lite vs. Full](https://christutorials.com/articles/grid-placement-lite-vs-full/)
- **Full Edition & Bundle Info:** [Get Grid Placement Full on ChrisTutorials.com](https://christutorials.com/plugins/grid-placement/) · [All-Plugins Bundle](https://christutorials.com/plugins/bundle/)

<p align="center">
  <img src="https://img.itch.zone/aW1nLzMwMjExMTU4LmdpZg==/original/uQog2C.gif" alt="Grid Placement for Godot 4: 3D house built piece by piece with live ghost previews" width="640">
</p>

<p align="center">
  <a href="https://christutorials.com/docs/grid-placement/"><strong>Public Guides &amp; API Docs</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://chris-tutorials.itch.io/grid-placement-godot#game_drop"><strong>Play 5 Free Browser Demos</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://chris-tutorials.itch.io/grid-placement-godot"><strong>Full Edition</strong></a> &nbsp;&middot;&nbsp;
  <a href="https://patreon.com/christutorials"><strong>Patreon Supporters</strong></a>
</p>

---

## What Grid Placement Does

- **Runtime player build mode:** Live valid/blocked ghost previews, grid snapping, multi-cell rotation, move/reposition, and demolish modes.
- **2D & 3D in one plugin:** Works with 2D `TileMapLayer` (square, isometric, hex, and side-scrolling platformer grids) and 3D `GridMap` modular building.
- **Validation & support rules:** Collision checks, tile/surface requirements, wall/face/roof-slope mount snapping, and structural support validation before committing placement.
- **Save/load hooks & clean signals:** Integrates with your own save format, currency/inventory system, or [Item Vault](https://christutorials.com/plugins/item-vault/) without locking you into a framework.
- **Battle-tested GDScript:** Backed by 4,400+ deterministic automated tests in the main repo covering rotation, edge-socket snapping, and rollback safety.

---

## Free Lite vs. Full Edition

This repository is an automated one-way release mirror of the verified **Free Lite** build from the main plugin repository.

| Feature | Free Lite (this repo) | Full Edition |
|---|---|---|
| Core 2D & 3D GDScript runtime (`addons/grid_placement/`) | Included | Included |
| Ghost previews, snapping, rotation, collision & validation rules | Included | Included |
| Starter templates & minimal Lite demo | Included | Included |
| Public guides & full API reference ([christutorials.com/docs/grid-placement/](https://christutorials.com/docs/grid-placement/)) | Included | Included |
| All 5 complete editable demo games (2D Top-Down, Isometric, Hex, Platformer, 3D Modular Building) | — | **Included** |
| Ready-made Build Mode UI, One-Click Editor Setup & full terrain brush/template suites | — | **Included** |
| Royalty-free commercial game license | Included | Included |

---

### Upgrade to Full

You can upgrade Grid Placement to Full in the same Godot project. Back up your project and close Godot. Replace `addons/grid_placement/` with the Full edition’s folder of the same name, then reopen Godot and let it reimport. Keep only one edition installed. See the [official Lite vs. Full guide](https://christutorials.com/articles/grid-placement-lite-vs-full/) for details.

## Quick Start

1. Download the latest zip from **[Releases](https://github.com/ChrisTutorials/grid-placement-lite/releases)** (or copy `addons/grid_placement/` from this repo) into your Godot 4.5–4.8 project's `addons/` folder.
2. Enable **Grid Placement** in **Project → Project Settings → Plugins**.
3. Follow the [Getting Started Guide](https://christutorials.com/docs/grid-placement/v6-3/guides/getting-started/) or the [3D Grid Placement Setup Guide](https://christutorials.com/articles/how-to-set-up-3d-grid-placement-in-godot/).

---

## When to Use vs. DIY

- **Grid Placement vs editor-only `TileMapLayer`:** Use [Grid Placement](https://github.com/ChrisTutorials/grid-placement-lite) when players place, rotate, move, or demolish objects on a 2D `TileMapLayer` or 3D `GridMap` grid at runtime, with ghost previews, placement validation, and save/load. Use Godot's built-in `TileMapLayer` and editor-authored tilemaps when levels are painted in the editor and you only need static tilemaps/auto-tiles, not runtime placement rules.
- **Calendar Time vs DIY timers:** Use [Calendar Time](https://github.com/ChrisTutorials/calendar-time-lite) when one shared game clock must drive custom calendars, seasons, event days, day/night cycles, crop/machine ageing across time skips, and save/load. A simple Godot `Timer` or hand-rolled countdown is enough when you only need a single cooldown, spawn delay, or time limit, with no calendar, season, ageing, or save-state requirements.
- **Item Vault vs DIY arrays:** Use [Item Vault](https://github.com/ChrisTutorials/item-vault-lite) when items must share one `ItemDefinition` model across inventories, stacks, pickups, weighted drop tables, versioned JSON saves, and the full edition's crafting and shop systems. A plain `Array` or `Dictionary` is enough when you only need a few fixed item counts in a prototype and do not need stacking rules, loot, shops, or save migration.

---

## Get the Full Edition or All 3 Godot 4 Plugins

<p align="center">
  <a href="https://itch.io/s/229154/godot-4-systems-bundle-building-inventory-calendar">
    <img src="https://christutorials.com/storefront/bundle/godot-4-plugin-bundle-card.png" width="680" alt="Godot 4 Plugin Bundle: All 3 plugins (Grid Placement, Calendar Time, Item Vault)">
  </a>
</p>

- **Full Grid Placement:** [chris-tutorials.itch.io/grid-placement-godot](https://chris-tutorials.itch.io/grid-placement-godot)
- **All 3 Godot 4 Plugins Bundle:** [Grid Placement + Calendar Time + Item Vault](https://itch.io/s/229154/godot-4-systems-bundle-building-inventory-calendar)
- **Related Lite repos:** [Calendar Time Lite](https://github.com/ChrisTutorials/calendar-time-lite) · [Item Vault Lite](https://github.com/ChrisTutorials/item-vault-lite)
- **Supporters (paid supporter tiers include download links on Patreon & YouTube Community Posts):** [Patreon](https://patreon.com/christutorials) · [YouTube Membership](https://www.youtube.com/c/ChrisTutorialsYT/join) ([Community Posts](https://www.youtube.com/@ChrisTutorialsYT/posts)) · [Ko-fi](https://ko-fi.com/christutorials)
