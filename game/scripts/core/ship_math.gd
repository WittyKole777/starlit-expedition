extends RefCounted
## 飞船数值：主属性、功耗、采集倍率、CP。全部为纯计算，不修改状态。

var cfg

func _init(config) -> void:
	cfg = config


func _q_bp(inst: Dictionary) -> int:
	return cfg.quality_bp(str(inst.get("quality", "WHITE")))


func _lv_bp(inst: Dictionary) -> int:
	# 每级 +60% 基础属性（原 +25%）：原曲线下战力线性过缓，推到 Z1 Boss 需 20+ 天。
	return 10000 + 6000 * (int(inst.get("level", 1)) - 1)


func _pow_bp(inst: Dictionary) -> int:
	return 10000 + 1000 * (int(inst.get("level", 1)) - 1)


func _affix_sum(inst: Dictionary, stat: String, context: String, skip_conditional: bool = true, enemy_tags: Array = []) -> int:
	var total := 0
	for a in inst.get("rolled_affixes", []):
		var ad: Dictionary = cfg.affix_of(str(a.get("affix_id", "")))
		if ad.is_empty():
			continue
		if str(ad.get("target_stat", "")) != stat:
			continue
		if str(ad.get("context", "BOTH")) == "ONLINE" and context == "OFFLINE":
			continue
		var cond: Dictionary = ad.get("condition", {})
		if not cond.is_empty():
			if skip_conditional:
				continue
			var tag := str(cond.get("enemy_tag", ""))
			if tag == "" or not enemy_tags.has(tag):
				continue
		total += int(a.get("final_value", 0))
	return total


func power_down_bp(inst: Dictionary) -> int:
	var total := 0
	for a in inst.get("rolled_affixes", []):
		var ad: Dictionary = cfg.affix_of(str(a.get("affix_id", "")))
		if ad.is_empty():
			continue
		if str(ad.get("target_stat", "")) == "POWER_DOWN":
			total += int(a.get("final_value", 0))
	return mini(total, 4000)


## 单件最终功耗：中间不取整，最后 ceil 一次。
func final_power(inst: Dictionary) -> int:
	var m: Dictionary = cfg.module_of(str(inst.get("module_id", "")))
	if m.is_empty():
		return 0
	var raw := float(m.get("base_power", 0)) * float(_q_bp(inst)) / 10000.0 * float(_pow_bp(inst)) / 10000.0
	var after := raw * float(10000 - power_down_bp(inst)) / 10000.0
	return int(ceil(after))


## 主属性：base × 品质 × 等级 × (1 + 对应词条)。BP 类返回 bp 值（800 = 8%）。
func main_value(inst: Dictionary, context: String = "ONLINE", enemy_tags: Array = []) -> float:
	var m: Dictionary = cfg.module_of(str(inst.get("module_id", "")))
	if m.is_empty():
		return 0.0
	var base := float(m.get("base_value", 0)) * float(_q_bp(inst)) / 10000.0 * float(_lv_bp(inst)) / 10000.0
	var stat := str(m.get("main_stat", ""))
	var uncond := enemy_tags.is_empty()
	var bonus := 0
	match stat:
		"DPS": bonus = _affix_sum(inst, "DPS", context, uncond, enemy_tags)
		"EHP": bonus = _affix_sum(inst, "EHP", context, uncond, enemy_tags)
		"SHIELD_HP": bonus = _affix_sum(inst, "EHP", context, uncond, enemy_tags)
		"PROPULSION": bonus = _affix_sum(inst, "PROPULSION", context, uncond, enemy_tags)
		"GLOBAL_BP": bonus = _affix_sum(inst, "GLOBAL_BP", context, uncond, enemy_tags)
		_:
			bonus = 0
	return base * (1.0 + float(bonus) / 10000.0)


func equipped(state: Dictionary) -> Array:
	var out: Array = []
	var inv: Dictionary = state.get("inventory_index", {})
	for slot in state.get("slots", []):
		if not bool(slot.get("unlocked", false)):
			continue
		var iid := str(slot.get("module_instance_id", ""))
		if iid == "":
			continue
		if inv.has(iid):
			out.append(inv[iid])
	return out


## 采集倍率：同模块先合并（主属性 + 词条），模块之间连乘。
func gather_factors(state: Dictionary, context: String) -> Dictionary:
	var factors := {"alloy": 1.0, "energy": 1.0, "data": 1.0}
	for inst in equipped(state):
		var m: Dictionary = cfg.module_of(str(inst.get("module_id", "")))
		if m.is_empty():
			continue
		var res := str(m.get("resource_type", ""))
		if res == "" or str(m.get("main_stat", "")) != "OUTPUT_BP":
			continue
		var bonus := main_value(inst, context)  # 已是 bp
		bonus += float(_affix_sum(inst, "RESOURCE_OUTPUT", context, false))
		factors[res] = float(factors[res]) * (1.0 + bonus / 10000.0)
	return factors


