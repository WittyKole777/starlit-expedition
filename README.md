# 星渊远征 · Star Abyss Expedition

单飞船放置挂机模拟器（Godot 4.2.2）。核心循环：**挂机探索 → 合金/能源/数据 → 改装飞船 → 推进星区 → 更高产出**。

- 平台：桌面/移动（当前以 macOS 本地开发与 Linux CI 验收）
- 存档：纯本地 A/B 双槽 + sha256，无服务器
- 商业化：不接支付；埋点上报默认关闭

## 技术栈

| 项 | 选择 |
|---|---|
| 引擎 | Godot 4.2.2（GL Compatibility） |
| 语言 | GDScript，全部静态类型 |
| 配置 | `game/data/*.json`（运行时只读） |
| 测试 | 无头 GDScript 测试 + Python 数值回归 + HTTP 上报冒烟 |
| CI | GitHub Actions（Linux + Godot headless） |

## 目录

```text
.
├─ game/                     # Godot 工程根（project.godot 所在）
│  ├─ scenes/main.tscn       # 唯一主场景，UI 由 main.gd 构建
│  ├─ scripts/core/          # 纯逻辑层（RefCounted，可无头测试）
│  ├─ scripts/ui/main.gd     # 表现层
│  ├─ data/                  # 配置表（zones/modules/affixes/bosses/events/analytics）
│  ├─ tests/                 # 无头测试与冒烟脚本
│  └─ tools/                 # CI、数值回归、冒烟收集器
├─ 数值原型/                 # 策划用 Python 模拟与 CSV（不参与运行时）
├─ *.md                      # 设计文档（上下文卡、范围、数值、架构等）
└─ .github/workflows/ci.yml  # CI 流水线
```

## 如何运行

**编辑器**：用 Godot 4.2.2 打开 `game/project.godot`，按 F5。

**命令行**：

```bash
cd game
/Applications/Godot.app/Contents/MacOS/Godot --headless --path . --script res://tests/headless_test.gd
```

## 验收命令

```bash
cd game
# 1) 无头测试（配置/离线/改装/电力/存档/事件/埋点）
/Applications/Godot.app/Contents/MacOS/Godot --headless --path . --script res://tests/headless_test.gd

# 2) 数值回归（15 个场景对拍黄金值）
python3 tools/numeric_regression.py

# 3) 埋点上报冒烟（本地 HTTP 收集器，可选）
bash tools/upload_smoke.sh

# 全套（冒烟需显式开启）
RUN_UPLOAD_SMOKE=1 bash tools/ci.sh
```

> Godot 不在默认路径时用 `GODOT=/path/to/godot ./tools/ci.sh`。

## 当前进度

| 模块 | 状态 | 实现位置 |
|---|---|---|
| M1 工程骨架 + Autoload | 完成 | `game/project.godot`、`scripts/core/game.gd`、`config_db.gd`、`save.gd` |
| M2 星区挂机产出 | 完成 | `production.gd` + `game.gd::_advance_online` |
| M3 离线收益结算 | 完成 | `offline.gd`（65% 效率 / 12h 上限 / 回拨归零 / 幂等领取） |
| M4 飞船改装 | 完成 | `loadout.gd` + `ship_math.gd`（5 类槽位 + 电力约束） |
| M5 星区推进 + 深空信号 | 完成 | `zone.gd` + `events.gd`（扫描/门槛/Boss/跃迁/3 类事件） |
| 隐私同意 | 完成 | 首启弹窗，同意后才记录埋点 |
| 埋点上报通道 | 完成（默认关闭） | `analytics*.gd`，`data/analytics.json` 的 `endpoint_url` 为空即纯本地 |
| 自动化验收 | 完成 | 无头测试 + 数值回归 + 上报冒烟，GitHub Actions 全绿 |

**红线校验**（已由测试锁定）：

1. 离线效率严格低于在线；离线不产星尘。
2. 总功耗 > 反应堆输出时禁止装备/升级。
3. 每次上线保底一个可处理主动事件；离线不触发事件奖励。

## 改配置即可改玩法

所有数值都在 `game/data/`：

- `zones.json`：星区基础产出、推荐战力、离线效率/上限、节点与扫描成本
- `modules.json`：改装件属性、功耗、品质与词条池
- `affixes.json`：词条区间与浮动
- `bosses.json`：Boss 战力、抗性、掉落
- `events.json`：深空信号事件、选项、奖励与风险
- `analytics.json`：上报地址与批量/重试参数（留空 = 不上报）

改完直接跑第 2 条命令；若数值是**有意调整**，需同步更新 `game/tools/regression_baseline.json` 的黄金值，否则回归会红（这是预期行为）。

## 存档与测试数据

- 存档目录：`~/Library/Application Support/Godot/app_userdata/星渊远征/`
- 文件：`save_a.json` / `save_b.json` / `save_head.json`
- 测试使用 `user://test_*` 前缀，不污染真实存档

## 待办（非 MVP）

科技树分支、词缀洗练、多 Build 存档、云存档/反作弊、支付与商业化。
