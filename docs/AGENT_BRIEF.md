# moon-stage 项目交接与开发说明（Agent Brief）

最后更新：2026-11-29，对应已发布的 `0.3.1`（`moon.mod` 为 `0.3.1`，tag `v0.3.1`，
mooncakes.io 可见；发布包可由 tag 逐字节重建）。发布前的浏览器 27/27 验收记录见 `docs/ROADMAP.md` 的 A6。0.3
的逐项待办见 `docs/ROADMAP.md`；0.1/0.2 的历史内容见 `CHANGELOG.md`。

这份文档给后续接手项目的 agent 使用：先读它建立整体认识，再按文末的入口读代码。它描述
**当前事实**、**架构约束**和**建议路线**；其中"公开方向"与"建议优先级"分开标注，不要把
建议当成已承诺的版本内容。

## 1. 项目是什么

moon-stage 是 MoonBit 生态中的 HTML-in-Canvas 场景图库。它把真实 DOM 元素调度进
`<canvas content="drawable">`，由场景图决定每个元素的绘制位置、层级、裁剪、可见性、
透明度，以及（0.2 起）矢量路径的绘制位置，同时保留真实 DOM 的输入、焦点、Ctrl+F
搜索和可访问性。

核心调度器是一个零 FFI 的纯函数：

```text
(Scene, Viewport) -> PaintPlan
```

同一份 `PaintPlan` 可以由两个后端执行：

- `stage::Stage`：Canvas 2D，使用 `drawElementImage` 等 HTML-in-Canvas API；
- `fallback::OverlayStage`：DOM 叠加层，用 CSS `transform` / `clip-path` /
  `visibility` / `opacity` 执行同一份计划。

`fallback::mount_any` 自动选择后端；`Mounted` 门面转发完整的场景 API，因此业务代码
不需要按后端分支。

目标应用：白板、看板、节点编辑器、低代码画布、Web IDE、可视化分析工具等
"DOM 型画布应用"。

### 非目标

- 不是 UI 组件库，也不是布局引擎：flex/grid、字体、颜色仍由 CSS 负责。
- 不是完整的节点编辑器/图算法框架：图模型、端口、连线路由、撤销、后端执行由应用层实现。
- 不是自由绘制/游戏渲染引擎：大量图形、粒子和 WebGL 场景应使用 Pixi/Konva 等。
- 不负责 ComfyUI 类产品的模型加载、队列和执行后端。

## 2. 关键事实

| 项 | 值 |
|---|---|
| 模块名 | `allenli178/moon-stage` |
| 版本 | `0.3.1`（已发布：`v0.3.1` tag 重建出的包 sha256 与注册表一致） |
| 上一版本 | `0.2.0`，2026-11-25（`v0.2.0`） |
| 许可证 | Apache-2.0 |
| 仓库 | https://github.com/allenli178/moon-stage（主；gitcode 同源镜像） |
| 注册表 | https://mooncakes.io/docs/allenli178/moon-stage |
| 首选目标 | `js`（`driver` / `stage` / `fallback` 仅支持 js） |
| 后端无关包 | `geom`、`core`（可在 wasm-gc / native 编译） |
| 浏览器 | Chrome 158 起无需 flag（macOS 实测）；更早版本用实验开关或 origin trial；无 API 时走 DOM overlay |

0.1 冻结的公开面：`SceneNode`、`HtmlProps`、`PaintPlan`、`Scene`、`Stage`、
`OverlayStage`、`Mounted`、命中测试语义。0.2 只做**增量扩展**：新增 `Path` /
`ScenePath` / `PathStrokeStyle` / `PathFillStyle` / `PlanOp::StrokePath` /
`PlanOp::FillPath` / `Scene::set_paths` / `Scene::set_cull` / `stage::PathLayer`，
没有删除或改变任何 0.1 形状（`.mbti` diff 为纯新增）。0.3 继续增量加入路径命中、
组路径、benchmark 拆分与 `geom.PathBuilder`（`.mbti` 删除行为 0）。后续版本同样默认
增量，确需破坏性修改时必须升 minor 并在 CHANGELOG 说明迁移方式。

## 3. 架构

### 3.1 包依赖

