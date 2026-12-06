# 数据模型与配置表 Schema · 星渊远征

> 上游基准：[项目上下文卡.md](./项目上下文卡.md) ｜ [飞船改装与装备系统设计.md](./飞船改装与装备系统设计.md) ｜ [技术选型与工程架构.md](./技术选型与工程架构.md)
> 文档版本：v0.1 ｜ 日期：2026-12-05 ｜ 状态：可实现稿
> 适用范围：单飞船、5 个星区、20 个模块模板、模块 Lv1–Lv20 的数据容量；MVP 仍只启用 3 个星区与 Lv1–Lv10。

---

## 0. 设计目标与边界

1. 存档能够恢复资源、反应堆、全部槽位、装备与背包实例、随机词条、星区进度、科技状态和离线结算状态。
2. 配置表只保存模板与规则；战力、功耗、产出速率、货舱上限等派生值不写入存档。
3. 每条配置记录有稳定唯一 ID 和 `version`；每张表有 `table_version`；每份配置有 `config_version`；每份存档有 `schema_version` 与 `revision`。
4. 科技表与科技存档在本 Schema 中预留，但 MVP 不投放研究节点，不扩展为分支科技树。
5. 离线效率和离线上限由星区配置提供：效率允许范围为 50%–80%，且必须低于 100%；上限允许范围为 8–12 小时。Schema 不选定最终平衡值。

### 0.1 表结构清单

| 分类 | 名称 | 主键 | 首包容量/用途 |
|---|---|---|---|
| 玩家存档 | `SaveEnvelope` | `save_id` | A/B 双槽共用的外层信封 |
| 玩家存档 | `Payload` | `player_id` | 资源、飞船、模块、星区、科技、时间、事件权威状态 |
| 配置表 | `zone_config` | `zone_id` | 5 行：Z1–Z5；每区内嵌 3–5 个节点 |
| 配置表 | `module_config` | `module_id` | 20 个模块模板，等级上限最多 20 |
| 配置表 | `affix_config` | `affix_id` | 固定/随机词条及触发条件 |
| 配置表 | `module_upgrade_cost_config` | `cost_id` | 每条成本曲线 20 个目标等级 |
| 配置表 | `event_config` | `event_id` | 在线主动事件与选项奖励 |
| 配置表 | `tech_config` | `tech_id` | 最小线性科技预留；MVP 全部禁用 |

---

## 1. 通用数据约定

### 1.1 字段类型

| 类型标记 | 存储/JSON 表现 | 约定 |
|---|---|---|
| `string` | 字符串 | 区分大小写；ID 创建后不可改名复用 |
| `i32` | JSON number | 32 位整数，用于等级、权重、次数 |
| `i64` | JSON number | 资源、时间戳等大整数；当前 MVP 数值均在 JS 安全整数范围内 |
| `bool` | `true/false` | 不使用 0/1 代替 |
| `enum` | 大写字符串 | 只接受本文枚举，不接受自由文本 |
| `utc_ms` | `i64` | Unix Epoch 毫秒；跨进程时间比较只使用该类型 |
| `duration_ms` | `i64` | 非负时长 |
| `bp` | `i32` | 万分比整数；10000 = 100%，6500 = 65%，避免浮点误差 |
| `ref<T>` | 字符串 | 指向表 T 的主键；配置构建时检查引用存在 |
| `list<T>` | 数组 | 顺序稳定；无值使用 `[]` |
| `object<T>` | JSON 对象 | 使用本文定义的嵌套结构，不存任意脚本 |
| `T/null` | 值或 `null` | 可空字段必须显式写 `null`，不依赖缺失字段 |

### 1.2 ID、版本与配置封装

- 配置 ID 使用 `^[A-Z][A-Z0-9_]{1,63}$`，例如 `Z1`、`MOD_KINETIC_CANNON`、`AFF_DPS_UP`。
- 玩家、存档和实例 ID 在各自作用域内唯一；生产环境建议使用 UUID/ULID，示例中的短 ID 仅便于阅读。
- 所有六张配置表的每一行都必须有表内主键和 `version`。某行发生不兼容变更时递增该行 `version`；禁止复用旧 ID 表达另一物品。
- `version` 是记录内容版本，`table_version` 是整表结构版本，`config_version` 是一组可共同运行的配置快照版本，三者不可混用。
- CSV 编译后的每张表统一封装如下；运行时只读该 JSON，不直接解析 CSV。

```json
{
  "table": "module_config",
  "table_version": 1,
  "rows": []
}
```

配置清单 `ConfigManifest` 字段：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `config_version` | `string` | 无（必填） | 全局配置快照版本，例如 `2026.12.05.1` |
| `config_schema_version` | `i32` | `1` | 配置结构版本，用于客户端兼容检查 |
| `min_app_version` | `string` | 无（必填） | 可读取该配置的最低客户端版本 |
| `created_at_ms` | `utc_ms` | `0` | 配置构建时间 |
| `tables` | `object` | `{}` | 键为表名，值含 `table_version`、`row_count`、`sha256` |
| `hash` | `string` | 无（必填） | 整个规范化配置内容的 SHA-256 |

### 1.3 通用嵌套结构

`ResourceMap`：键只能是 `alloy`、`energy`、`data`、`stardust`，值为非负 `i64`；省略键等同于 0。

`Condition`：只允许白名单条件树，不允许执行脚本。

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `all` | `list<Condition>` | `[]` | 全部子条件成立；空对象或空 `all` 表示恒真 |
| `fact` | `enum` | `""` | 白名单事实，如 `zone.boss_cleared`、`player.cp`、`node.reached` |
| `op` | `enum` | `EQ` | `EQ/NEQ/GT/GTE/LT/LTE/IN/CONTAINS` |
| `value` | `string/i64/bool/list` | `null` | 比较值，类型必须与 `fact` 匹配 |

