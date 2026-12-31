# 物品工坊

从物品库创建装备、道具、消耗品或交互物品。在右栏选择触发时机，添加能力，覆盖数值并试算。物品库位于 `res://workshop_data/items.json`。示例晶石绑定了 `demo.pulse`，强度覆盖为 18。

```gdscript
const Items = preload("res://addons/ef_items/runtime/item_api.gd")

func use_crystal():
    var abilities = Items.API.new()
    var source = Items.API.load_catalog()
    if not source.ok or Items.API.has_errors(abilities.configure(source.data)):
        return
    var library = Items.new()
    if not library.configure(Items.read(), abilities).is_empty():
        return
    var plan = library.plan_trigger("demo.crystal", "use", {"source_tags": []})
    if plan.ok:
        print(plan.plans, plan.state)
```

`EFItemRuntime` 按物品和触发时机索引绑定，按顺序计算同组消耗。任一能力失败，整组回滚。宿主在成功后扣除库存、提交状态。搜索同时覆盖名称、ID、标签和关联能力。

单装时自带能力格式读取、校验和脚本试算。能力库为 `res://workshop_data/abilities.json`。若工程已有其他能力库，首次启用会建立空物品库。能力工坊启用后可跳转到源定义并使用其未保存草稿，原生能力库可用时自动调用。

## 掉落池

在物品工坊中打开「掉落池」，新建池、添加组，再从物品库选择掉落物。编辑器保存到 `res://workshop_data/loot_pools.json`。在宝箱、怪物或奖励配置中只保存池 ID。用 `list_pools()` 枚举名称与 ID，用 `has_pool(id)` 校验引用。

每次开启只判定一次整池概率。池和组各自设置轮次与抽取方式。独立判定会逐一尝试所有启用项，加权抽取每轮先按权重选一项，再判定该项的概率。未命中时不补抽，多轮允许重复。每次命中在数量上下限之间等概率取整。试算面板能比较每次开启至少获得一件的理论概率与模拟结果。

```gdscript
const Loot = preload("res://addons/ef_items/runtime/loot_api.gd")
var loot := Loot.new()

func _ready():
    var errors := loot.load_project()
    if not errors.is_empty():
        push_error(errors.front().message)

func preview_reward(pool_id: String, roll_seed: int):
    var plan := loot.plan_drop(pool_id, roll_seed, {"source_id": "demo.chest"})
    if plan.ok:
        print(plan.drops, plan.events)
```

示例物品库配套的池 ID 是 `demo.rewards`。运行时由调用方为每次开启生成种子，配置与种子相同时结果可复现。`drops` 按物品 ID 汇总数量，`events` 保留每次命中的组 ID、物品 ID 和数量。成功时仍可能为空。调用方负责将计划提交给背包。`context` 原样返回，不参与概率计算。

## 安装和构建

使用 Godot 4.8 标准精度版。解压到项目根目录，保留 `addons/ef_items/` 路径。首次导入完成后，在「项目设置 → 插件」启用。第一次启用只补齐缺失的示例文件。导出游戏时将 `workshop_data/*.json` 加入非资源文件包含过滤器。

附带 Windows x64 和 Android arm64-v8a、x86_64 的 Release 库。可从插件目录运行以下命令重建 Windows x64 版本。需 CMake、Git、Python 和 Visual Studio C++ 工具链，请先关闭占用 DLL 的编辑器。

```powershell
cmake -S native -B "$env:TEMP/ef_items" -A x64 "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
cmake --build "$env:TEMP/ef_items" --config Release --parallel
cmake --install "$env:TEMP/ef_items" --config Release --prefix .
```

插件许可见 `LICENSE`，godot-cpp 的 MIT 许可见 `native/godot-cpp-LICENSE.txt`。