```mermaid
flowchart LR
  GEOM["geom<br/>Mat3 / Vec2 / Rect / Polygon / Path"] --> CORE["core<br/>Scene + PaintPlan"]
  GEOM --> STAGE["stage<br/>Canvas runner"]
  CORE --> STAGE
  DRIVER["driver<br/>extern js FFI"] --> STAGE
  CORE --> FALL["fallback<br/>OverlayStage + mount_any"]
  GEOM --> FALL
  DRIVER --> FALL
  STAGE --> FALL
  STAGE --> APP["apps / cmd demos"]
  FALL --> APP
```

实际 `moon.pkg` 依赖：

- `geom`：仅依赖 `moonbitlang/core/math`，测试用 `internal/fuzz`；
- `core`：依赖 `geom`，测试用 `internal/fuzz`；
- `driver`：无包依赖，`supported_targets = "js"`；
- `stage`：依赖 `core`、`geom`、`driver`，仅 js；
- `fallback`：依赖 `core`、`geom`、`driver`、`stage`，仅 js；
- `internal/fuzz`：测试辅助 RNG；
- `internal/run`：两个 runner 共享的纯逻辑（裁剪栈快照、裁剪包含判定、透明度乘积、overlay 的 CSS 字符串），仅依赖 `geom`，可在任意 target 上测试；
- 根包：目前是占位包，`moon.pkg` 引入 `geom`、`core` 并关闭 unused 警告；
  实际公开 API 在各子包，根包没有对外导出的场景 API；
- `cmd/*`：js 可执行示例。

### 3.2 数据流

```mermaid
flowchart LR
  TREE["SceneNode tree<br/>Html / Group / Clip"] --> SCENE["Scene<br/>dirty set + props overrides + paths"]
  VP["Viewport<br/>CSS size + dpr"] --> PLAN
  SCENE --> PLAN["plan_paint<br/>pure function"]
  PLAN --> PP["PaintPlan<br/>ops + hit_stack"]
  PP --> CANVAS["Stage<br/>Canvas 2D"]
  PP --> OVERLAY["OverlayStage<br/>DOM overlay + band canvases"]
```

`PaintPlan` 的操作类型（0.2 全集）：

- `DrawElement`：按目标矩形绘制元素快照；
- `DrawElementTransformed`：旋转/斜切时在 CTM 下绘制；
- `UpdateGeometry`：手动同步元素几何（可带 clip / preserve 语义）；
- `ClearGeometry`：清除隐藏元素的浏览器几何；
- `PushClip` / `PopClip`：裁剪栈；
- `PushOpacity` / `PopOpacity`：透明度栈；
- `StrokePath` / `FillPath`：矢量路径（0.2 新增），永不进入 `hit_stack`。

### 3.3 各包职责

| 包 | 职责 | 关键文件 |
|---|---|---|
| `geom` | 2D 仿射几何、AABB、四边形、多边形裁剪、点/矩形关系、路径模型（命令、bounds、flatten、距离） | `mat3.mbt`、`rect.mbt`、`vec2.mbt`、`polygon.mbt`、`path.mbt` |
| `core` | 场景树、props 覆盖表、脏集、相机、组、裁剪、可见性、透明度、根/组路径、视口剔除、计划生成、命中栈 | `node.mbt`、`scene.mbt`、`plan_paint.mbt`、`plan.mbt`、`path_hit.mbt` |
| `driver` | `extern "js"` 薄壳：HTML-in-Canvas、Canvas2D（含 path 调用）、DOM、指针、ResizeObserver、特性检测、动画 | `canvas_hic.mbt`、`canvas_path.mbt`、`feature_detect.mbt`、`pointer_events.mbt`、`resize_observer.mbt`、`dom_utils.mbt` |
| `stage` | Canvas 运行器：挂载、绑定、重绘（含路径）、相机、组变换、命中、独立 `PathLayer`、卸载 | `stage.mbt`、`path_layer.mbt` |
| `fallback` | DOM 叠加层运行器（含 band canvas 路径带）、自动后端选择、统一门面 | `fallback.mbt`、`mount.mbt` |
| `internal/fuzz` | 测试用确定性 RNG | `rng.mbt` |
| `internal/run` | runner 共享的纯决策：裁剪/透明度/CSS 字符串，`stage`、`fallback` 都委托给它 | `run.mbt` |
| `cmd/*` | 9 个可运行示例：hello、drag、kanban、whiteboard、camera、fallback、paths、bench、glass | 各自的 `main.mbt` + `index.html` |
| `e2e` | CDP 无头浏览器验收 | `accept.mjs`、`cdp.mjs` |