`Effect`：供环境、事件和科技复用的效果描述。

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `target_stat` | `enum` | 无（必填） | 目标属性，如 `ALLOY_OUTPUT`、`GLOBAL_STAT` |
| `operation` | `enum` | `ADD_BP` | `ADD_FLAT/ADD_BP/MULTIPLY_BP/MAX` |
| `value` | `i64` | `0` | 固定值或 bp，含义由 `operation` 决定 |
| `trigger` | `enum` | `STAT_RECALC` | 与词条共用触发枚举 |
| `context` | `enum` | `BOTH` | `ONLINE/OFFLINE/BOTH` |
| `condition` | `Condition` | `{}` | 额外触发条件 |

`Reward`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `resources` | `ResourceMap` | `{}` | 直接发放的资源；星尘只能出现在在线奖励 |
| `module_drops` | `list<ModuleDrop>` | `[]` | 指定模块模板、品质和数量的掉落 |
| `result_text_key` | `string` | `""` | 战报/事件结果文案 key |

`ModuleDrop` 字段：`module_id: ref<module_config>`（必填）、`quality: Quality`（必填）、`count: i32`（默认 `1`）。随机词条由 `RandomService` 在生成实例时抽取并立即写入存档。

---

## 2. 枚举与核心领域规则

### 2.1 资源枚举 `ResourceId`

| 值 | 说明 | 存档默认值 | MVP 消耗 |
|---|---|---:|---|
| `ALLOY` | 合金 | `0` | 模块升级、反应堆升级 |
| `ENERGY` | 能源 | `0` | 跃迁、原型成本曲线等 |
| `DATA` | 数据 | `0` | 槽位解锁、模块升级、科技预留 |
| `STARDUST` | 星尘 | `0` | MVP 仅入包，不消耗；离线不产出 |

`ResourceMap` 的 JSON 键使用小写资源名，枚举值用于条件、效果与代码常量，两种表示在序列化边界统一转换。

### 2.2 模块品质 `Quality`

| 值 | 中文 | `rank` | 属性/功耗品质倍率 `q_bp` | 随机词条数 | 固定主词条数 | MVP 投放 |
|---|---|---:|---:|---:|---:|---|
| `WHITE` | 白 | 1 | 10000 | 0 | 0 | 是 |
| `GREEN` | 绿 | 2 | 13000 | 1 | 0 | 是 |
| `BLUE` | 蓝 | 3 | 17000 | 2 | 0 | 是 |
| `PURPLE` | 紫 | 4 | 22000 | 3 | 0 | 是 |
| `ORANGE` | 橙 | 5 | 29000 | 3 | 1 | 是，极低概率 |
| `RED` | 红 | 6 | 38000 | 3 | 2 | 否，仅预留 |

- 品质在实例生成时确定并写入存档，MVP 不可提升。
- 同一件物品的随机 `affix_id` 不重复；固定主词条占独立位置。
- 橙/红固定词条按 `module_config.fixed_affix_ids` 顺序选取，不挤占随机词条数。

### 2.3 槽位与模块类型

| `SlotType` | UI 名称 | 接受的 `ModuleType` | MVP 槽位数 |
|---|---|---|---:|
| `WEAPON` | 武器槽 | `WEAPON` | 2 |
| `SHIELD` | 护盾/防御槽 | `SHIELD`、`ARMOR` | 2 |
| `ENGINE` | 引擎槽 | `ENGINE` | 1 |
| `SPECIAL` | 特种槽 | `MINING_LASER`、`SCANNER`、`ENERGY_COLLECTOR`、`CARGO` | 2 |
| `CORE` | 核心槽 | `AI_CORE` | 1 |

`SHIELD` 是持久化的槽位枚举，UI 可显示“防御槽”；装甲可以进入该槽。模块类型与槽位类型分开保存，不能用名称推断。

武器另有 `DamageType`：`KINETIC`、`ENERGY`、`MISSILE`；非武器固定为 `NONE`。

槽位状态 `SlotState`：`LOCKED/UNLOCKED`。新解锁槽位默认 `module_instance_id = null`，不自动装备。

### 2.4 电力消耗与合法配置

```text
成长前单件功耗 = base_power × q_bp / 10000 × power_multiplier_bp / 10000
词条后功耗 = 成长前单件功耗 × max(6000, 10000 - power_down_bp) / 10000
单件最终功耗 = ceil(词条后功耗)
总功耗 = Σ 所有已装备实例的单件最终功耗
反应堆输出 = 50 + 20 × reactor_level，reactor_level ∈ [0, 5]
```

1. 中间计算使用整数有理数或统一定点精度，只在单件最终功耗处向上取整一次。
2. 单件功耗降低词条相加，最多生效 4000 bp（40%）；背包物品不占功耗。
3. 每次装备、替换、升级已装备物品后必须满足 `总功耗 ≤ 反应堆输出`，否则操作失败；不存在超载运行状态。
4. 至少装备一件 `WEAPON` 和一台 `ENGINE` 才能挂机，其余槽位可为空。
5. 读档时按模板、品质、等级、成本曲线中的功耗倍率和已保存词条重算；不得直接信任旧档中的功耗数字。
6. 历史异常导致超电时保留全部物品、停止挂机并要求重新配装；非法槽位引用则卸下并记录错误，不删除物品。

### 2.5 词条触发条件

词条由 `trigger + context + condition` 共同决定，不能仅靠词条名称硬编码。

| `trigger` | 触发时机 | 典型词条 |
|---|---|---|
| `STAT_RECALC` | 装备、升级、读档或环境变化后的属性重算 | 功耗降低、固定主属性、货舱容量 |
| `BATTLE_CALC` | 在线或离线战斗纯计算 | DPS、护盾、装甲、暴击、对指定敌人增伤 |
| `PRODUCTION_CALC` | 在线或离线产出纯计算 | 合金/能源/数据采集提高 |