func cargo_capacity(state: Dictionary) -> Dictionary:
	var cap := {"alloy": 5000, "energy": 2500, "data": 1000}
	for inst in equipped(state):
		var m: Dictionary = cfg.module_of(str(inst.get("module_id", "")))
		if str(m.get("module_type", "")) != "CARGO":
			continue
		var add := main_value(inst)  # 250 × 品质 × 等级
		add += float(_affix_sum(inst, "CARGO_FLAT", "ONLINE", false))
		for k in cap.keys():
			cap[k] = int(cap[k] + add)
	return cap


func reactor_output(state: Dictionary) -> int:
	var lv := int(state.get("reactor_level", 0))
	return 50 + 20 * clampi(lv, 0, 5)


func total_power(state: Dictionary) -> int:
	var sum := 0
	for inst in equipped(state):
		sum += final_power(inst)
	return sum


func has_weapon(state: Dictionary) -> bool:
	for inst in equipped(state):
		if str(cfg.module_of(str(inst.get("module_id", ""))).get("module_type", "")) == "WEAPON":
			return true
	return false


func has_engine(state: Dictionary) -> bool:
	for inst in equipped(state):
		if str(cfg.module_of(str(inst.get("module_id", ""))).get("module_type", "")) == "ENGINE":
			return true
	return false


## 全船派生结果。CP = (武器 + 防御 + 0.3×推进 + 0.3×采集 + 核心固定) × 核心倍率。
func derived(state: Dictionary) -> Dictionary:
	var dps := 0.0
	var def_cp := 0.0
	var prop := 0.0
	var gather_bp := 0.0
	var core_fixed := 0.0
	var core_bp := 0.0
	for inst in equipped(state):
		var m: Dictionary = cfg.module_of(str(inst.get("module_id", "")))
		if m.is_empty():
			continue
		var mt := str(m.get("module_type", ""))
		var st := str(m.get("main_stat", ""))
		var v := main_value(inst, "ONLINE")
		match st:
			"DPS":
				dps += v
			"SHIELD_HP":
				def_cp += v * 0.5
			"EHP":
				def_cp += v * 0.5
			"PROPULSION":
				prop += v
			"OUTPUT_BP":
				gather_bp += v
			"GLOBAL_BP":
				core_bp += v
		if mt == "AI_CORE":
			core_fixed += float(m.get("secondary_value", 0)) * float(_lv_bp(inst)) / 10000.0
	var core_mult := 1.0 + core_bp / 10000.0
	var cp := (dps * 4.0 + def_cp + prop * 0.3 + gather_bp * 0.3 + core_fixed) * core_mult
	var power := total_power(state)
	var output := reactor_output(state)
	var can := has_weapon(state) and has_engine(state) and power <= output
	var reason := "NONE"
	if not has_weapon(state):
		reason = "NO_WEAPON"
	elif not has_engine(state):
		reason = "NO_ENGINE"
	elif power > output:
		reason = "OVER_POWER"
	return {
		"cp": cp,
		"cp_int": int(round(cp)),
		"total_power": power,
		"reactor_output": output,
		"dps": dps,
		"propulsion": prop,
		"can_produce": can,
		"stop_reason": reason
	}


## 对特定敌人的有效战力：条件词条按敌人标签生效，再按 Boss 抗性缩放武器伤害。
func combat_cp(state: Dictionary, enemy_tags: Array, resistances: Dictionary) -> Dictionary:
	var base: Dictionary = derived(state)
	var weapon_base := 0.0
	var weapon_eff := 0.0
	var notes: Array = []
	for inst in equipped(state):
		var m: Dictionary = cfg.module_of(str(inst.get("module_id", "")))
		if m.is_empty() or str(m.get("main_stat", "")) != "DPS":
			continue
		var plain: float = main_value(inst, "ONLINE", [])
		var tagged: float = main_value(inst, "ONLINE", enemy_tags)
		var dtype := str(m.get("damage_type", "NONE"))
		var r := int(resistances.get(dtype, 0))
		var mult := 1.0 - float(r) / 10000.0
		weapon_base += plain * 4.0
		weapon_eff += tagged * 4.0 * mult
		if tagged > plain + 0.001:
			var hit: Array = []
			for t in enemy_tags:
				hit.append(str(t))
			notes.append("%s：条件词条对 %s 生效" % [str(m.get("name", "")), "/".join(hit)])
		if r != 0:
			notes.append("%s：%s%s %d%%" % [str(m.get("name", "")), dtype, "增伤" if r < 0 else "减伤", absi(r) / 100])
	var cp_eff := float(base["cp"]) - weapon_base + weapon_eff
	return {
		"cp_base": float(base["cp"]),
		"cp_effective": cp_eff,
		"cp_int": int(round(cp_eff)),
		"notes": notes
	}