### 3.4 更新与渲染语义

这是改代码前最需要理解的约束。

- **坐标空间**：
  - 场景坐标使用 canvas CSS 像素；
  - `PaintPlan` 的目标矩形是设备像素（CSS × `dpr`）；
  - `canvasTransform` / `updateElementGeometry` 的几何值保持 CSS 像素（符合规范）；
  - `Stage::hit_test` 接收 canvas CSS 像素坐标；
  - 相机在根节点之前生效：`screen = camera × node`；路径同样以相机为前缀。
- **属性更新**：
  - `Scene::replace_props` 写入 O(1) 覆盖表并标记节点 dirty，不重建树；
  - `Stage::set_props` = 改一个节点 + 同步重绘 + `requestPaint`；
  - `Stage::set_props_many` = 批量应用，只重绘一次；
  - `Stage::set_scene` = 重建 Scene、全部 dirty、重置内部命中栈；
  - `Scene::set_paths` / `Scene::set_group_paths` 会复制传入数组（调用方可以复用缓冲区）。
- **每帧语义**：
  - 每次 paint 都会重新生成计划，并对所有可见元素发 draw；
  - dirty 集主要控制 `UpdateGeometry` 的发射（`preserve_hit_order`、`clip` 节点）；
  - 普通 `DrawElement` 会由浏览器自动同步几何；
  - 因此它是"全量重绘 + 增量属性/几何更新"，不是脏矩形渲染。
- **顺序与命中**：
  - 每个 group 的子节点按 `z` 稳定排序（相同 `z` 保持文档顺序）；
  - 组路径与所有者的直接子节点按 `z` 合并，相同 `z` 时子节点优先、组路径保持数组顺序；
  - 根层同 `z` 优先级为根子节点 → 根组拥有的路径 → 旧 `set_paths` 根路径；
  - `hit_stack` 从前到后；根/组路径都不占命中槽；
  - 旋转/斜切节点按逆变换后的四边形命中，AABB 只用于轴对齐路径；
  - 裁剪栈会过滤局部命中，`canvasClip` 让原生命中/a11y 几何也止于裁剪边界。
- **视口剔除**：
  - `Scene::set_cull(Some(margin))` 开启，默认关闭；margin 是迟滞带，连续手势不会每帧重算成员资格；
  - 剔除叶子（`Html`）与根/组路径：组/裁剪子树始终遍历；路径按 `bounds` 外扩线宽
    （miter 极限 5×line_width）后，经完整合成矩阵变换再比较，相交才保留 op；
  - 被剔除的叶子从绘制集合消失，既有 teardown 会清几何、移出命中栈；回到视口按 dirty 重建显式几何；
  - 视口变化会让全场景 dirty，避免新露出的叶子缺几何。
- **时序**：
  - 不要在 paint 回调里改 DOM；规范规定 DOM 变更在下一个渲染更新生效；
  - 输入事件里改场景，再 `set_props` / `set_scene` 触发重绘。
- **路径**：
  - `ScenePath` = `z` + `Mat3` + `Path` + `PathStyle`；`m` 映射路径局部空间到 owner 空间；
  - 旧 `set_paths` 仍是根级路径，使用 `camera × m`，不继承根组变换；
  - `set_group_paths(gid, paths)` 只接受命名 `Group`/`Clip`，使用
    `camera × 祖先 × owner × m`，继承裁剪、显隐和透明度；空列表移除所有权，非法 id 返回 false；
  - 组路径与该 owner 的直接子节点按 `z` 合并，同 `z` 子节点先画；路径不进入 `SceneNode`，因此
    0.1 树形状不变；无组路径时恢复原快速路径；
  - `hit_paths` / `hit_group_paths` 提供独立 stroke 命中：屏幕像素容差、按完整矩阵缩放折算、
    按 `z` 降序再按 owner 内数组索引降序返回；不应用视口剔除或透明度；
  - 组路径命中要求 owner 与所有祖先可见、每个继承 clip 都包含逆变换后的查询点；奇异矩阵返回空；
    旧根路径仍只受根组显隐和根 clip 影响；
  - 填充路径暂不支持命中，dash 间隙仍按中心线命中，两类路径都不进入 `hit_stack`；
  - `Path::subpaths` / `Path::distance_to` 保证 `MoveTo` 之间的空隙不算几何（点网格不会被连成锯齿）。
