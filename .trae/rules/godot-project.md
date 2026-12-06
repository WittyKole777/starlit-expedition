# Godot 项目规则（星渊远征）

> 本文件是本仓库的实现约定。新增代码必须遵守；与设计文档冲突时，以《项目上下文卡》的三条红线为准。

## 1. 引擎与语言

- Godot **4.2.2**，渲染 `gl_compatibility`，工程根为 `game/`（`project.godot` 所在）。
- GDScript 必须写**静态类型**：函数参数、返回值、成员变量、局部变量（`:=` 或显式类型）都要有类型。
- 禁止使用 `Variant` 作为长期存储类型；从无类型成员（`cfg`/`state`/`outbox`）取值时必须显式标注类型，否则 `:=` 推断失败会连带整个脚本解析失败。

## 2. 分层与目录

```
game/scripts/core/*.gd   纯逻辑（extends RefCounted），禁止引用 Node/UI/场景
game/scripts/ui/*.gd     表现层，只读状态、只发意图，不写公式
game/scenes/*.tscn       场景；当前只有 main.tscn
game/data/*.json         配置，运行时只读
game/tests/*.gd          无头测试（extends SceneTree）
game/tools/              CI 与回归脚本
```

- 纯逻辑层**不得**读系统时间、不得 `get_tree()`、不得创建 Timer/HTTP。
- 时间与随机统一从外部注入（`now_ms` 参数、`RandomNumberGenerator` 入参），保证可复现测试。
- 派生值（CP、功耗、产出速率、货舱上限）**不入存档**，读档后按当前配置重算。

## 3. 命名禁令（踩过的坑）

- 自定义方法**不得**与 Godot 全局函数同名：`load`、`preload`、`print`、`range` 等。持久化加载已命名为 `load_outbox()`。
- `max()` / `min()` 返回 Variant，不能用于 `:=`；用 `maxi()` / `mini()` / `maxf()` / `minf()`。
- 在 `extends SceneTree` 的测试脚本里：直接 `await process_frame`，不要 `get_tree().process_frame`。
- `--script` 模式下 `add_child()` 当帧 `is_inside_tree()` 仍为 false；依赖场景树的逻辑必须加守卫或延后一帧。
- Autoload `Game` 在 `--script` 模式下不加载；测试用 `preload(...).new()` 直接实例化领域类。

## 4. 数值与配置

- **禁止硬编码数值**：产出、成本、效率、上限、战力门槛全部来自 `game/data/*.json`。
- 离线效率与时长上限只读配置，不得在代码里写死 60%/65%/12h。
- 资源用整数；结算只在最后取整一次，禁止中途反复四舍五入。
- 改配置导致回归红是正常现象：确认是有意调整后，同步更新 `game/tools/regression_baseline.json`。

## 5. 三条红线（任何改动不得破坏）

1. 离线产出率（含全部加成）严格小于在线；星尘只在线/事件产出。
2. 改装受槽位与电力双重约束，任何阶段不存在“全装满”的最优解。
3. 每次上线至少有 1 个可处理的主动事件；离线不产生事件奖励。

## 6. 存档与隐私

- 存档：A/B 双槽 + sha256 + head 指针；写入失败保留旧档。
- 关键操作（领取、升级、Boss 解锁、事件选择）必须一次事务提交。
- 埋点：未同意不记录、不上报；`analytics.json` 的 `endpoint_url` 为空时不得发起任何网络请求。

## 7. 提交前必做

```bash
cd game && RUN_UPLOAD_SMOKE=1 bash tools/ci.sh
```

- 全绿才允许提交；测试数量不得下降。
- 新增系统必须同时补无头测试；纯 UI 改动至少保证主场景无报错启动。

## 8. 代码风格

- 注释用中文，只解释“为什么”，不复述代码。
- 函数保持单一职责，命名 `verb_noun`；信号用过去式（`changed`、`batch_settled`）。
- 不新增空目录、不引入未使用的抽象层。
