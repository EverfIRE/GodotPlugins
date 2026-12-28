# EverfIRE · Godot 工坊

五个可单独安装的 Godot 4.8 编辑器插件。每个 ZIP 都包含完整的插件目录、C++17 源码、GDExtension 动态库、示例数据和接入说明。

| 下载 v1.0.0 | 编辑器功能 | C++ 核心 | 接入示例 |
| --- | --- | --- | --- |
| [世界与任务工坊](https://github.com/EverfIRE/GodotPlugins/raw/refs/heads/main/packages/ef_world.zip) | 任务图、状态、权限、时钟、地图和试演 | `EFWorldGraph` 解析模板、索引分支、路由并过滤事件 | [任务生命周期](addons/ef_world/README.md) |
| [能力工坊](https://github.com/EverfIRE/GodotPlugins/raw/refs/heads/main/packages/ef_ability.zip) | 时间轴、公式、连锁、消耗与表现预览 | `EFAbilityRuntime` 编译公式、判定激活、计算效果和表现通知 | [激活能力](addons/ef_ability/README.md) |
| [标签字典](https://github.com/EverfIRE/GodotPlugins/raw/refs/heads/main/packages/ef_tags.zip) | 标签树、搜索、改名与引用定位 | `EFTagIndex` 索引层级、组合条件和引用 | [层级查询](addons/ef_tags/README.md) |
| [物品工坊](https://github.com/EverfIRE/GodotPlugins/raw/refs/heads/main/packages/ef_items.zip) | 装备、消耗品、交互物品和能力绑定 | `EFItemRuntime` 搜索物品、按触发器分派绑定、结算成组消耗 | [使用物品](addons/ef_items/README.md) |
| [PCG 工坊](https://github.com/EverfIRE/GodotPlugins/raw/refs/heads/main/packages/ef_pcg.zip) | 3D 道路、地台、护栏、生态散布、物件和场景预览 | 路网、遮罩、地形、实例缓冲、分区选择和视锥裁剪 | [生成地块](addons/ef_pcg/README.md) |

[安装包校验值](packages/SHA256SUMS) · [源码许可](LICENSE) · [测试脚本](tests/verify.py)

## 安装

1. 把所需的 ZIP 解压到项目根目录，保留 `addons/ef_*/` 路径。如果从源码安装，复制对应的整个插件目录即可。
2. 使用 Godot 4.8 标准精度版打开项目，等待首次导入完成，在「项目设置 → 插件」启用对应插件。如果原生库尚未加载，请重启编辑器。
3. 使用 PCG 时，在 3D 视口选择「PCG 工坊 → 新建示例场景」，按 F6 预览。
4. 使用另外四个工坊时，在编辑器顶部选择对应的入口。第一次启用会在 `res://workshop_data/` 补齐示例文件，已有文件会保留。请把这个目录纳入自己游戏的版本管理。

也可以直接导入本仓库的 `project.godot` 试用五个插件。该工程只用于编辑器演示和测试，生成的工作数据在本仓库内已加入 Git 忽略规则。

## 在多个工坊间工作

- **能力与标签**共享 `abilities.json`。在一个入口保存后，切到另一个入口会刷新未修改的数据。检测到磁盘版本变化时会保护未保存的修改。
- **物品**使用 `items.json`，按 ID 绑定能力。单独安装时可选择、覆盖和试算本地能力。与能力工坊合装时，可以从物品跳转到源定义，也可以在能力工坊的更多菜单里查看引用或绑定到当前物品。
- **世界与任务**使用 `world.json` 和 `sites.json`。地图页读取项目提供的世界坐标。联调窗口可独立模拟事件，也可接入游戏指定的场景。物品、能力、角色目录都是可选输入。

- **PCG** 在 `pcg_examples/` 生成独立场景。接入已有地图时，宿主提供地形和资源配置。

编辑器控件、撤销、草稿、校验和宿主事件衔接使用 GDScript。每个插件独立加载自己的原生类，计算入口与数据格式见上表。运行时应在目录更新时构建索引，之后复用实例。

## 平台和导出

| 平台 | 附带库 | 验证范围 |
| --- | --- | --- |
| Windows x86_64 | Release DLL | Godot 4.8 单装、合装、界面渲染、运行时、PCK 加载 |
| Android arm64-v8a、x86_64 | Release SO | 已编译，已检查入口符号和 16 KB 对齐，未经设备运行验证 |

工坊使用 JSON 目录时，将 `workshop_data/*.json` 加入非资源文件包含过滤器，并保留所用插件的 `.gdextension`、目标平台库和 `runtime/`。只导出 PCK 时，需另行随播放器分发原生库。其他平台需要编译对应的库并补充描述文件。

## 构建、打包与测试

Windows 需要 PowerShell 7、Visual Studio C++ 工具链、Python 3、CMake 和 Git。Android 构建另需 Android SDK、NDK 与 Ninja。脚本使用固定版本的 godot-cpp，离线构建可通过 `-Bindings` 指定本地源码目录。单独构建插件的方法见对应目录的 README。

```powershell
./build.ps1 -Target Windows
./build.ps1 -Target All
python package.py
python tests/verify.py --godot "C:/Godot/Godot_v4.8-stable_win64_console.exe" --packages packages
```

测试程序将压缩包解到临时工程，检查每个插件单独启用与五个一起启用的情况。它会切换主屏、编辑和保存示例、检查引用跳转、运行任务试演，验证 PCG 场景保存与重建，并执行运行时测试。

完成一次工程导入后，可运行 `godot --headless --path . --script tests/benchmark.gd`。脚本比较同一能力在两个后端的激活耗时，并测试一万条记录下的物品搜索、标签查询和任务路由。结果取五轮中位数，不含索引建立开销。

## 界面预览

| 世界与任务工坊 | 能力工坊 |
| --- | --- |
| ![任务图与检查器](screenshots/world.png) | ![能力时间轴](screenshots/ability.png) |
| **标签字典** | **物品工坊** |
| ![标签树与直接引用](screenshots/tags.png) | ![物品详情与能力绑定](screenshots/items.png) |

![PCG 工坊的独立示例场景](screenshots/pcg.png)

本仓库沿用 [GNU LGPL 2.1](LICENSE)。每个插件的 `native/godot-cpp-LICENSE.txt` 包含 godot-cpp 的 MIT 许可。