| `context` | 在线 | 离线 | 约束 |
|---|---|---|---|
| `BOTH` | 生效 | 生效 | 采集、基础属性等默认使用 |
| `ONLINE` | 生效 | 不生效 | 暴击率等在线专属词条；离线不得折算成期望收益 |
| `OFFLINE` | 不生效 | 生效 | 仅预留，MVP 不投放 |

`condition` 可使用以下事实：`zone.id`、`zone.environment_tag`、`module.slot_type`、`module.type`、`module.damage_type`、`resource.type`、`enemy.tag`、`battle.context`。例如“对高速敌人增伤”使用 `BATTLE_CALC + BOTH + enemy.tag == FAST`；“仅在线暴击”使用 `BATTLE_CALC + ONLINE + {}`。

词条数值生成：先在 `[min_value, max_value]` 按 `roll_step` 抽基础值，再按 `float_bp` 做上下浮动；默认 1500 表示 ±15%。`base_roll` 与 `final_value` 都写入实例，升级和读档不重抽。

---

## 3. 玩家存档结构

### 3.1 `SaveEnvelope`

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `schema_version` | `i32` | `1` | 存档结构版本；迁移按 v1→v2 逐级执行 |
| `revision` | `i64` | `0` | 每次成功事务加 1，用于选择 A/B 最新有效档 |
| `save_id` | `string` | 无（必填） | 同一逻辑存档的稳定 ID，A/B 槽保持一致 |
| `config_version` | `string` | 无（必填） | 本档最后使用的配置快照，离线结算先加载兼容版本 |
| `saved_at_ms` | `utc_ms` | `0` | 本次落盘的本地/可信时间 |
| `checksum` | `string` | 无（必填） | `crc32:` + `payload` 规范化 JSON 的 8 位十六进制 CRC32；只检测损坏 |
| `payload` | `Payload` | 无（必填） | 权威游戏状态 |

### 3.2 `Payload`

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `player_id` | `string` | 无（必填） | 本地玩家唯一 ID |
| `created_at_ms` | `utc_ms` | `0` | 首次建档时间 |
| `resources` | `ResourceMap` | 全资源 `0` | 当前可用资源数量 |
| `ship` | `ShipState` | 初始单飞船 | 反应堆和槽位引用 |
| `module_inventory` | `list<ModuleInstance>` | `[]` | 所有模块实例，包含已装备和背包物品 |
| `zone_progress` | `ZoneProgress` | 初始 Z1/Z1N1 | 当前位置和各星区完成情况 |
| `tech_state` | `TechState` | `{ "levels": [] }` | 科技等级；MVP 默认为空 |
| `last_settled_at_ms` | `utc_ms` | `created_at_ms` | 已结算到的时间点，离线时长从这里起算 |
| `last_seen_at_ms` | `utc_ms` | `created_at_ms` | 最近一次前台活动/安全保存时间 |
| `time_state` | `TimeState` | 本地未验证 | 时间来源与信任状态 |
| `pending_settlement` | `PendingSettlement/null` | `null` | 已生成未领取的离线收益；写入时尚未加资源 |
| `last_claimed_settlement_id` | `string` | `""` | 最近已领取结算 ID，配合时间戳防止重复领取 |
| `event_state` | `EventState` | 初始状态 | 在线主动事件、保底计数与防重记录 |

### 3.3 `ShipState` 与 `SlotState`

`ShipState`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `ship_id` | `string` | `SHIP_MAIN` | 单飞船稳定 ID；不代表多舰队功能 |
| `ship_version` | `i32` | `1` | 飞船实例结构版本 |
| `reactor_level` | `i32` | `0` | 反应堆等级，范围 0–5 |
| `slots` | `list<SlotState>` | 初始 8 槽 | 固定槽位及装备引用 |

`SlotState`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `slot_id` | `string` | 无（必填） | 存档内唯一且稳定，如 `slot_weapon_01` |
| `slot_version` | `i32` | `1` | 槽位实例结构版本 |
| `slot_type` | `SlotType` | 无（必填） | 装备类型校验依据 |
| `state` | `SlotState` | `LOCKED` | 初始五槽在建档时显式改为 `UNLOCKED` |
| `module_instance_id` | `string/null` | `null` | 指向 `module_inventory.instance_id`；空槽为 `null` |

**唯一占用关系：**装备状态只由 `ship.slots[].module_instance_id` 表达，模块实例不再重复保存 `equipped_slot`。每个实例最多被一个槽引用，每个槽最多引用一个实例。

### 3.4 `ModuleInstance` 与 `RolledAffix`

`ModuleInstance`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `instance_id` | `string` | 无（必填） | 本地全局唯一实例 ID |
| `instance_version` | `i32` | `1` | 实例结构版本 |
| `module_id` | `ref<module_config>` | 无（必填） | 模块模板 ID |
| `module_version` | `i32` | `1` | 生成/最后迁移时使用的模板版本，用于兼容审计 |
| `quality` | `Quality` | `WHITE` | 生成时确定，不随升级改变 |
| `level` | `i32` | `1` | 当前等级；不得超过模板 `max_level`，配置容量最高 20 |
| `rolled_affixes` | `list<RolledAffix>` | `[]` | 固定与随机词条的已抽取结果 |
| `invested_alloy` | `i64` | `0` | 历史实际投入合金，用于拆解返还 |
| `acquired_at_ms` | `utc_ms` | `0` | 获得时间 |
| `source` | `enum` | `INITIAL` | `INITIAL/NODE/BOSS/EVENT/MIGRATION` |
| `source_id` | `string` | `""` | 来源节点、事件实例等 ID，便于审计 |

`RolledAffix`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `affix_id` | `ref<affix_config>` | 无（必填） | 词条模板 ID |
| `affix_version` | `i32` | `1` | 抽取时的词条版本 |
| `kind` | `enum` | `RANDOM` | `FIXED/RANDOM` |
| `base_roll` | `i64` | `0` | 浮动前基础抽取值；单位由词条 `value_type` 决定 |
| `final_value` | `i64` | `0` | 浮动后的权威结果；升级和读档不得重抽 |

