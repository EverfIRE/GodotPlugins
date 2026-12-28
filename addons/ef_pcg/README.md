# PCG 工坊

适用于 Godot 4.8 标准精度版的 3D 编辑器插件。独立示例依靠程序化模型、材质和 C++ GDExtension 生成道路、地台、护栏、树、草与砾石。无需其他工坊或外部地形资源。

## 第一次使用

1. 把 `ef_pcg.zip` 解压到工程根目录，保留 `addons/ef_pcg/` 路径。在项目设置的「插件」中启用「PCG 工坊」。首次导入后若尚未加载扩展，重新打开编辑器。
2. 在 3D 视口顶部选择「PCG 工坊 → 新建示例场景」。场景保存在 `res://pcg_examples/`，同名文件会自动增加编号。按 F6 查看全景。
3. 在工作台选道路、地台、护栏、散布区或物件。单击放置控制点，Enter 完成，Backspace 退回一点，Esc 取消。拖动时按 Shift 吸附。可通过编辑器撤销和重做。
4. 修改曲线宽度、随机种子、避让距离或实例模型后重建。保存的是曲线、参数和资源引用，生成的网格与 MultiMesh 在加载时重建。相邻散布区使用同一世界网格，调整一处障碍不会重排其他单元。

## 程序接口

```gdscript
const PCG = preload("res://addons/ef_pcg/backend.gd")

func make_plot(mesh: Mesh) -> MultiMesh:
    var bounds := Rect2(-16, -16, 32, 32)
    var road := PackedVector2Array([Vector2(-20, 0), Vector2(20, 0)])
    var points: PackedVector3Array = PCG.core.scatter(bounds, 1.5, 813, 0.62, [road], 2.0)
    var batch := MultiMesh.new()
    batch.transform_format = MultiMesh.TRANSFORM_3D
    batch.mesh = mesh
    batch.instance_count = points.size()
    if batch.instance_count:
        batch.buffer = PCG.core.instance_buffer(points, bounds.get_center(), 1.5, 813, 1.0)
    return batch
```

将返回值交给位于地块中心的 MultiMeshInstance3D。调用前可通过 `ClassDB.class_exists(&"EFPCGCore")` 确认扩展已加载。坐标平面为 XZ，区域包含最小边且排除最大边。间距须大于零，密度取 0 到 1，留白距离以米计。每批最多一百万个候选单元，超限请按相同间距和种子切分区域。遮挡物可以是点、两点线段或封闭多边形。

| 原生类 | 输入与职责 |
| --- | --- |
| `EFPCGCore` | 稳定散布、实例矩阵、分区选择与卸载缓冲、路径平滑、路面 UV 和接缝通道 |
| `EFPCGRaster` | 8 位遮罩多边形填充、地形整平解算和笔刷样本，撤销记录由宿主保存 |
| `EFPCGClusters` | 根据实例包围盒建立分层索引，批量查询视锥可见叶节点 |
| `EFPCGMeadow` | 按页筛选草地候选，保留原始序号和手工编辑，输出紧凑的实例缓冲 |

## 接入已有地图

`studio/` 是通用工作台。宿主可复用 `surface.gd`、`rail_path.gd`、`road_sections.gd`、`region_selection.gd` 等模块，自行保留项目入口和旧场景脚本。修改 `profile.gd` 与 `ecology_profile.gd` 指定项目材质、地形数据、生态规则和节点映射。保留旧曲线元数据和稳定对象 ID，升级时保留宿主配置。

带地形的分区烘焙、整平、流送接口需要另装 Terrain3D，并提供带 EditableGround、RoadNetwork、Pavements 及相应回调的宿主地图。示例场景独立运行，不包含这些工程专用资源。分区缓存按输入签名复用，源地图和手调记录需另行保存。跨分区笔刷等不满足原生批处理条件的操作走脚本路径。通用散布需要原生库。

## 构建和验证

预编译库覆盖 Windows x86_64、Android arm64-v8a 和 x86_64。使用 CMake 3.22 以上和 C++17 工具链。单独在工程根目录构建 Windows 版本可执行以下命令。

```powershell
cmake -S addons/ef_pcg/native -B .build/pcg -A x64 -DCMAKE_POLICY_VERSION_MINIMUM=3.10
cmake --build .build/pcg --config Release --parallel
cmake --install .build/pcg --config Release --prefix addons/ef_pcg
```

默认获取固定版本的 godot-cpp，也可用 `-DFETCHCONTENT_SOURCE_DIR_GODOTCPP=...` 指向本地副本。其他平台需构建目标库并在 `ef_pcg.gdextension` 添加对应条目。导出时保留目标动态库、扩展清单、引用脚本、材质、着色器和项目输入资源。

源码仓库提供 `tests/pcg_core.gd`、`pcg_raster.gd`、`pcg_meadow.gd`、`pcg_clusters.gd` 和 `pcg_editor.gd`。导入仓库工程后可执行 `godot --headless --script res://tests/pcg_core.gd`。栅格、草地和裁剪测试可追加 `-- --benchmark`。运行 `python tests/verify.py --packages packages` 检查安装包、工作台、示例保存和插件共存。
