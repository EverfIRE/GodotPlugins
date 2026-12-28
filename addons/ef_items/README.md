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

## 安装和构建

使用 Godot 4.8 标准精度版。解压到项目根目录，保留 `addons/ef_items/` 路径。首次导入完成后，在「项目设置 → 插件」启用。第一次启用只补齐缺失的示例文件。导出游戏时将 `workshop_data/*.json` 加入非资源文件包含过滤器。

附带 Windows x64 和 Android arm64-v8a、x86_64 的 Release 库。可从插件目录运行以下命令重建 Windows x64 版本。需 CMake、Git、Python 和 Visual Studio C++ 工具链，请先关闭占用 DLL 的编辑器。

```powershell
cmake -S native -B "$env:TEMP/ef_items" -A x64 "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
cmake --build "$env:TEMP/ef_items" --config Release --parallel
cmake --install "$env:TEMP/ef_items" --config Release --prefix .
```

插件许可见 `LICENSE`，godot-cpp 的 MIT 许可见 `native/godot-cpp-LICENSE.txt`。
