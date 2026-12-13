# Application completion roadmap

The project started as a Godot bootstrap plus an offline geodata importer. M1 and M2 are implemented, and an initial M3 entity/vehicle vertical slice now includes bounded imported-world resident navigation. Local validation used a Godot 4.7.2 headless-focused source build without the Voxel Tools module or release template. The GitHub Actions run for commit `8b59563` then compiled the pinned Godot + Voxel Tools editor and release template, passed clean import, both world smoke scripts, GdUnit on Godot 4.6.3 and 4.7.2, formatting/lint, and Python geodata tests ([run](https://github.com/AndrexTheDev/Berlin-Underground-Voxel-Edition/actions/runs/48906695157)). A one-off Linux/X11 release export using a temporary preset and separate PCK also passed: the packaged demo BUVX files matched their source bytes, and a temporary exported-world smoke scene loaded the demo world. Maintained export presets for supported targets, cross-version/clean-install export validation, and desktop UX remain open. This document defines what “the full application” means and prevents a menu, scene, or mock API from being counted as a completed system.

## Delivery rules

- Ship a playable, testable vertical slice at every milestone; no feature is marked complete while its runtime path is a stub.
- Keep the compatibility renderer and CPU-only import path as the supported baseline until a measured target change is approved.
- Preserve the offline, licensed geodata pipeline. Never bundle provider data without its license and attribution.
- Test parsers and simulation rules headlessly; reserve engine-level and device-level claims for an actual Godot build/run.
- Do not claim a performance target until a populated representative world is profiled on the target hardware.

## Milestones and acceptance criteria

### M0 — Project and data foundation (partially complete)

- Godot project boots and imports headlessly on the supported engine versions.
- Offline OSM/DGM1/LoD2/static-GTFS fixtures produce BUVX v1 regions, regional transit sidecars, and attribution manifests.
- BUVX writer and reader agree on dimensions, axis/order, materials, compression, and CRC.
- Remaining gates: real licensed sample-data import, importer error-path coverage, and reproducible export validation.

### M1 — Playable voxel-world vertical slice (implementation, custom-engine headless acceptance, and one-off Linux export payload check passed; desktop/reproducible export gates pending)

- Implemented in the working tree: first-run menu, reproducible synthetic BUVX region, index/path/header/CRC checks, UTM region recentering, radius-based streaming, exposed-face per-material mesh and static collision, safe spawn search, finite-map boundaries/fall recovery, first-person movement/look/jump/sprint, break/place raycasts, and versioned `user://` edit persistence.
- Save identity is tied to `world_id`; generated imports fingerprint BUVX payload CRCs and static transit sidecars. Invalid or incompatible saves are preserved and disable edits for that session instead of being overwritten.
- Headless GdUnit coverage has been added for settings/scenes, index validation, coordinate mapping, region mesh/spawn/edit bounds, and save-store round-trips. Python tests cover the shared procedural BUVX writer. `scripts/smoke_test_demo.gd` exercises scene startup, spawn, mesh/collision, an edit, and save reload in the custom-engine build.
- Verified locally with a source-compiled Godot 4.7.2 headless editor: project import and `scripts/smoke_test_demo.gd` pass. The GitHub Actions run for commit `8b59563` built the pinned Godot + Voxel Tools editor and release template, then passed clean import, `scripts/smoke_test_demo.gd`, `scripts/smoke_test_imported_navigation.gd`, the custom-engine GdUnit suite, and the official 4.6.3/4.7.2 GdUnit matrix. Across 18 suites the local aggregate was 60/60; the CI job completed successfully. A temporary Linux/X11 release preset exported a binary plus sidecar PCK in an earlier check; the demo JSON/BUVX files were verified byte-for-byte in that PCK, and a temporary exported-world smoke scene loaded the world and a brick voxel. This is not a desktop UX or supported-target export claim. Remaining gates: desktop input/UX smoke test and maintained export presets with clean-install/cross-version validation.

### M2 — Core sandbox gameplay (implementation and custom-engine headless acceptance passed; interactive loop pending)

- Added stable item definitions, a 24-slot inventory with a 100 kg limit, stack validation, a starter kit, and a bounded gameplay save separate from M1 voxel edits. Gameplay save schema v1 validates inventory/time; schema v0 item-count maps migrate without discarding items, and corrupt/foreign saves are preserved rather than overwritten.
- Added five data-driven workbench recipes. Crafting runs against a draft inventory and commits only when ingredients and output capacity are valid; the HUD exposes the nearby-workbench recipe panel and inventory slots.
- Mining now has deterministic material health and hand/pickaxe/hammer/shovel profiles for damage, affinity, reach, and cooldown. Successful breaks award configured drops; placement consumes the selected block and refunds it if the world edit fails. A player-placeable workbench is a runtime material reserved as ID 8.
- Added an in-world clock with day/night lighting, pause, five time scales, and periodic persistence. Logical time changes do not modify `Engine.time_scale` or the 60 Hz physics tick.
- GdUnit coverage for inventory conservation, crafting rollback, damage profiles, clock behavior, gameplay-save migration, and workbench lookup passed in the earlier 60/60 locally compiled Godot 4.7.2 headless run. The smoke test verifies starter inventory/clock, live workbench placement/discovery/removal, voxel edits, and save reload. Remaining M2 gate: exercise mining, placement, crafting UI, clock controls, save/restart, and error recovery with real desktop input.

### M3 — Entities and vehicles (initial slice implemented; full milestone in progress)

- Implemented: a stable entity registry with bounded capacity and tree-lifecycle cleanup; resident NPC identity; validated, bounded daily schedules for idle/rest/work/wander/social activities; and an idle fallback when safe navigation is unavailable. The procedural demo retains its small hand-authored street nav patch and two-point patrol route. For imported worlds, the resident builds a voxel-column patch centered on a dry connected spawn surface, with an 18-cell radius and at most 37×37 candidate cells. Compatible walkable cells are stitched across indexed adjacent regions (up to the bounded neighborhood), every indexed region intersecting the patch is pinned, and committed voxel edits trigger a route rebuild. The patch excludes water, solid headroom obstructions, and excessive height changes; unbuildable patches/spawns use a safe idle fallback.
- Implemented: a demo vehicle with F-key enter/exit, WASD driving, collision, driver/camera/input handoff, safe exit marker, and stable identity.
- Implemented: proximity-bounded marker transitions between stable exterior, courtyard, backroom, and standalone-kiosk IDs; the nearest configured doorway is selected, and player position, camera pitch, and space identity round-trip in the per-world entity save. The courtyard/backroom geometry remains in the original building, while a separate synthetic kiosk building elsewhere in the demo region adds a third interior-space identity; all are geometry in the same generated BUVX region, not separately streamed scenes or maps. Legacy player entries without `space_id` default safely to the exterior. Entity registrations now survive same-frame reparenting, and seated drivers are omitted from saves rather than restored as detached passengers.
- Implemented: versioned, per-world player/NPC/vehicle persistence with entity-count and serialized-size bounds, atomic replacement, and backup recovery.
- Headless acceptance passed for the previous slice in this workspace: dedicated registry/schedule/vehicle/save-store, bounded demo/imported voxel navigation, and interior-transition unit coverage; `scripts/smoke_test_demo.gd` checks NPC registration/safe spawn and street-route movement, courtyard/backroom/kiosk transitions and save/restore, nearest-doorway selection, player grounding, wall/floor/doorway collision rays, and bidirectional physical passage of the player's `CharacterBody3D` through the backroom and kiosk doorways with `move_and_collide`, plus vehicle handoff, entity persistence, and edit persistence. The current imported-world smoke fixture uses two adjacent BUVX regions and checks patch construction across the seam, region pinning, route rebuilding after a saved voxel edit, and NPC traversal into the neighbor region. This checks headless behavior and collision traversal, not keyboard-driven movement.
- Still open: real desktop testing of the schedule/route/space/vehicle controls and keyboard movement/collision; longer-range pathfinding and broader NPC/navmesh behavior beyond the bounded cross-region resident patch; further interiors and scene streaming beyond this single generated region; ropes/destruction with bounded physics and teardown; and the broader lifecycle/transition acceptance. Do not treat the passing headless slice as completion of M3.

### M4 — Multiplayer and authority (not started)

- Host/join/leave UX, connection validation/timeouts, player spawn, and disconnect cleanup.
- Server-authoritative edits, inventory, damage, crafting, and entity ownership; clients send intent, never trusted world mutations.
- Interest management follows streamed regions; snapshots/deltas are versioned and late joiners receive a coherent state.
- Acceptance: automated local host/client integration tests cover two peers, invalid messages, edit conflict ordering, late join, and clean disconnect.

### M5 — Release readiness (not started)

- Input remapping, accessibility/display/audio settings, save slots, migration and recovery flows, content/attribution notices, and export presets for supported targets.
- Representative licensed data is imported end-to-end; region size, memory, load time, and frame time are measured and budgets documented.
- CI includes lint/static checks, all headless tests, custom-engine build/import/integration, and failure summaries. A release checklist covers clean install, upgrade, and corrupted data.
- Acceptance: publishable build starts without editor-only files, records diagnostics, and meets explicitly stated device budgets on an actual target device.

## Current execution order

1. The importer/BUVX, project settings, CI, and coverage audit is complete; retain the existing worktree.
2. M1/M2 and the initial M3 entity/vehicle slice pass custom-engine headless import, the prior GdUnit suite, bundled-world smoke, and imported-world-navigation smoke. The active-branch two-region route/edit/seam-crossing smoke and full validation are now green in GitHub Actions run [49134099560](https://github.com/AndrexTheDev/Berlin-Underground-Voxel-Edition/actions/runs/49134099560).
3. The one-off Linux/X11 export has verified `.buvx` packaging and runtime loading; close M1/M2/M3 desktop acceptance, then add maintained export presets and validate clean installs/cross-version targets without conflating those claims with headless evidence.
4. The demo street patrol, bounded cross-region imported-world resident patch, and courtyard/backroom/kiosk transitions pass headless checks, including bidirectional player-capsule collision traversal of both physical doorways; the standalone kiosk extends the generated geometry beyond the original demo building. Exercise the schedule, keyboard-driven movement, G-key doorway selection, and vehicle collision/controls interactively; extend pathfinding beyond the current 18-cell resident patch and add further interior/scene-streaming support; then implement/test bounded destruction/rope teardown.
5. Proceed to M4 authority/networking and M5 release readiness after the entity/world contracts are stable; report licensed-data and target-device gates that cannot be completed in this environment.