- **数组所有权（新增 API 必须按此审查）**：
  - 场景**收进**的数组一律拷贝：`set_paths`、`set_group_paths` 都复制外层数组，调用方可以复用缓冲区；
  - 场景**交出**的数组也必须拷贝：`Scene::paths()` 返回副本（曾经的缺陷：直接返回内部数组，
    调用方 `clear()` 会让已排期的计划少画一条路径）；
  - 已有 getter 均安全：`PaintPlan::draw_order`、`Path::flatten`、`Rect::to_quad`、
    `PathStrokeStyle::make` 都新建数组；
  - **按值共享的例外**：`Path` 是值类型，但它的 `cmds` 是 `pub(all)` 数组。`set_paths` 之后
    再改 `path.cmds` 仍会改到场景内的路径；`PathStrokeStyle` 用字面量构造时 `dash` 同样会
    别名调用方数组，只有 `PathStrokeStyle::make` 会拷贝。**规则：交给场景的对象视为不可变。**
    计划把 `Path.cmds` 收窄为 `priv`（破坏性，最早 0.5）从根上消除这条规则。

### 3.5 双后端

- **Canvas 后端**：`Stage::mount` 检查 2D context 与 HTML-in-Canvas 特性，设置
  `content="drawable"`，安装 paint handler 和 device-pixel ResizeObserver；`bind` 把
  `NodeId` 映射到元素并观察尺寸；重绘时路径在其 CTM 下 stroke/fill（CTM 必须先于
  构建路径，否则会被二次变换）。
- **Overlay 后端**：`OverlayStage::mount` 用同一个 canvas 作为尺寸参照；`bind` 会把
  元素 **移动** 到 overlay 容器并改成绝对定位；重绘时应用 CSS transform、`clip-path`、
  `visibility`、`opacity`。连续的一段路径 op 合并成一张绝对定位的 band canvas，
  `z-index` 与卡片交错，保证两个后端视觉顺序一致。
- **自动选择**：`mount_any(canvas~, overlay~)` 优先 Canvas，失败则 Overlay；`Mounted`
  转发 `bind`、`set_scene`、`set_props(_many)`、相机、组、路径、剔除、命中、卸载。
- **重要副作用**：overlay 会重新挂载节点 DOM。如果 React/Vue 同时持有这些节点，可能
  出现"框架把节点移回去"的冲突。推荐让 MoonBit 持有画布内节点，或保证该子树不被框架
  重排。

## 4. 质量与验证

当前基线（2026-11-29，0.3.1；0.2 tag 为 87 项测试）：

- `moon check --deny-warn` 与 `moon check --target all --deny-warn` 通过；
- `moon test`：168/168 通过（含 README 文档测试、`internal/run` 的 runner 纯逻辑测试，
  以及 `core/plan_op_test.mbt` 对 `PlanOp::approx_eq` 各分支的逐字段断言）；
- `moon fmt --check` 通过；
- `moon info` 后 `.mbti` 仅包含路径命中、组路径与 runner 透传等预期新增；
- 9 个示例 `--target js` 构建通过；
- `e2e/accept.mjs`：27 项无头验收通过（19 项 Canvas 条件检查 + 8 项常驻检查），
  whiteboard 内部 26 项自检，双后端差分 4/4；I28 同时验证 Canvas/overlay 自检、
  品红像素和 band 位于卡片之上；
- `e2e/local.sh`：默认命令真实跑通 27/27；浏览器缺失、端口占用、验收失败和
  成功退出的快速失败/清理行为均有实测；SIGTERM 可中断验收，挂死进程在 90 秒
  总时限后非零退出并清理；
- 覆盖率门禁：`moon coverage analyze` + `e2e/coverage_gate.mjs` 在 CI 中执行，
  后端无关包（`core`/`geom`/`internal`）低于 90% 或任一文件掉到 0 即失败；实测
  93.3%（871/934 行），`core/plan.mbt` 由 48% 提升到 96%；
- 打包可复现：`e2e/check_file_modes.mjs` 拦住不可被组/其他读取的跟踪文件，
  CI 再验证"同一棵树连续两次 `moon package` 逐字节相同"；`v0.3.1` tag 重建出的
  包 sha256 与注册表一致（0.3.0 曾因本机 umask 导致仓库根 4 个文件是 0600，
  内容相同但归档不逐字节一致）；
