# 标签字典

左栏按路径或显示名称查找，右栏创建子标签、查看直接引用和修改显示名。重命名自定义路径会同步能力库中的精确引用。子路径、物品标签和游戏脚本中的文本需要另行处理。内置路径只允许修改显示名称。

项目数据位于 `res://workshop_data/abilities.json` 的 `tag_dictionary`。可独立使用。与能力工坊合装时，建议先保存当前编辑，再切换到另一个入口，避免并行改写同一份数据。

```gdscript
func test_tags():
    var index = ClassDB.instantiate(&"EFTagIndex")
    index.prepare(["State.Control.Frozen", "Ability.Active"])
    print(index.has("State.Control", false)) # true
    print(index.has("State.Control", true))  # false
    print(index.query({"op": "all", "keys": ["Ability"],
        "groups": [{"op": "none", "keys": ["State.Dead"]}]}))
```

重复查询应复用同一个索引，在显式标签变化后重新 `prepare`。组合条件支持 `all`、`any`、`none`，匹配模式为 `tree` 或 `exact`。无效的子条件会使整组失败。脚本入口为 `runtime/gameplay_tags.gd`。

## 安装和构建

使用 Godot 4.8 标准精度版。解压到项目根目录，保留 `addons/ef_tags/` 路径。首次导入完成后，在「项目设置 → 插件」启用。第一次启用只补齐缺失的示例文件。导出游戏时将 `workshop_data/*.json` 加入非资源文件包含过滤器。

附带 Windows x64 和 Android arm64-v8a、x86_64 的 Release 库。可从插件目录运行以下命令重建 Windows x64 版本。需 CMake、Git、Python 和 Visual Studio C++ 工具链，请先关闭占用 DLL 的编辑器。

```powershell
cmake -S native -B "$env:TEMP/ef_tags" -A x64 "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
cmake --build "$env:TEMP/ef_tags" --config Release --parallel
cmake --install "$env:TEMP/ef_tags" --config Release --prefix .
```

插件许可见 `LICENSE`，godot-cpp 的 MIT 许可见 `native/godot-cpp-LICENSE.txt`。
