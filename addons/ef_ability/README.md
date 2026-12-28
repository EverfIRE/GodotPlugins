# 能力工坊

在「阶段与效果」页拖动时间轴，在「属性与公式」页修改强度，然后用「试算」查看每个阶段的消耗、效果和表现事件。示例能力是 `demo.pulse`。能力库和自定义标签保存在 `res://workshop_data/abilities.json`。

```gdscript
const API = preload("res://addons/ef_ability/runtime/ability_api.gd")

func try_pulse():
    var api = API.new()
    var file = API.load_catalog()
    if not file.ok or API.has_errors(api.configure(file.data)):
        return
    print(api.backend()) # cpp
    var plan = api.plan_activation("demo.pulse", {"tags": []})
    if plan.ok:
        print(plan.changes, api.effect_spec("demo.pulse", 0))
```

`EFAbilityRuntime` 预编译公式，索引事件、标签与连锁，计算消耗和表现通知。请在能力库更新后重新调用 `configure`，复用实例处理后续请求。游戏负责提交状态和播放表现。自定义效果的处理器由宿主实现。使用 `API.new(false)` 可以对照脚本实现。

同时启用物品工坊后，可从更多菜单查看引用、绑定当前物品。启用标签字典后，两个入口共用能力库。先保存一个入口的改动，再切换到另一个入口编辑。

## 安装和构建

使用 Godot 4.8 标准精度版。解压到项目根目录，保留 `addons/ef_ability/` 路径。首次导入完成后，在「项目设置 → 插件」启用。第一次启用只补齐缺失的示例文件。导出游戏时将 `workshop_data/*.json` 加入非资源文件包含过滤器。

附带 Windows x64 和 Android arm64-v8a、x86_64 的 Release 库。可从插件目录运行以下命令重建 Windows x64 版本。需 CMake、Git、Python 和 Visual Studio C++ 工具链，请先关闭占用 DLL 的编辑器。

```powershell
cmake -S native -B "$env:TEMP/ef_ability" -A x64 "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
cmake --build "$env:TEMP/ef_ability" --config Release --parallel
cmake --install "$env:TEMP/ef_ability" --config Release --prefix .
```

插件许可见 `LICENSE`，godot-cpp 的 MIT 许可见 `native/godot-cpp-LICENSE.txt`。
