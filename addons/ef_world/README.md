# 世界与任务工坊

从「剧情图」进入「试演」，推进对话，模拟搜索观测站，即可看到示例任务完成。图、状态、计时和权限保存在 `res://workshop_data/world.json`。地图页读取同目录的 `sites.json`，每个地点包含 `id`、`label`、`map` 与世界坐标 `anchor: [x, y, z]`。

```gdscript
const Library = preload("res://addons/ef_world/runtime/library.gd")
const World = preload("res://addons/ef_world/runtime/engine.gd")
var story = World.new()

func _ready():
    var catalog = Library.read()
    if catalog.is_empty():
        return
    var data = Library.expand(catalog)
    if data.is_empty():
        return
    story.configure(data)
    story.begin_run()
    story.enter(data.boards[0].entry)
    story.advance()
    story.fire("search.completed", {"site_id": "demo.point"})
    print(story.status) # finished

func _process(delta):
    story.tick(delta)
```

`EFWorldGraph` 解析模板、索引分支和事件、过滤载荷。状态权限、动作回滚、计时器和存档逻辑保留在脚本层。使用 `external_requested` 接收演出请求，以 `ack` 回执。游戏可通过 `effect_requested` 接收物品和信号。

「实战联调」默认启动独立模拟窗口。在项目设置中添加字符串 `everfire/world/rehearsal_scene`，指定自己的场景路径，可在场景根节点实现 `bind_story(bridge)` 并调用 `bridge.fire(...)`。窗口负责推进时钟。可选的 `items.json`、`abilities.json`、`characters.json` 分别提供同名数组，每项至少有 `id` 和 `name`，用于外部引用选择和检查。

## 安装和构建

使用 Godot 4.8 标准精度版。解压到项目根目录，保留 `addons/ef_world/` 路径。首次导入完成后，在「项目设置 → 插件」启用。第一次启用只补齐缺失的示例文件。导出游戏时将 `workshop_data/*.json` 加入非资源文件包含过滤器。

附带 Windows x64 和 Android arm64-v8a、x86_64 的 Release 库。可从插件目录运行以下命令重建 Windows x64 版本。需 CMake、Git、Python 和 Visual Studio C++ 工具链，请先关闭占用 DLL 的编辑器。

```powershell
cmake -S native -B "$env:TEMP/ef_world" -A x64 "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
cmake --build "$env:TEMP/ef_world" --config Release --parallel
cmake --install "$env:TEMP/ef_world" --config Release --prefix .
```

插件许可见 `LICENSE`，godot-cpp 的 MIT 许可见 `native/godot-cpp-LICENSE.txt`。
