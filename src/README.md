# Runtime module layout

Phase 1 creates the project/module boundaries without shipping placeholder gameplay code. The intended ownership is:

- `core/` — application lifecycle, shared configuration, and feature registration.
- `world/` — voxel terrain, geodata regions, streaming, and water.
- `gameplay/` — interaction tools, weapons, inventory, and time dilation.
- `physics/` — Jolt-facing helpers, ropes, destruction, and rigid-body utilities.
- `entities/` — player, NPC, vehicle, and interior entity logic.
- `network/` — host authority, replication, and interest management.
- `ui/` — menus, HUD, wardrobe, and workbench interfaces.

Keep systems data-driven and independently testable. Phase 1 contains no gameplay implementation yet.
