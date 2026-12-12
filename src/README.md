# Runtime modules and ownership

M1 and M2 are implemented, and the initial M3 entity/vehicle slice is implemented in the working tree. Custom Godot 4.7.2 headless import, the playable-world smoke test, and GdUnit4 (54/54 cases across 17 suites) pass; desktop input/UX and clean release-export acceptance remain pending. Keep new systems inside their owners and keep file/simulation contracts independently testable.

- `core/input_actions.gd` — default first-person control bindings.
- `core/world_launch_config.gd` — transfers the selected demo/imported index path between menu and world scenes.
- `core/world_session.gd` — coordinates world/player/NPC/vehicle startup, loads and autosaves gameplay/entity state, and drives day/night lighting.
- `world/voxel/voxel_region_data.gd` — bounded BUVX v1 decode/CRC/addressing.
- `world/voxel/voxel_world_data.gd` — region-index validation, safe path resolution, metadata checks, and UTM recentering.
- `world/voxel/voxel_region.gd` — mutable voxel storage, exposed-face material mesh, static collision, safe spawn selection, and vertical edit bounds.
- `world/voxel/voxel_world.gd` — region streaming, finite-world boundaries, local edit authority, and save integration.
- `world/voxel/voxel_edit_store.gd` — versioned bounded voxel-edit persistence below `user://`.
- `entities/player_controller.gd` — CharacterBody3D movement, look, jump, sprint, and pointer capture.
- `entities/entity_registry.gd`, `npc_schedule.gd`, `npc_agent.gd`, `demo_navigation_route.gd`, `interior_transition_router.gd`, `world_space_ids.gd`, `vehicle_controller.gd` — stable entity lifecycle, bounded patrol, proximity-based courtyard/backroom doorway transitions with persistent space identity, and vehicle handoff/driving. The backroom is built as a partitioned room in the generated demo voxel region; transitions remain in the same world and do not load another scene.
- `gameplay/item_catalog.gd`, `inventory_state.gd`, `recipe_book.gd`, `crafting_service.gd` — stable item definitions, inventory limits, recipes, and transactional crafting.
- `gameplay/voxel_damage_model.gd`, `voxel_interactor.gd` — tool profiles, accumulated mining damage, harvest drops, workbench use, and inventory-costed placement.
- `gameplay/world_clock.gd`, `gameplay/gameplay_save_store.gd`, `gameplay/world_entity_save_store.gd` — deterministic time, gameplay-save migration, and bounded versioned per-world entity persistence.
- `ui/main_menu.gd`, `ui/game_hud.gd` — first-run menu, inventory and recipe panels, clock/tool feedback, and recoverable world messages.

Still open per `docs/application-roadmap.md`: interactive M1/M2/M3 acceptance, clean release exports, transit runtime, imported-world NPC navigation and vehicle playtesting, additional interiors/transitions, ropes/destruction, multiplayer/replication, settings/accessibility, real-data validation, and target-hardware performance budgets. The `physics/` and `network/` directories and portions of `entities/` remain planned boundaries, not implemented features.