### 3.5 `ZoneProgress` 与 `ZoneState`

`ZoneProgress`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `current_zone_id` | `ref<zone_config>` | `Z1` | 当前挂机星区，必须已解锁 |
| `current_node_id` | `ref<zone_config.nodes>` | `Z1N1` | 当前节点，必须属于当前星区且已到达 |
| `zones` | `list<ZoneState>` | 仅 Z1 | 有状态的星区；缺失记录按未解锁新档处理，迁移时补齐 |

`ZoneState`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `zone_id` | `ref<zone_config>` | 无（必填） | 星区 ID，在数组内唯一 |
| `zone_version` | `i32` | `1` | 进度结构版本 |
| `unlocked` | `bool` | `false` | 是否永久解锁；Z1 初始为 `true` |
| `cleared_node_ids` | `list<string>` | `[]` | 已普通通关节点，ID 不得重复 |
| `boss_cleared` | `bool` | `false` | 星门守卫是否首通；离线不自动修改 |
| `first_clear_reward_claimed` | `bool` | `false` | 首通奖励幂等标记 |
| `unlocked_at_ms` | `utc_ms` | `0` | 解锁时间；未解锁为 0 |

### 3.6 `TechState`

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `levels` | `list<TechLevel>` | `[]` | 已获得科技等级；MVP 为空 |

`TechLevel`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `tech_id` | `ref<tech_config>` | 无（必填） | 科技 ID，在数组内唯一 |
| `tech_version` | `i32` | `1` | 获得/升级时的科技配置版本 |
| `level` | `i32` | `0` | 当前等级，范围 0–`max_level` |
| `unlocked_at_ms` | `utc_ms` | `0` | 最近升级时间 |

MVP 不提供研究队列、分支选择或研究计时；后续开启时也只能按 `tech_config` 的单前置线性规则使用。

### 3.7 `TimeState` 与 `PendingSettlement`

`TimeState`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `source` | `enum` | `LOCAL` | `SERVER/LOCAL/LAST_KNOWN` |
| `trust` | `enum` | `UNVERIFIED` | `TRUSTED/UNVERIFIED/SUSPECT` |
| `offset_ms` | `i64` | `0` | 最近一次服务器时间偏移；本地模式为 0 |
| `last_server_sync_at_ms` | `utc_ms` | `0` | 最近服务器校时时间；从未同步为 0 |

`PendingSettlement`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `settlement_id` | `string` | 无（必填） | 每次结算唯一 ID，领取幂等键 |
| `from_ms` | `utc_ms` | 无（必填） | 结算起点，等于生成前的 `last_settled_at_ms` |
| `to_ms` | `utc_ms` | 无（必填） | 实际请求结算的当前时间 |
| `elapsed_ms` | `duration_ms` | `0` | `max(0, to_ms - from_ms)` 的原始时长 |
| `capped_ms` | `duration_ms` | `0` | 应用星区离线上限后的计费时长 |
| `zone_id` | `ref<zone_config>` | 无（必填） | 下线时挂机星区 |
| `node_id` | `ref<zone_config.nodes>` | 无（必填） | 下线时挂机节点 |
| `config_version` | `string` | 无（必填） | 本次收益使用的配置版本 |
| `resource_delta` | `ResourceMap` | `{}` | 待领取资源；不得包含离线星尘 |
| `time_source` | `enum` | `LOCAL` | 本次结算时间来源 |
| `trust` | `enum` | `UNVERIFIED` | 本次结算时间可信状态 |
| `created_at_ms` | `utc_ms` | `0` | 结算单生成时间 |

生成 `pending_settlement`、推进 `last_settled_at_ms`、递增 `revision` 必须在同一事务中完成，且此事务不加资源。领取时“加资源 + 清除 pending + 记录领取 ID + revision 加 1”也必须在同一事务中完成。

### 3.8 `EventState` 与 `ActiveEvent`

`EventState`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `next_event_seq` | `i64` | `1` | 本地事件实例序号，配合 `player_id` 生成唯一实例 ID |
| `pity_count` | `i32` | `0` | 连续未获得保底事件的次数 |
| `active_event` | `ActiveEvent/null` | `null` | 当前待决策事件；离线不生成 |
| `resolved_event_keys` | `list<string>` | `[]` | 最近已处理的 `event_instance_id:option_id`，有界保留最近 32 条防重 |

`ActiveEvent`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `event_instance_id` | `string` | 无（必填） | 本次事件实例唯一 ID |
| `event_id` | `ref<event_config>` | 无（必填） | 事件模板 |
| `event_version` | `i32` | `1` | 生成时的事件配置版本 |
| `created_at_ms` | `utc_ms` | `0` | 创建时间 |

### 3.9 读档恢复顺序

1. 校验 A/B 槽、CRC32 和 `schema_version`，执行逐级迁移，选择最高有效 `revision`。
2. 按 `config_version` 加载兼容只读配置快照，校验所有模板引用与实例 ID 唯一性。
3. 恢复资源、模块实例和随机词条原值；先建实例索引，再恢复槽位引用。
4. 校验槽位类型、唯一占用、反应堆等级和必需挂机部件。
5. 按当前兼容配置重算每件属性、功耗、全船 CP、产出与货舱，不重抽词条、不读取旧派生值。
6. 恢复星区与科技状态，检查当前位置、Boss 首通和奖励幂等标记。
7. 根据 `last_settled_at_ms` 与时间快照计算离线时长；回拨按 0，前跳受配置上限约束。
8. 若已有 `pending_settlement`，直接展示原结算单，不为同一时段重新生成收益。

---

## 4. 配置表字段说明

### 4.1 星区表 `zone_config`

