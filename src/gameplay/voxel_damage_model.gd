class_name VoxelDamageModel
extends RefCounted

## Deterministic hit points and tool profiles; no global engine time scale is used.
const MATERIAL_HEALTH := {
	1: 6.0,
	2: 4.0,
	3: 5.0,
	4: 3.0,
	5: 1.0,
	6: 2.0,
	7: 3.0,
	8: 6.0,
}
const TOOL_PROFILES := {
	"hand": {"damage": 1.0, "reach_m": 4.0, "cooldown_s": 0.45},
	"pickaxe": {"damage": 2.5, "reach_m": 6.0, "cooldown_s": 0.55},
	"hammer": {"damage": 2.0, "reach_m": 5.0, "cooldown_s": 0.35},
	"shovel": {"damage": 2.5, "reach_m": 4.5, "cooldown_s": 0.25},
}


static func health_for_material(material_id: int) -> float:
	return float(MATERIAL_HEALTH.get(material_id, 1.0))


static func profile(tool_id: String) -> Dictionary:
	if not TOOL_PROFILES.has(tool_id):
		return TOOL_PROFILES["hand"].duplicate(true)
	return TOOL_PROFILES[tool_id].duplicate(true)


static func damage_for_hit(material_id: int, tool_id: String) -> float:
	var tool_damage := float(profile(tool_id)["damage"])
	var multiplier := 1.0
	match tool_id:
		"pickaxe":
			if material_id == 1 or material_id == 2 or material_id == 3:
				multiplier = 1.5
			elif material_id == 4 or material_id == 6:
				multiplier = 0.6
		"hammer":
			if material_id == 1 or material_id == 3:
				multiplier = 1.5
		"shovel":
			if material_id == 6:
				multiplier = 2.0
			elif material_id == 1 or material_id == 3:
				multiplier = 0.5
	return tool_damage * multiplier


static func apply_hit(material_id: int, accumulated_damage: float, tool_id: String) -> Dictionary:
	if material_id <= 0 or material_id > VoxelRegionData.MAX_MATERIAL_ID:
		return {"ok": false, "error": "material cannot be damaged"}
	if not is_finite(accumulated_damage) or accumulated_damage < 0.0:
		return {"ok": false, "error": "damage state is invalid"}
	var maximum_health := health_for_material(material_id)
	var total_damage := accumulated_damage + damage_for_hit(material_id, tool_id)
	var remaining_health := maxf(0.0, maximum_health - total_damage)
	return {
		"ok": true,
		"maximum_health": maximum_health,
		"total_damage": total_damage,
		"remaining_health": remaining_health,
		"broken": remaining_health <= 0.0,
	}
