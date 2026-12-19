# M2a 玩家与世界几何验证

## 运行

按[平地运动验证](平地运动验证.md)配置构建目录后，在仓库根目录运行。独立测试不需要 Godot 或 VM。

```powershell
cmake --build build/standalone --config Release
ctest --test-dir build/standalone -C Release --output-on-failure
cmake --build build/native --config Release --target bot_physics
godot --headless --import
godot --headless -s tests/terrain.gd
godot --headless -s tests/city_geometry.gd
godot terrain_yard.tscn
```

默认入口仍为原机器人测试场。演示场使用方向键移动、空格跳跃、V 沿面朝方向翻越、E 接入或脱离梯子、上下键攀爬、R 回到出生点。向右走到红墙前按 V，翻过后在黄色梯子旁按 E，再按上键到桥面。也可先沿 Z 绕开梯子，从水中进入桥下，观察跳跃净空。左后方悬板用于测试顶头。

## 几何与时序

- [terrain_layout.gd](../terrain_layout.gd) 生成独立验证场的高度样本、河流范围、水位、桥板、墙和梯子。演示的四个 64 米区块以世界原点为公共角点。每块 17×17 个采样点，间隔 4 米。相邻边界不一致时拒绝提交。C++ 按每个网格的同一条对角线分成两片三角形，渲染从原生采样结果构造相同三角形。
- [Terrain](../physics/terrain.hpp) 复用 M2 World 的空间索引、圆扫掠和矩形占地。实体垂直区间与建筑或桥板重叠时才产生水平阻挡。竖向运动先检查脚底或头顶与沿途表面的交点。支撑 ID 为 -1 表示地形，0 表示无支撑，正数为实体表面。高度以脚底为准。水深为水面相对脚底的正高度，水面不提供支撑。
- 每次 tick 推进 1/60 秒。普通移动以不超过 0.1 米的分段分别处理水平扫掠和竖直落地。已提交高度图后，缺少目标区块时返回 false 并保留原状态，供数后可重试。没有任何高度图时沿用平地模型。翻越分为上升、越过和落下三段，开始前检查整条路径，每步重新检测。梯子只允许从合法入口接入，出口受阻时停留在梯上。
- TerrainSpace.spawn 的第二个参数可以配置 radius、height、gravity、jump、climb、vault 和 max_slope。暂取半径 0.32 米、身高 1.75 米、重力 18 米每平方秒、起跳速度 6 米每秒、攀爬速度 2.4 米每秒、可翻高度 1.35 米、坡度上限 0.7（高差除以水平距离）。不具备相应能力的角色将 jump、climb、vault 设为 0。
- 当前单个 TerrainSpace 驱动一名玩家。动态机器人支持不同底高和顶高的阻挡筛选，尚未接入自动地形跟随。涉水减速、游泳和无人机飞控未定义。桥下净空测试使用带高度区间的查询。

## 世界几何迁移

现有城市继续使用原有种子和 CityLayout，不改动已有存档或地貌。[city_geometry.gd](../city_geometry.gd) 接收完整 footprint 和建筑高度，提交给 TerrainSpace。spawn_player 与 tick_player 保护周边区块，远程 cast 与 nearby 同步准备数据后查询。跨区建筑按稳定 ID 引用，最后一个引用消失才释放。查询失败回滚本次新增区块。高低水位暂为 128 和 96 个区块，按访问顺序淘汰。直接调用 ensure_cell 批量预取后应调用 trim。

M2a 阶段覆盖 T06-A。后续进度见[世界几何迁移与 M3 验证](世界几何迁移与M3验证.md)。种子 42 用于校验跨区完整占地、反序重载、缓存回落和玩家实际阻挡，模拟异常数据另测回滚。后续按[世界几何生成器](世界几何生成器.md)先做原生缓存、并发保护及版本化建拆增量，再迁移宏观布局和地块算法。迁移前需建立多种子、边缘、道路和出生点对照记录。演示河道和桥梁没有写入现有城市，流式 3D 场景仍使用原移动路径。