一行表示一个星区；节点作为有稳定 ID 的 `NodeSpec` 内嵌，避免本阶段再引入节点表。后续拆分 `node_config` 时节点 ID 与存档结构不变。

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `zone_id` | `string` | 无（必填） | 主键；首包固定支持 `Z1/Z2/Z3/Z4/Z5` |
| `version` | `i32` | `1` | 行版本 |
| `enabled` | `bool` | `true` | 是否可被新游戏使用；禁用不删除旧档引用 |
| `scope` | `enum` | `MVP` | `MVP/EXTENSION`；Z4、Z5 可先标 EXTENSION |
| `sort_order` | `i32` | `0` | 星图显示顺序，也作为线性推进顺序 |
| `name_key` | `string` | 无（必填） | 本地化名称 key |
| `base_alloy_per_min` | `i64` | `0` | 白件基准下合金/分钟，非负 |
| `base_energy_per_min` | `i64` | `0` | 能源/分钟，非负 |
| `base_data_per_min` | `i64` | `0` | 数据/分钟，非负 |
| `enemy_strength` | `i64` | `0` | 星区敌人强度基准 |
| `recommended_cp` | `i64` | `0` | 星区推荐战力，仅供展示与软门槛 |
| `unlock_condition` | `Condition` | `{}` | 解锁条件；Z1 恒真，其他星区检查前一区 Boss 等 |
| `unlock_costs` | `ResourceMap` | `{}` | 星图解析等一次性消耗，与条件检查分开 |
| `jump_energy_cost` | `i64` | `0` | 跃迁能源消耗，与解锁扣费同事务 |
| `offline_efficiency_bp` | `bp` | 无（必填） | 离线效率；5000–8000，且必须小于 10000 |
| `offline_cap_hours` | `i32` | 无（必填） | 单次离线计费上限，范围 8–12 |
| `environment_tags` | `list<enum>` | `[]` | 如 `RADIATION/HIGH_GRAVITY`，供词条条件使用 |
| `environment_effects` | `list<Effect>` | `[]` | 环境修正；不得在离线额外产生主动事件 |
| `entry_module_level` | `i32` | `1` | 该星区建议/入口模块等级，范围 1–20 |
| `nodes` | `list<NodeSpec>` | 无（必填） | 每区 3–5 个节点，节点 ID 全表唯一 |
| `boss_node_id` | `ref<nodes.node_id>` | 无（必填） | 必须指向本区 `is_boss=true` 的节点 |
| `first_clear_rewards` | `list<Reward>` | `[]` | 星区首通奖励，依赖存档幂等标记 |

`NodeSpec`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `node_id` | `string` | 无（必填） | 节点唯一 ID，如 `Z1N1` |
| `version` | `i32` | `1` | 节点记录版本 |
| `name_key` | `string` | 无（必填） | 节点名称 key |
| `sort_order` | `i32` | `0` | 节点顺序 |
| `recommended_cp` | `i64` | `0` | 节点推荐战力 |
| `enemy_strength` | `i64` | `0` | 节点敌人强度 |
| `output_multiplier_bp` | `bp` | `10000` | 相对星区基础产出的倍率 |
| `is_boss` | `bool` | `false` | 是否星门守卫；每区恰好一个 |
| `unlock_condition` | `Condition` | `{}` | 抵达/挑战条件 |
| `first_clear_rewards` | `list<Reward>` | `[]` | 节点首通奖励 |

### 4.2 模块表 `module_config`

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `module_id` | `string` | 无（必填） | 模块模板主键 |
| `version` | `i32` | `1` | 行版本 |
| `enabled` | `bool` | `true` | 是否允许新生成；旧实例仍按兼容配置恢复 |
| `name_key` | `string` | 无（必填） | 本地化名称 key |
| `sort_order` | `i32` | `0` | 背包/图鉴排序 |
| `module_type` | `ModuleType` | 无（必填） | 模块实际类型 |
| `slot_type` | `SlotType` | 无（必填） | 可进入的槽位；须符合 §2.3 矩阵 |
| `damage_type` | `DamageType` | `NONE` | 武器必填动能/能量/导弹，其他必须为 NONE |
| `main_stat` | `enum` | 无（必填） | 如 `DPS/SHIELD_HP/EHP/PROPULSION/OUTPUT_BP/CARGO_FLAT/GLOBAL_BP` |
| `main_value_type` | `enum` | `FLAT` | `FLAT/BP`，决定 `base_value` 单位 |
| `base_value` | `i64` | `0` | 白件 Lv1 主属性基准，必须非负 |
| `secondary_stat` | `enum` | `NONE` | 可选第二属性，如 AI 核心 `FIXED_CP` |
| `secondary_value` | `i64` | `0` | 第二属性基准；无第二属性时为 0 |
| `base_power` | `i32` | `0` | 白件 Lv1 基础功耗；挂机模块必须大于 0 |
| `allowed_qualities` | `list<Quality>` | `[WHITE]` | 允许生成的品质，不得为空或重复 |
| `max_level` | `i32` | `10` | 等级上限，1–20；MVP 不超过 10，扩展模板可到 20 |
| `cost_curve_id` | `string` | `COST_STANDARD` | 升级成本曲线分组 ID；必须存在于成本表的 `cost_curve_id` 集合 |
| `fixed_affix_ids` | `list<ref<affix_config>>` | `[]` | 橙取第 1 个、红取前 2 个；其他品质忽略 |
| `affix_pool_ids` | `list<ref<affix_config>>` | `[]` | 随机词条池；为空表示无随机词条 |
| `drop_zone_ids` | `list<ref<zone_config>>` | `[]` | 可掉落星区；初始/事件专属模块可为空 |

模块主属性按 `base_value × q × LvMult` 计算，再应用对应词条；`LvMult` 从成本曲线目标等级行读取。品质不是模板单一字段，因为同一模板可生成不同品质实例。

### 4.3 词条表 `affix_config`