- `SIMULATE_NO_CANVAS=1`：8 项常驻检查通过、19 项 Canvas 条件检查按预期跳过、0 失败；
- 不变量矩阵 I1–I28（计划确定性、矩阵性质、命中栈、浏览器几何对拍、旋转、裁剪、
  相机、组、可见性、透明度、白板、路径、剔除、overlay 路径带、节点拖拽重连边、
  路径命中/选中/删除、bench 拆分计时、组路径双后端）；
- CI：`.github/workflows/ci.yml` 执行 `moon check --deny-warn`、`moon test`、
  JS 构建（复制 9 个 demo 产物）和验收套件。

基准（计划 + draw 调用，不含异步光栅/合成）：

- 1000 张卡：约 0.8 / 0.86 ms 每帧；
- 5000 张：约 4.5–5.0 ms；
- `?spread=1` 宽板：10000 张 13.4 ms、20000 张 29.9 ms、50000 张 87.6 ms
  （约 1.3–1.8 µs/元素，含 replan + `drawElementImage`）；
- 5000 张堆叠命中栈优化：154 ms → 8.1 ms；
- 视口剔除 `?cull=1&margin=120`（提交侧，p50/p95）：10k 节点
  33.5/37.5 ms → 5.0/6.2 ms；50k 节点 243.4/275.0 ms → 37.9/46.1 ms（约 6.4x）；
- 路径剔除 `cmd/bench/?paths=N&cull=1`（Edge 158 / macOS，无元素快照，提交侧 p50/p95）：
  10k 边 1.80/2.50 ms → 1.20/2.10 ms；20k 边 3.70/5.80 ms → 2.10/3.70 ms；
- `?split=1` 拆分（Edge 158.0.4370.33 / Apple M5，release build，avg ms）：
  5k 堆叠 plan 2.16 / execute 24.09 / draw FFI 21.80 / runner 2.29；50k 宽板
  31.33 / 75.34 / 44.51 / 30.82；50k 宽板开剔除后 8.83 / 4.37 / 2.24 / 2.13。
  完整 p50/p95 与默认模式对照见 README「Split attribution」；
- T5 无组路径 A/B（同源码、release、Edge 158 / Apple M5，三次中位数）：5k 堆叠
  avg 23.51 → 23.57 ms、plan 2.07 → 2.08 ms；10k 宽板开剔除 avg 1.63 → 1.64 ms、
  plan 1.20 → 1.20 ms，差异在观察噪声内；
- 看板示例 gzip 36.8 KB，零运行时依赖。

这些数字是**提交侧成本**，不能直接当作端到端 FPS。做性能结论时必须同时测浏览器
光栅/合成和 overlay FPS。`?split=1` 是近似归因：每次 draw 的包装器含两次
`performance.now()`，配对实测总耗时比默认模式高约 3–11%；它不含异步光栅/合成，
且 split 的总计时边界从 `Stage::set_props` 开始，默认模式还包含此前的 props 查询与矩阵构造。

## 5. 当前边界与已知坑

- `extern "js"` 只支持 js 后端；`geom` / `core` 可编到 wasm-gc / native。
- 根/组路径是两套所有权：`set_paths` 只走 `camera × m`；`set_group_paths` 继承 owner 的
  完整祖先状态。组路径只与 owner 的直接子节点合并，不是后代节点的全局 z 层。
- 路径命中是独立查询：`hit_paths` / `hit_group_paths` 只报 strokes，`FillPath` 尚不支持
  （无 points-in-polygon），dash 被忽略（间隙也算命中），路径仍不进入 `hit_stack`。
- 剔除跳过叶子与根/组路径；组/裁剪子树始终遍历；`dest_of` 的语义收窄为"本帧是否被绘制"。
- overlay 上交替的路径/卡片段会一段生成一张 band canvas；批处理 `set_paths` 可降低
  band 数量。
- 透明度是逐元素 alpha，不是离屏组组合成；组透明度不会像 CSS 图层那样整体合成。
- 旋转节点是快照经 CTM 绘制，不会按旋转后分辨率重新光栅化，极限放大略糊。
- WebGPU 元素纹理路径需要 paint record；当前 `glass` demo 在拿不到时降级为几何同步。
- `preserve_hit_order` 由 `hit_stack_next` 纯函数建模；canvas 与 overlay 的命中语义不同。
- `set_scene` 会重置本地命中栈；如果调用方在重建后继续复用浏览器几何，需要重新
  bind/清理。