本文“词条”对应前序文档中的“词缀”，运行时表名统一为 `affix_config`。

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `affix_id` | `string` | 无（必填） | 词条主键 |
| `version` | `i32` | `1` | 行版本 |
| `enabled` | `bool` | `true` | 是否允许新抽取；已有实例仍按兼容版本显示 |
| `name_key` | `string` | 无（必填） | 本地化名称 key |
| `target_stat` | `enum` | 无（必填） | 如 `DPS/SHIELD_HP/POWER_DOWN/CRIT_CHANCE/RESOURCE_OUTPUT` |
| `value_type` | `enum` | `BP` | `FLAT/BP`；最终实例值沿用该单位 |
| `min_value` | `i64` | 无（必填） | 基础抽取下限，必须小于等于上限 |
| `max_value` | `i64` | 无（必填） | 基础抽取上限 |
| `roll_step` | `i64` | `1` | 抽取步进，必须大于 0 |
| `float_bp` | `bp` | `1500` | 最终值上下浮动比例；1500 = ±15%，0 = 不浮动 |
| `slot_limits` | `list<SlotType>` | `[]` | 空数组表示不限槽位 |
| `module_limits` | `list<ModuleType>` | `[]` | 空数组表示不限模块类型 |
| `resource_type` | `ResourceId/null` | `null` | 采集词条指定资源；AI 核心采集词条必须填写 |
| `trigger` | `enum` | `STAT_RECALC` | `STAT_RECALC/BATTLE_CALC/PRODUCTION_CALC` |
| `context` | `enum` | `BOTH` | `ONLINE/OFFLINE/BOTH` |
| `condition` | `Condition` | `{}` | 额外触发条件，只允许 §2.5 白名单事实 |
| `stack_group` | `string` | 无（必填） | 同组按 `stack_rule` 汇总 |
| `stack_rule` | `enum` | `ADD` | `ADD/MULTIPLY_BP/MAX` |
| `cap_value` | `i64` | `-1` | 汇总后的上限；-1 表示无上限，功耗降低填 4000 |
| `weight_by_quality` | `object` | `{}` | 键为 Quality，值为非负权重；缺省品质权重为 0 |
| `sort_order` | `i32` | `0` | UI 展示顺序 |

固定词条与随机词条共用此表，通过模块的 `fixed_affix_ids` 或 `affix_pool_ids` 决定使用方式，不靠 `affix_id` 字符串猜测。

### 4.4 改装成本表 `module_upgrade_cost_config`

主键为 `cost_id`，同时要求 `(cost_curve_id, to_level)` 唯一。这样可让不同模块复用一条完整曲线，也可独立配置原型曲线。

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `cost_id` | `string` | 无（必填） | 行主键，如 `COST_STANDARD_LV02` |
| `version` | `i32` | `1` | 行版本 |
| `enabled` | `bool` | `true` | 是否参与当前升级计算 |
| `cost_curve_id` | `string` | `COST_STANDARD` | 成本曲线分组，被模块模板引用 |
| `from_level` | `i32` | `0` | 起始等级，必须等于 `to_level - 1` |
| `to_level` | `i32` | `1` | 目标等级，范围 1–20；Lv1 初始化行成本为 0 |
| `alloy_cost` | `i64` | `0` | 本次升级合金消耗，非负 |
| `energy_cost` | `i64` | `0` | 本次升级能源消耗；MVP 曲线通常为 0 |
| `data_cost` | `i64` | `0` | 本次升级数据消耗，非负 |
| `stat_multiplier_bp` | `bp` | `10000` | 目标等级主属性倍率；标准规则为每级 +2500 bp |
| `power_multiplier_bp` | `bp` | `10000` | 目标等级功耗倍率；标准规则为每级 +1000 bp |

配置校验要求同一曲线从 Lv1 到声明的 `max_level` 连续、倍率单调不减、成本不存在异常倒挂。支持 20 级不表示 MVP 开放 20 级，实际等级仍受模块 `max_level` 限制。

### 4.5 事件表 `event_config`

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `event_id` | `string` | 无（必填） | 事件模板主键 |
| `version` | `i32` | `1` | 行版本 |
| `enabled` | `bool` | `true` | 是否进入在线事件池 |
| `scope` | `enum` | `MVP` | `MVP/EXTENSION` |
| `name_key` | `string` | 无（必填） | 事件标题 key |
| `trigger` | `enum` | `ONLINE_SESSION_START` | `ONLINE_SESSION_START/ONLINE_NODE_ENTER`；禁止离线触发 |
| `zone_ids` | `list<ref<zone_config>>` | `[]` | 可触发星区；空表示不限 |
| `condition` | `Condition` | `{}` | 额外触发条件 |
| `weight` | `i32` | `1` | 普通抽取权重，启用时必须大于 0 |
| `pity_group` | `string` | `DEFAULT` | 保底计数分组 |
| `guarantee_after` | `i32` | `0` | 连续多少次未出后必出；0 表示不单独保底 |
| `cooldown_sec` | `i32` | `0` | 同一模板在线触发冷却，非负 |
| `once_per_session` | `bool` | `true` | 每次上线会话是否最多触发一次 |
| `options` | `list<EventOption>` | 无（必填） | 至少一个可决策选项，选项 ID 在事件内唯一 |
| `sort_order` | `i32` | `0` | 图鉴/调试显示顺序 |

`EventOption`：

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `option_id` | `string` | 无（必填） | 事件内唯一选项 ID |
| `version` | `i32` | `1` | 选项记录版本 |
| `label_key` | `string` | 无（必填） | 选项文案 key |
| `condition` | `Condition` | `{}` | 选项可用条件 |
| `costs` | `ResourceMap` | `{}` | 选择时扣除的资源 |
| `rewards` | `list<Reward>` | `[]` | 成功选择后的奖励 |

`EventService` 负责每次上线至少生成一个可处理事件；某个模板没有独立保底，不等于取消全局上线保底。选项扣除、奖励、清除活动事件和记录防重键必须同事务提交。