- HTML-in-Canvas 仍是实验特性；生产必须接受 overlay 回退（`?backend=overlay` 可强制验证）。
- 原生 `<select>` 弹层、IME、跨域图片/视频等浏览器顶层或媒体行为，需要在目标版本实测；
  这些不属于库的保证范围。
- 不提供图模型、端口、连线路由、撤销、序列化、节点执行；这些是应用层职责。

## 6. 开发约定

- MoonBit 代码按 `///|` 分块；块之间尽量独立，便于重构。
- 新增/修改公开 API 后运行 `moon info && moon fmt`，检查 `.mbti` diff 是否符合预期；
  不要手改生成的 `.mbti`。
- 运行 `moon test`；输出变化时用 `moon test --update` 更新快照。
- 稳定结果优先 `assert_eq` / `assert_true(pattern is ...)`；结构化调试输出用
  `debug_inspect`。
- 保持 `core` / `geom` 纯函数、无 FFI；浏览器相关代码只放在 `driver`。
- 新增 `PlanOp` 必须**两个后端都实现**并补测试；涉及浏览器行为的能力要加
  `e2e/accept.mjs` 条目或 demo 自检。
- 新公开能力至少要有：单元测试、README/API 说明、CHANGELOG 条目；公开 API 变化同步
  更新本文件与 README。
- 不引入运行时依赖，保持包体和启动成本；性能相关改动先跑 `cmd/bench` 对比，并给出
  before/after 数字。
- 许可证是 Apache-2.0；新增文件需兼容该许可证。
- 示例构建：

```bash
moon build --target js cmd/kanban
# 产物在 _build/js/<profile>/build/cmd/kanban/kanban.js
# 复制到 index.html 同目录后通过 http 提供（9 个 demo 都要复制）
```

- 本机无头验收（自动构建/复制 9 个 demo、探测 Chrome/Edge、起服务、跑完清理）：

```bash
./e2e/local.sh    # 目标 27/27
# 可选：BROWSER=/path/to/browser HTTP_PORT=8765 CDP_PORT=9333 ./e2e/local.sh
```

需要 MoonBit、Node ≥ 22、Python 3、curl 和空闲端口；浏览器 profile、日志与
服务进程由脚本管理，验收设 90 秒总时限。失败时打印 HTTP/浏览器日志尾部，退出或
中断只清理自己启动的资源。手工启动服务/CDP 后直接运行 `node e2e/accept.mjs`
的方式仍保留；CI 不变。

- CI 是发布门禁：`.github/workflows/ci.yml` 必须保持绿。

## 7. 后续计划

> 逐项待办、验收标准与执行顺序见 **`docs/ROADMAP.md`**。本节只保留决策结论，
> 不重复任务清单。

### 7.1 公开方向（来自 README "Still deferred"）

按增量方式推进，不代表版本承诺：

- 真正的组组合成（离屏层）用于透明度；
- FFI 批处理（每帧 `drawElementImage` 次数仍是主要提交成本）；
- OffscreenCanvas / worker 快照路径；
- 键盘焦点模型与多指手势；
- wasm-gc 调度核心的宿主 FFI 绑定；
- WebGPU 绑定包。

### 7.2 0.3 计划（2026-11-25 确定）

主题：**让路径成为可交互的一等图元**，同时补齐文档债。