### 4.6 科技表 `tech_config`

科技只预留最小线性结构。MVP 所有记录必须为 `scope=EXTENSION`、`enabled=false`，玩家 `tech_state.levels=[]`。

| 字段 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `tech_id` | `string` | 无（必填） | 科技主键 |
| `version` | `i32` | `1` | 行版本 |
| `enabled` | `bool` | `false` | MVP 必须禁用；后续版本显式开启 |
| `scope` | `enum` | `EXTENSION` | `MVP/EXTENSION`；MVP 不允许投放科技节点 |
| `name_key` | `string` | 无（必填） | 科技名称 key |
| `linear_index` | `i32` | `0` | 线性顺序；同一路径内唯一且递增 |
| `max_level` | `i32` | `1` | 最大等级，最小线性预留建议 1 |
| `prereq_tech_id` | `ref<tech_config>/null` | `null` | 唯一前置科技；只允许 0 或 1 个，禁止分支树 |
| `unlock_condition` | `Condition` | `{}` | 星区等额外解锁条件 |
| `level_costs` | `list<LevelCost>` | `[]` | 每级资源成本 |
| `level_effects` | `list<LevelEffect>` | `[]` | 每级效果，禁止递归科技加成 |

`LevelCost`：`level: i32`（默认 `1`）、`costs: ResourceMap`（默认 `{}`）。

`LevelEffect`：`level: i32`（默认 `1`）、`effects: list<Effect>`（默认 `[]`）。

---

## 5. 首包容量与引用约束

### 5.1 5 个星区

| zone_id | scope | 节点要求 | 解锁关系 |
|---|---|---|---|
| `Z1` | MVP | 3–5 个，含 1 个 Boss | 初始解锁 |
| `Z2` | MVP | 3–5 个，含 1 个 Boss | Z1 Boss + 配置成本 |
| `Z3` | MVP | 3–5 个，含 1 个 Boss | Z2 Boss + 配置成本 |
| `Z4` | EXTENSION | 3–5 个，含 1 个 Boss | Z3 Boss + 配置成本 |
| `Z5` | EXTENSION | 3–5 个，含 1 个 Boss | Z4 Boss + 配置成本 |

存档数组不按 5 写死；新增星区只需新增配置与迁移缺省状态。

### 5.2 20 个模块模板

首包可分配为：武器 6、护盾/装甲 4、引擎 2、特种 6、AI 核心 2，共 20 个 `module_id`。初始 11 种基础模块与 MK2/专项变体共用同一 Schema，不需要为变体增加表或字段。

### 5.3 构建期校验

- 六表主键各自唯一；节点、选项在所属父记录内唯一；所有引用存在且目标启用状态符合使用场景。
- 星区数量至少覆盖 Z1–Z5；每区 3–5 节点且恰好一个 Boss；推荐战力和基础产出按推进顺序有明确增长。
- 模块模板至少 20 个；每种初始槽位至少有可用模块；20 级模板引用的成本曲线必须完整覆盖 20 级。
- 词条数量与品质规则匹配；同一随机池不存在不可用词条；功耗降低 cap 必须为 4000，暴击率 cap 不得高于 3000。
- 离线效率在 5000–8000 bp 且小于在线 10000 bp；离线上限 8–12 小时；离线奖励不得含星尘或主动事件。
- 资源、成本、奖励数量均为非负安全整数；倍率使用 bp，不接受 NaN、Infinity 或隐式浮点字符串。

---

## 6. JSON 存档示例

以下示例包含：四类资源、Lv1 反应堆、8 个槽位、5 件已装备模块、1 件背包容器、固定保存的随机词条、星区进度、空科技状态、离线时间戳与在线事件。示例中绿色武器 Lv2 重算功耗为 15，其余已装备件功耗为 8、6、4、10，总功耗 43，小于反应堆输出 70；背包武器不计功耗。