| 优先级 | 任务 | 为什么 | 影响范围 | 验收 |
|---|---|---|---|---|
| P0（已完成） | 恢复并更新 `docs/AGENT_BRIEF.md`；把 CHANGELOG 的 `Unreleased` 归位到 0.1.0 | AGENTS.md 指向的入口文件缺失；0.1.0 发布时白板与性能条目停留在 `Unreleased` | `docs`、`CHANGELOG` | 文档与 0.2 事实一致；0.1.0 段落含白板/性能/bench 条目 |
| P0（已完成） | 路径命中 API：`Scene::hit_paths(point, tolerance~)` 纯查询 + `Stage`/`Mounted` 透传 | 节点编辑器的边必须可点选/删除；当前只能应用层手搓 | `core`、`stage`、`fallback`（透传） | 15 项纯测试 + demo `?pathhit=1` + e2e I26（当时总验收 26/26） |
| P0（已完成） | 路径视口剔除：`set_cull` 覆盖路径，bounds 经 camera×m 变换后与扩展视口比较，按线宽外扩 | 大图里大量视口外连线仍会发 op | `core` | 7 项纯测试 + bench `?paths=10k/20k` 前后数字 |
| P1（已完成） | `cmd/bench` 加 `?split=1`：拆分 plan / ops 执行 / FFI 调用耗时 | 决定 FFI 批处理是否值得做，并估计优化上限 | `cmd/bench` | 镜像 `Scene` + 页面包装器，输出 avg/p50/p95 与调用数；I27 + 6 组实测，数字写入 README 基准段 |
| P1（已完成） | 组内/裁剪内路径：`Scene::set_group_paths(gid, paths~)` / `hit_group_paths`（方案 A，不改 `ScenePath` 形状） | 节点内装饰、mini-map、组内参考线需要跟随组变换/裁剪 | `core`、`stage`、`fallback` | 13 项组路径/命中测试；双后端 demo 自检；overlay band 位于卡片之上；I28 |
| P2（已完成） | `e2e/local.sh`：自动探测 Chrome/Edge、起服务、跑完清理 | 本机只有 Edge，且需要 `--no-sandbox`；手拼参数容易出错 | `e2e` | 默认命令 27/27；端口冲突快速失败；成功/失败均释放进程与临时文件 |

T1–T6 已完成，内容已从 `Unreleased` 归位到 `CHANGELOG.md` 的 `0.3.0` 段；当前测试
168 项。0.3 收尾的发布检查项（含浏览器验收门禁 A6）见 `docs/ROADMAP.md`。组路径空列表走
原计划快速路径，同源码 release A/B 未见无组路径场景的有意义回退（10k 剔除场景 plan
中位数均为 1.20 ms）。

### 7.3 设计注意点

- **路径命中不进 `hit_stack`**：`hit_stack` 的类型与语义是 0.1 冻结面，塞入路径要么改
  `NodeId` 语义，要么改公开枚举，属于破坏性变更。做成独立查询更便宜也更诚实：
  `hit_test` 继续只回答"哪个元素"，路径命中单独回答"哪条边"。
- **根路径可见性**：`hit_paths` 与 `plan_paint` 共用根组隐藏和有效组矩阵判断；根组隐藏
  时无命中，根 `Clip` 按查询点过滤。透明度为 0 仍可命中，嵌套组显隐不影响根路径。
- **bench 拆分边界**：镜像 `Scene` 测纯 plan；`Stage::set_props` 测总提交；
  `execute = total - plan`，页面包装器测 draw FFI，`runner = execute - draw_ffi`。
  包装器开销与真实 runner 内计划都会进入 residual，不能把 `runner` 当成纯 op 分发成本。
  各组件独立计时，派生 `execute`/`runner` 在极短场景可能略微为负；I27 要求直接时长
  非负、所有字段有限且收支精确，不要求 residual 非负。
- **容差单位**：指针容差按屏幕 CSS 像素给出，按相机（以及路径 `m`）的缩放折算到路径
  局部空间，保证缩放后手感一致；非均匀缩放用 `sqrt(|det|)` 近似并在文档说明。
- **剔除与线宽**：路径 `bounds` 不含描边宽度，剔除时按 5×`line_width` 外扩（覆盖
  Canvas2D 默认 miterLimit=10 的斜接尖角与方头端帽），否则贴边的粗线会被误剔。
- **组内路径**：已采用方案 A（`set_group_paths`），不改变 `ScenePath` 公开结构；方案 B 给
  `ScenePath` 加 `parent` 字段会破坏字面量构造，因此不采用。根/组同 `z` 优先级固定为
  根子节点 → 根组路径 → 旧根路径，组内同 `z` 为子节点 → 组路径。
- **fill 命中**：`geom` 目前没有 even-odd 点在多边形内判定，fill 路径命中先不做，只做
  stroke；要做时补多边形包含判定并覆盖自交路径。

### 7.4 已决定的问题（2026-11-26 维护者确认）

以下三项曾列为"待确认"，现已定案，后续 agent 按此执行，不必再问：