```json
{
  "schema_version": 1,
  "revision": 42,
  "save_id": "save_local_01",
  "config_version": "2026.12.05.1",
  "saved_at_ms": 1796457600000,
  "checksum": "crc32:467b872b",
  "payload": {
    "player_id": "player_local_01",
    "created_at_ms": 1796371200000,
    "resources": {
      "alloy": 860,
      "energy": 320,
      "data": 75,
      "stardust": 2
    },
    "ship": {
      "ship_id": "SHIP_MAIN",
      "ship_version": 1,
      "reactor_level": 1,
      "slots": [
        {
          "slot_id": "slot_weapon_01",
          "slot_version": 1,
          "slot_type": "WEAPON",
          "state": "UNLOCKED",
          "module_instance_id": "mi_000000000001"
        },
        {
          "slot_id": "slot_weapon_02",
          "slot_version": 1,
          "slot_type": "WEAPON",
          "state": "LOCKED",
          "module_instance_id": null
        },
        {
          "slot_id": "slot_shield_01",
          "slot_version": 1,
          "slot_type": "SHIELD",
          "state": "UNLOCKED",
          "module_instance_id": "mi_000000000002"
        },
        {
          "slot_id": "slot_shield_02",
          "slot_version": 1,
          "slot_type": "SHIELD",
          "state": "LOCKED",
          "module_instance_id": null
        },
        {
          "slot_id": "slot_engine_01",
          "slot_version": 1,
          "slot_type": "ENGINE",
          "state": "UNLOCKED",
          "module_instance_id": "mi_000000000003"
        },
        {
          "slot_id": "slot_special_01",
          "slot_version": 1,
          "slot_type": "SPECIAL",
          "state": "UNLOCKED",
          "module_instance_id": "mi_000000000004"
        },
        {
          "slot_id": "slot_special_02",
          "slot_version": 1,
          "slot_type": "SPECIAL",
          "state": "LOCKED",
          "module_instance_id": null
        },
        {
          "slot_id": "slot_core_01",
          "slot_version": 1,
          "slot_type": "CORE",
          "state": "UNLOCKED",
          "module_instance_id": "mi_000000000005"
        }
      ]
    },
    "module_inventory": [
      {
        "instance_id": "mi_000000000001",
        "instance_version": 1,
        "module_id": "MOD_KINETIC_CANNON",
        "module_version": 1,
        "quality": "GREEN",
        "level": 2,
        "rolled_affixes": [
          {
            "affix_id": "AFF_DPS_UP",
            "affix_version": 1,
            "kind": "RANDOM",
            "base_roll": 800,
            "final_value": 860
          }
        ],
        "invested_alloy": 30,
        "acquired_at_ms": 1796371200000,
        "source": "INITIAL",
        "source_id": "SHIP_MAIN"
      },
      {
        "instance_id": "mi_000000000002",
        "instance_version": 1,
        "module_id": "MOD_STANDARD_SHIELD",
        "module_version": 1,
        "quality": "WHITE",
        "level": 1,
        "rolled_affixes": [],
        "invested_alloy": 0,
        "acquired_at_ms": 1796371200000,
        "source": "INITIAL",
        "source_id": "SHIP_MAIN"
      },
      {
        "instance_id": "mi_000000000003",
        "instance_version": 1,
        "module_id": "MOD_STANDARD_ENGINE",
        "module_version": 1,
        "quality": "WHITE",
        "level": 1,
        "rolled_affixes": [],
        "invested_alloy": 0,
        "acquired_at_ms": 1796371200000,
        "source": "INITIAL",
        "source_id": "SHIP_MAIN"
      },
      {
        "instance_id": "mi_000000000004",
        "instance_version": 1,
        "module_id": "MOD_MINING_LASER",
        "module_version": 1,
        "quality": "WHITE",
        "level": 1,
        "rolled_affixes": [],
        "invested_alloy": 0,
        "acquired_at_ms": 1796371200000,
        "source": "INITIAL",
        "source_id": "SHIP_MAIN"
      },
      {
        "instance_id": "mi_000000000005",
        "instance_version": 1,
        "module_id": "MOD_AI_CORE",
        "module_version": 1,
        "quality": "WHITE",
        "level": 1,
        "rolled_affixes": [],
        "invested_alloy": 0,
        "acquired_at_ms": 1796371200000,
        "source": "INITIAL",
        "source_id": "SHIP_MAIN"
      },
      {
        "instance_id": "mi_000000000006",
        "instance_version": 1,
        "module_id": "MOD_ENERGY_LASER",
        "module_version": 1,
        "quality": "BLUE",
        "level": 1,
        "rolled_affixes": [
          {
            "affix_id": "AFF_DPS_UP",
            "affix_version": 1,
            "kind": "RANDOM",
            "base_roll": 900,
            "final_value": 840
          },
          {
            "affix_id": "AFF_CRIT_CHANCE",
            "affix_version": 1,
            "kind": "RANDOM",
            "base_roll": 400,
            "final_value": 430
          }
        ],
        "invested_alloy": 0,
        "acquired_at_ms": 1796457000000,
        "source": "EVENT",
        "source_id": "evi_000000000016"
      }
    ],
    "zone_progress": {
      "current_zone_id": "Z1",
      "current_node_id": "Z1N2",
      "zones": [
        {
          "zone_id": "Z1",
          "zone_version": 1,
          "unlocked": true,
          "cleared_node_ids": [
            "Z1N1"
          ],
          "boss_cleared": false,
          "first_clear_reward_claimed": false,
          "unlocked_at_ms": 1796371200000
        }
      ]
    },
    "tech_state": {
      "levels": []
    },
    "last_settled_at_ms": 1796457600000,
    "last_seen_at_ms": 1796457600000,
    "time_state": {
      "source": "LOCAL",
      "trust": "UNVERIFIED",
      "offset_ms": 0,
      "last_server_sync_at_ms": 0
    },
    "pending_settlement": null,
    "last_claimed_settlement_id": "settlement_000000000041",
    "event_state": {
      "next_event_seq": 18,
      "pity_count": 0,
      "active_event": {
        "event_instance_id": "evi_000000000017",
        "event_id": "EVT_ANOMALY_SIGNAL",
        "event_version": 1,
        "created_at_ms": 1796457600000
      },
      "resolved_event_keys": [
        "evi_000000000016:OPT_SCAN"
      ]
    }
  }
}
```

> `checksum` 应保存 `payload` 按 key 排序、去除无意义空白后的规范化 JSON 的 CRC32；本文示例使用实际计算值，读档校验不将 `checksum` 字段自身纳入计算。

---

## 7. 验收映射

| 验收项 | Schema 保障 |
|---|---|
| 完整恢复飞船配置 | `ShipState.slots` 恢复槽位与实例引用；`ModuleInstance` 恢复模板、品质、等级、随机词条和投入；读档重算属性与功耗 |
| 支持 5 个星区 | `zone_config` 首包定义 Z1–Z5；节点、解锁、Boss、产出和离线参数均有字段，存档数组不写死长度 |
| 支持 20 个模块 | `module_config` 以模板 ID 扩展；20 个模板与 Lv1–Lv20 成本曲线均无硬编码数量限制 |
| 唯一 ID | 六表主键、节点/选项 ID、实例 ID、槽位 ID、结算 ID、事件实例 ID 均有唯一性约束 |
| 版本号 | 配置行 `version`、表 `table_version`、快照 `config_version`、存档 `schema_version/revision`、实例结构版本分层管理 |
| 离线安全 | 保存最后结算时间、时间来源/信任状态和待领取结算单；生成与领取均为幂等事务 |
| 不改随机结果 | `base_roll/final_value` 持久化；升级、热更和读档只重算派生属性，不重抽词条 |
| MVP 不扩张 | 科技仅预留且默认禁用；星尘只入包；事件只在线；Z4/Z5 与 Lv11–20 仅作为配置容量预留 |