- **fill 路径命中**：0.3 / 0.4 都不做。重新评估的触发条件是出现"点击填充区域"的真实需求；
  届时先补 `geom` 的 even-odd / nonzero 点在多边形内判定，并覆盖自交路径用例。
- **FFI 批处理**：排在 **0.4**，0.3 不做。注意 `?split=1` 的归因：5k 堆叠场景 draw FFI
  占 split 总耗时约 83%，10k 宽板约 49%，但 50k 宽板开剔除后 plan 占约 67%、FFI 仅约 17%
  ——批处理只对"多数卡片可见"的场景有效，落地时必须写明适用范围。
- **0.3 兼容性**：继续保持 0.1 公开面的**纯增量**兼容（`.mbti` diff 删除行必须为 0）。
  破坏性修改（例如把 `Path.cmds` 收窄为 `priv`）最早排到 0.5，并升 minor + 写迁移说明。

## 8. 新 agent 的入口

按这个顺序读：

1. `README.mbt.md`：公开 API、示例、验证矩阵、已知边界；
2. `CHANGELOG.md`：0.1 / 0.2 的实际交付内容；
3. 本文件：架构约束和后续计划；逐项待办见 `docs/ROADMAP.md`；
4. `core/plan_paint.mbt` + `core/scene.mbt`：调度器、脏集、路径合并、剔除；
5. `stage/stage.mbt`：Canvas 运行器与交互入口；
6. `fallback/fallback.mbt` + `fallback/mount.mbt`：overlay、band canvas、自动后端；
7. `e2e/accept.mjs`：浏览器验收的真实断言。

按任务选参考实现：

- 相机、命名组、列拖拽、适配视图：`cmd/kanban/main.mbt`；
- 模型、选中、手柄、缩放/旋转、撤销、持久化：`cmd/whiteboard/*.mbt`；
- 路径、组路径（`?grouppaths=1`）、两条路径路线、剔除与节点拖拽：`cmd/paths/main.mbt`；
- 双后端切换、裁剪/可见性/透明度对照：`cmd/fallback/main.mbt`；
- 最小挂载与 paint 循环：`cmd/hello/main.mbt`；
- 性能基准（含 `?spread` / `?cull` / `?split=1`）：`cmd/bench/main.mbt`。

### 完成定义（DoD）

提交前至少确认：

```bash
moon check --deny-warn
moon test
moon fmt --check
moon info          # .mbti 无意外 diff
moon build --target js cmd/<touched-demo>
```

涉及浏览器行为时运行 `./e2e/local.sh`，目标是 27/27（Chrome/Edge 158；脚本已带
`--no-sandbox`）。公开 API 变化必须同步 README、CHANGELOG 和测试；新增 `PlanOp` 必须
两个后端都实现并覆盖测试；性能改动必须给出 before/after 数字。

## 9. 术语表

- **NodeId**：场景节点 id；`Html` 节点绑定到 DOM 元素时使用。
- **HtmlProps**：`size`、`transform`、`z`、`clip`、`preserve_hit_order`。
- **PaintPlan**：一次绘制的纯数据结果，包含 ops 和命中栈。
- **PlanOp**：计划中的单个操作（绘制、几何更新、裁剪、透明度、路径）。
- **runner**：执行计划的运行时，目前是 `Stage`（Canvas）和 `OverlayStage`（DOM）。
- **ScenePath**：根/组路径条目（`z` + `Mat3` + `Path` + `PathStyle`）。
- **PathHit**：`hit_paths` / `hit_group_paths` 的返回项；`index` 指向对应 owner 的路径数组，
  另含屏幕像素 `distance`、`z`。
- **PathStrokeStyle**：颜色、线宽、dash、cap、join。
- **band canvas**：overlay 后端为一段连续路径 op 生成的一张绝对定位 canvas。
- **preserve_hit_order**：绘制时保留元素在浏览器命中栈中的既有槽位。
- **canvasClip**：同步给浏览器的裁剪几何，让原生命中/a11y 也止于裁剪边界。
- **cull margin**：视口剔除的迟滞带（CSS 像素），`set_cull(Some(margin))` 开启。
- **dpr**：device pixel ratio；目标矩形用设备像素，几何变换用 CSS 像素。
- **overlay**：DOM 叠加层回退后端；会重新挂载节点 DOM。
- **all_dirty**：相机、结构或组变化时标记全部节点需要重新计算几何。
