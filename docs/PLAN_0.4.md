# moon-stage 项目评审与 0.4 功能开发计划

- 评审日期：2026-12-14
- 评审基线：`main` @ `f654036`（0.3.1 已发布）
- 文档定位：给维护者与全栈工程师的**执行计划**。已定决策仍以
  `docs/ROADMAP.md` §5 为准；本文把"候选"拆成可验收的任务卡，并补充评审中新发现的问题。
- 文中"**建议**"表示架构评审意见，不是版本承诺；"**已定**"表示沿用维护者现有决定。

---

## 0. 评审方式与实测结论

本次不是纯读代码，我在隔离沙箱里装了 MoonBit `0.1.20261207`，用真实 Chrome 跑完了全部门禁：

| 检查 | 命令 | 结果 |
|---|---|---|
| 类型检查 | `moon check --deny-warn` | 通过 |
| 全目标检查 | `moon check --target all --deny-warn` | 通过（`geom`/`core` 在非 js 目标可编） |
| 单元/属性/文档测试 | `moon test` | **168/168 通过** |
| 格式 | `moon fmt --check` | 通过 |
| 接口新鲜度 | `moon info` 后 `git status` | 无 diff（`.mbti` 与源码一致） |
| 示例构建 | 9 个 `cmd/*` 各 `moon build --target js` | 9/9 通过 |
| 浏览器验收 | `./e2e/local.sh`（`BROWSER=/opt/google/chrome/chrome`） | **27 passed, 0 failed, 0 skipped**，canvas 后端可用 |

未覆盖：macOS / Apple M5 上的性能数字（本文引用的性能数据均来自项目文档，未在本机复测）；
远端 CI 与注册表状态未验证。

结论：**代码与文档描述的 0.3.1 状态是真实可达的**，不存在"文档说通过、实际跑不过"的问题。
后续开发的约束不是修缺陷，而是在不破坏 0.1 冻结面的前提下做**性能可度量化**与**交互能力补齐**。

---

## 1. 项目现状

### 1.1 用途与定位

moon-stage 是 MoonBit 生态的 **HTML-in-Canvas 场景图库**：把真实 DOM 元素调度进
`<canvas content="drawable">`，由场景图决定每个元素的绘制位置、层级、裁剪、可见性、透明度和
矢量路径，同时保留真实 DOM 的输入、焦点、Ctrl+F 搜索与可访问性。

核心调度器是零 FFI 的纯函数：

```text
(Scene, Viewport) -> PaintPlan
```

同一份 `PaintPlan` 有两个执行器：`stage::Stage`（Canvas 2D + `drawElementImage`）与
`fallback::OverlayStage`（DOM 叠加层，用 CSS `transform`/`clip-path`/`opacity` 执行）。
`mount_any` 自动选择后端，`Mounted` 门面转发同一套 API。

目标场景：白板、看板、节点编辑器、低代码画布、Web IDE、可视化分析工具。

**非目标（明确写在文档里，应继续守住）**：不是 UI 组件库/布局引擎；不是图算法或节点编辑器
框架（图模型、连线路由、撤销、序列化属应用层）；不是自由绘制/游戏渲染引擎；不负责
ComfyUI 类产品的模型执行后端。

### 1.2 技术栈

| 项 | 值 |
|---|---|
| 语言/工具链 | MoonBit `0.1.20261207`（评审实测），模块 `allenli178/moon-stage` |
| 版本 | `0.3.1`，Apache-2.0，mooncakes.io 已发布，tag 可逐字节重建 |
| 目标 | 首选 `js`；`geom`/`core` 后端无关（wasm-gc/native 可编） |
| 运行时依赖 | **零**（看板示例 gzip 36.8 KB） |
| 依赖包 | 仅 `moonbitlang/core/math`（`geom`）+ 内部 `internal/fuzz`（测试） |
| 浏览器能力 | HTML-in-Canvas（Chrome 158 免 flag）、Canvas2D、ResizeObserver、Pointer/Wheel |
| 验收工具链 | Node ≥ 22（CDP WebSocket 内置）、Python 3（静态服务）、curl |

### 1.3 目录结构与规模

| 目录 | 行数（`.mbt`） | 职责 |
|---|---:|---|
| `geom/` | 2256 | 2D 仿射 `Mat3`/`Vec2`/`Rect`/`Size`、多边形裁剪、`Path`/`PathBuilder` |
| `core/` | 4122 | 场景树、props 覆盖表、脏集、相机、组、裁剪、剔除、计划生成、路径命中 |
| `driver/` | 1143 | `extern "js"` 薄壳：HTML-in-Canvas、Canvas2D、DOM、指针/滚轮、ResizeObserver、特性检测 |
| `stage/` | 884 | Canvas 运行器：挂载/绑定/重绘/相机/组/命中/`PathLayer` |
| `fallback/` | 983 | DOM overlay 运行器、band canvas、自动后端选择、`Mounted` 门面 |
| `internal/run/` | 357 | 两个 runner 共享的纯决策（裁剪栈、包含判定、透明度、CSS 字符串） |
| `internal/fuzz/` | 54 | 确定性 RNG（测试） |
| `cmd/*` | 5961 | 9 个可运行示例：hello/drag/kanban/whiteboard/camera/fallback/paths/bench/glass |
| `e2e/` | 1046（mjs/sh） | CDP 无头验收、`local.sh`、覆盖率门禁、打包/文件模式检查、截图工具 |
| 根包 | 占位 | `moon-stage.mbt` 仅引包，**没有对外导出 API**；公开面全在子包 |

公开符号量（`.mbti` 行计，近似）：`geom` 78、`core` 52、`driver` 99、`stage` 33、`fallback` 52。
`driver` 符号最多，说明 FFI 面已经很宽，但它**不是给业务直接用的层**。

### 1.4 已完成能力（按版本）

| 版本 | 主题 | 关键交付 |
|---|---|---|
| 0.1 | 场景图与双后端 | `SceneNode`(Html/Group/Clip)、`HtmlProps`、`PaintPlan`/`PlanOp`、`Stage`、`OverlayStage`、`Mounted`、命中测试语义冻结 |
| 0.2 | 路径成为图元 | `Path`/`ScenePath`、`StrokePath`/`FillPath`、`set_paths`、`set_cull` 视口剔除、`PathLayer`、自动后端选择 |
| 0.3.0 | 路径可交互 + 工程加固 | `hit_paths`/`hit_group_paths`、组内路径 `set_group_paths`、路径剔除、`PathBuilder`（链式 O(n²) → Θ(n)）、`internal/run` 抽纯逻辑、`?split=1` 归因、`e2e/local.sh`、别名规则审计 |
| 0.3.1 | 可信度补丁 | 测试 151 → 168（`approx_eq` 全分支 + 变异验证）、覆盖率门禁（93.3%，纯包 ≥90%）、打包可复现（文件模式归一）、CI 补齐 fmt/`.mbti`/all-target |

已实现但容易被忽略的能力：命名组变换/显隐/透明度、嵌套裁剪、根/组路径按 `z` 交错、
旋转节点四边形命中、`preserve_hit_order` 命中槽保持、ResizeObserver 尺寸回流、
`?backend=overlay` 强制回退、9 个 demo 的自检参数、27 项不变量矩阵 I1–I28。

### 1.5 工程质量基线

- 168 项纯测试 + 27 项浏览器验收 + 白板 26 项自检 + 双后端差分 4/4；
- CI 门禁：check（含 all targets）、fmt、fmt --check、`.mbti` 新鲜度、覆盖率 ≥90%、
  打包逐字节可复现、9 demo 构建、浏览器验收；
- 文档纪律罕见地好：`README`（公开 API + 验证矩阵）、`CHANGELOG`（逐版本）、
  `docs/AGENT_BRIEF.md`（架构约束）、`docs/ROADMAP.md`（待办与验收）；
- 性能已有提交侧归因数据：5k 堆叠 `drawElementImage` 占 split 总耗时约 83%，
  50k 宽板开剔除后 plan 占约 67%、FFI 仅 17%。

---

## 2. 架构评价

### 2.1 做对了什么（应保留）

1. **调度器纯函数化**：`(Scene, Viewport) -> PaintPlan` 让正确性可以在无浏览器环境下用属性测试
   覆盖，也让"换后端"变成"换执行器"而不是"重写逻辑"。
2. **两个后端执行同一份计划**：overlay 不是降级补丁，而是可差分验证的第二实现——这是
   实验性浏览器特性下最稳的产品策略。
3. **增量兼容纪律**：0.2/0.3 的 `.mbti` 删除行恒为 0，破坏性改动集中在 0.5 窗口。
4. **门禁先于功能**：`.mbti` 新鲜度、覆盖率、打包可复现、别名规则审计，把"不小心改坏"
   提前到 CI。
5. **性能结论带口径**：明确写"这些是提交侧成本，不是端到端 FPS"，避免拿错误数字做决策。

### 2.2 结构性约束与代价（决定后续优先级）

| 约束 | 现状证据 | 代价 |
|---|---|---|
| 每帧全量重绘 | `stage/stage.mbt:194` 每帧 `ctx.reset()`，随后对所有可见元素发 draw | 无 damage rect，大场景成本随"可见元素数"线性增长 |
| 每元素一次 FFI | `draw_element_image_sized_opts` 逐元素调用 | 多数卡片可见时 draw FFI 占 split 总耗时约 83% |
| 计划侧每帧重排 | `core/plan_paint.mbt:17` 每个 group 每帧重建 `(z,index,node)` 键数组并 `sort_by` | 文档实测排序约占 plan 9%（5k 150 µs / 10k 396 µs / 50k 3.70 ms） |
| runner 每元素记账 | `stage/stage.mbt:215` 每 draw 查一次 `scene.props(id)` 并构造 `Mat3`，再写 3 个 Map（195–199 每帧新建 5 个 Map） | 与 FFI 无关的固定开销，剔除场景下占比升高 |
| 组透明度是逐元素 alpha | `stage/stage.mbt:292` `multiply_global_alpha` | 与 CSS 图层语义不同：同组两个重叠子元素不会整体合成（已文档化，I19/I20 锁行为） |
| `driver` 面很宽但不可移植 | `driver` 99 个公开符号，全部 `extern "js"` | 换运行环境（wasm-gc/worker）需要重新提供整层绑定 |
| 后端门面重复 | `Stage` / `OverlayStage` / `Mounted` 各自转发约 20 个方法 | 新增场景 API 要改 3 处并保证语义一致，容易漏 |

### 2.3 本次评审发现的具体问题（不是猜测）

| # | 位置 | 问题 | 影响 | 处理 |
|---|---|---|---|---|
| 1 | `README.mbt.md:681` | 章节仍写 "Unreleased (0.3) adds"，但 0.3.0/0.3.1 已发布 | 读者无法判断 API 属于哪个版本，与 CHANGELOG 冲突 | 0.3.2 文档修正 |
| 2 | `docs/ROADMAP.md:14` | §1 "当前状态快照" 停在 `0.2.0` 与未提交工作树 | 历史快照易被误读为现状 | 标注日期或改为"0.3 收尾期快照" |
| 3 | `stage/stage.mbt:215` | 每次 `DrawElement` 都 `scene.props(id)` 做 Map 查找并构造 `Mat3` | 纯 runner 固定成本，被计入 `?split=1` 的 runner 列 | 任务 T3 |
| 4 | `core/plan_paint.mbt:17` | 每个 group 每帧重新分配键数组 + 排序 | plan 侧可省 5–9% | 任务 T2 |
| 5 | `README.mbt.md:691` | "Still deferred" 与 `docs/AGENT_BRIEF.md` §7.1 内容重复且已部分过期 | 三份文档需同步维护 | 统一到 AGENT_BRIEF，README 只留指针 |
| 6 | 根包 | `moon-stage.mbt` 是占位，新用户必须知道 5 个子包路径 | 上手成本 | 暂不改（见 §7） |

---

## 3. 能力缺口与优先级

按"对目标用户（画布应用开发者）的实际影响"排序，而不是按实现难易：

| 能力域 | 现状 | 缺口 | 对用户的影响 | 建议 |
|---|---|---|---|---|
| 性能可度量性 | 只有提交侧 `?split=1`，`fps_est` 是 `1000/avg` 且封顶 60 | 真实端到端帧率（含光栅/合成）、overlay FPS | 无法回答"1000 张卡能不能 60fps" | **0.4 P0** |
| 提交成本 | 每元素一次 `drawElementImage` | 批处理或调用开销最小化 | 多数卡片可见时约 83% 时间在 FFI | **0.4 P1** |
| 计划成本 | 每帧重排 + 全量 flatten | 排序缓存；剔除场景下 plan 占比升到 67% | 大图剔除后仍受 plan 限制 | **0.4 P1** |
| 键盘/焦点 | 依赖浏览器原生 Tab，库层无焦点 API | `focused()`、`focus(id)`、焦点变化回调、焦点入视口 | 画布应用无法做"键盘导航 + 自动定位"，a11y 价值主张打折 | **0.4 P1** |
| 组合成语义 | 逐元素 alpha | 离屏层合成（真实组透明度） | 与 CSS 图层不一致，视觉细节出错 | 0.5 |
| 填充命中 | 只支持 stroke 命中 | 点在多边形内（even-odd/nonzero） | "点击填充区域"做不到 | 触发式（已定） |
| 局部重绘 | 全量重绘 | damage rect / 保留模式 | 大场景重绘成本无法下降 | 观察，需 T1 数据支撑 |
| overlay 与框架共存 | overlay 会移动节点 DOM | React/Vue 重排冲突的规范用法 | 接入方踩坑，回退路径不可用 | **0.4 P2** |
| 非 MoonBit 消费 | MoonBit 包 | JS/TS 绑定、npm 分发 | 生态外用户无法接入 | 0.5+ 战略 |
| wasm-gc / worker | 调度核心可编，无宿主绑定 | 宿主 FFI 绑定、OffscreenCanvas | 无法把 plan 搬到 worker | 0.5 |
| 应用层能力 | 无（明确非目标） | 图模型、撤销、序列化 | 需自建 | 不做 |

---

## 4. 0.4 实施计划（任务卡）

0.4 主题（已定）：**提交侧成本**。建议在主线前后各补一项"先测量"和"交互补齐"，
不改变主线排序，只让数字与用户可感能力同时到位。

执行顺序：**T1 → T2 → T3 → T4 → T5 → T6**（T1 是其余任务的判定依据，T2/T3 是 T4 的基线）。

### T1. 端到端 FPS 基线（P0，规模 M）

- **为什么**：`README` 明确写"提交侧成本不能当 FPS"，但项目没有任何端到端数据；
  `fps_est` 是 `1000/avg` 且封顶 60，本质是推断值。没有这项，T2/T3/T4 的收益只能
  用提交侧毫秒数自证，无法回答产品问题。
- **改动点**：`cmd/bench/main.mbt` 增加 `?fps=1`；`cmd/bench/index.html` 暴露计数钩子；
  `e2e/accept.mjs` 增加 I29；`README.mbt.md` 基准段补"测量口径"。
- **契约**：
  - 模式：`?fps=1&n=<元素数>&frames=<帧数>`，用 `@driver.request_animation_frame` 连续驱动，
    记录 `set_props` 到下一帧回调的间隔；
  - 输出：`fps`、`frame_p50_ms`、`frame_p95_ms`、`dropped_frames`、`backend`；
  - canvas 与 `?backend=overlay` 各出一组；不新增公开 API（只在 demo 内实现）。
- **验收**：I29 断言字段有限、帧数等于请求值、两种后端都能跑完；数字写入 README，
  并明确标注"含浏览器光栅/合成，仍不含显示器垂直同步"。
- **风险**：无头软件光栅器的 FPS 不代表真实 GPU；必须同时在文档标注测量环境。

### T2. 计划侧排序缓存（P1，规模 M）

- **为什么**：`z_sorted` 每个 group 每帧重建键数组并排序，50k 时约 3.70 ms；
  子节点集合与 `z` 在拖拽单卡时通常不变，属于纯浪费。
- **改动点**：`core/plan_paint.mbt:17`（`z_sorted`）与 `core/scene.mbt`
  （`replace_props` / `replace_props_many` / `replace_group` / `set_scene` / `set_group_paths`）。
- **契约（纯内部，不改公开面）**：
  - `Scene` 持有每个 owner 的排序缓存与失效版本；
  - 失效条件：结构替换、任一 props 写入导致 `z` 变化、组路径数组变化（路径要与子节点按 `z` 合并）；
  - 只改 `z` 的节点才失效所在 owner，不触发全场景失效；
  - 缓存不得改变同 `z` 的稳定顺序（文档顺序）。
- **验收**：
  - 新增对拍测试：随机操作序列（移动/改 z/增删组路径）200 步，缓存版 `plan_paint` 与
    "每步强制清缓存"的结果 `approx_eq`；
  - 稳定顺序测试保留并通过；
  - `?split=1` 的 plan 列在 5k/50k 不回退，10k 有可复现改善；I27 仍通过。
- **风险**：缓存陈旧是最典型的隐蔽 bug，必须以上述对拍测试作为门禁，而不是靠示例自检。

### T3. runner 每元素记账瘦身（P1，规模 M，**不依赖规范**）

- **为什么**：T4 的可行性取决于 HTML-in-Canvas 是否提供批量入口（未知）。在等这个答案的同时，
  `Stage::repaint` 里有一批**与规范无关**的固定开销可以先拿掉：每 draw 一次
  `scene.props(id)` 查询、一次 `Mat3` 构造、三次 Map 插入，以及每帧新建 5 个 Map。
- **改动点**：`stage/stage.mbt:192-351`（`Stage::repaint`）、必要时 `core/plan.mbt`
  （让计划携带可复用的几何信息）。
- **契约**：公开 API 零变化；`dest_of` / `hit_test` / `props` 的返回必须与改动前逐值一致；
  `clips`/`canvasClip` 的语义（I12）不变。
- **验收**：`?split=1` 的 `runner` 列在 5k 堆叠下降 ≥15%（给出 before/after）；
  I3/I6/I8/I12 通过；`moon test` 全绿；覆盖率不回退。
- **风险**：几何推导容易和 `preserve_hit_order`/rotated 分支脱节；先加纯测试锁住
  `dest_of` 与 `hit_test` 的对拍，再改结构。

### T4. FFI 批处理（P1，规模 L；先 spike 再落地）

- **为什么**：5k 堆叠时 draw FFI 占 split 总耗时约 83%；10k 宽板约 49%。这是唯一有十毫秒级
  收益的单项。
- **第一步（spike，必须先做）**：确认规范/浏览器是否提供批量绘制入口。当前 `driver` 只有
  `draw_element_image`、`draw_element_image_sized`、`draw_element_image_sized_opts` 三个单元素调用。
  - 若**有**批量入口：按批分组实现，两个后端都要能执行（overlay 可用等价批量 DOM 写入，
    或明确记录仅 canvas 支持并降级）；
  - 若**没有**：任务降级为"调用点开销最小化"（与 T3 合并收口），并把结论写进 README，
    说明"批处理在当前规范下不可行，收益上限是多少"。
- **契约**：`hit_stack` 语义不变（I3/I6 必须仍通过）；新增 `PlanOp` 时两个后端都实现并补测试；
  `.mbti` 只允许新增行。
- **验收**：`?split=1` 给出 before/after 四项（plan / execute / draw FFI / runner）；
  写明适用范围（多数可见 vs 剔除后 plan 占 67% 的场景，批处理帮助有限）。
- **风险**：特性实验性，规范可能变；不要为未知 API 提前抽象批量协议。

### T5. 键盘焦点模型（P1，规模 M）

- **为什么**：项目的核心卖点是"真实 DOM 保留输入、焦点、搜索、a11y"，但库层没有任何焦点
  API。画布应用做键盘导航时必须自己猜哪个节点有焦点、自己判断要不要平移相机。
- **改动点**：`driver/document.mbt`（focusin/focusout、`focus`/`blur`/`tabIndex`）、
  `stage/stage.mbt`、`fallback/fallback.mbt`、`fallback/mount.mbt`。
- **契约（增量，`.mbti` 只增不删）**：

  ```text
  Stage::focus(id : NodeId) -> Bool
      true  = 已 bind 且本帧被绘制；false = 未 bind 或被剔除（不抛异常）
  Stage::focused() -> NodeId?
      跟随 focusin/focusout 更新；set_scene 后清空本地映射，不动浏览器焦点
  Stage::set_on_focus_change(f : (NodeId?) -> Unit) -> Unit
      事件阶段回调，不允许在 paint 回调里调用；重复设置覆盖旧回调
  Mounted / OverlayStage 转发以上三个方法
  ```

  - **不做 roving tabindex**：Tab 顺序交给浏览器（DOM 顺序），库只回答"谁有焦点"和"能否聚焦"；
  - 焦点变化**不进** `PaintPlan`：按现有约定，paint 回调里不改 DOM；
  - 被剔除的节点已通过 `ClearGeometry` 退出原生命中/a11y 几何，"不能聚焦"与之保持一致。
- **验收**：`cmd/kanban?focus=1` 验证 Tab 进入卡片、焦点回调上报正确、剔除后 `focus()` 返回 false；
  e2e 新增 I30（canvas + overlay 各一次）；README 补"键盘与焦点"章节。
- **风险**：浏览器 pierce 行为下 focusin 可能来自卡片内部子元素，需要向上归因到最近的
  `data-ms-node`；只认「绑定时写入的元素 id」不够，要用祖先查找。

### T6. overlay 共存与文档债（P2，规模 S–M）

- **为什么**：overlay 会**移动**节点 DOM，React/Vue 同时持有这些节点时会互相搬回；
  这是回退路径唯一的真实接入障碍。同时评审发现 README/ROADMAP 有 3 处版本漂移。
- **改动点**：`README.mbt.md`、`docs/ROADMAP.md`、`docs/AGENT_BRIEF.md`，必要时
  `fallback/fallback.mbt` 的挂载入口。
- **契约**：
  - 文档写清三种正确用法：MoonBit 持有画布内子树 / 让框架渲染到 `dangerouslySetInnerHTML`
    容器 / 关闭框架对该子树的 diff；
  - 若要 API 化，`mount_any(canvas~, overlay~, host~?)` 的 `host~` 为**增量可选参数**，
    语义是"复用调用方提供的 overlay 容器，不移动节点"；
  - README 的 "Unreleased (0.3)" 改为 0.3.x 已发布描述；"Still deferred" 收敛为指针。
- **验收**：文档与 CHANGELOG 版本一致；`docs/ROADMAP.md` 快照加日期标注；
  若加 `host~`，`mount_any` 既有调用零改动，I9 仍通过。

---

## 5. 0.5 规划（破坏性窗口）

维护者已定：破坏性修改最早 0.5，升 minor 并写迁移说明。建议把下列内容打包成 0.5 主题
"**所有权与渲染保真**"：

| 项 | 内容 | 迁移成本 |
|---|---|---|
| 收窄 `Path.cmds` | `pub(all)` → `priv`，补 `Path::cmds()` 返回副本；同时统一 `PathStrokeStyle` 的 `dash` 拷贝语义 | 字面量构造 `Path`/`PathStrokeStyle` 的调用方需改；B3 的"交给场景视为不可变"规则从根上消失 |
| 离屏组合成 | 新增"离屏层"计划操作，组透明度按图层整体合成，双后端实现 | 视觉行为变化（更正确），I19/I20 需重写为图层语义 |
| fill 路径命中 | `geom` 补 even-odd/nonzero 点在多边形内判定，覆盖自交路径 | 纯新增 |
| `Runner` trait | 抽 `bind/set_scene/set_props/hit_test/...` 抽象，`Stage`/`OverlayStage`/`Mounted` 实现；便于 mock runner 做纯测试 | 纯新增（可选采纳） |
| wasm-gc 宿主绑定 | 为调度核心提供宿主 FFI，让 plan 可以不在主线程生成 | 新包 |

顺带评估（不承诺）：`Mounted` 的三处转发可以改为 trait 默认方法，减少"新增 API 要改三处"的
漏改风险；当前不建议为此单独发版。

---

## 6. 里程碑与门禁

| 里程碑 | 内容 | 版本 | 门禁 |
|---|---|---|---|
| M0 | T6 文档债（可独立先做） | 0.3.2 patch | 文档与 CHANGELOG 一致；`.mbti` 无变化 |
| M1 | T1 FPS 基线 | 0.4.0-alpha | I29 通过；README 有测量口径 |
| M2 | T2 排序缓存 + T3 runner 瘦身 | 0.4.0-beta | 对拍测试；`?split=1` before/after；I27 |
| M3 | T4 批处理 spike 结论 + 落地/降级 | 0.4.0-rc | before/after 四项；I3/I6；适用范围写清 |
| M4 | T5 键盘焦点模型 | **0.4.0** | e2e ≥29/29；`.mbti` 只增；README/CHANGELOG/AGENT_BRIEF 同步 |

每个任务提交前的最小门禁（沿用项目 DoD）：

```bash
moon check --deny-warn
moon check --target all --deny-warn
moon test
moon fmt --check
moon info            # .mbti 只允许新增行，删除行必须为 0
moon build --target js cmd/<touched-demo>
./e2e/local.sh       # 涉及浏览器行为，目标 ≥27/27（本机无 GUI 时用 BROWSER=/opt/google/chrome/chrome）
```

性能类改动额外要求：`cmd/bench` 给出 before/after，且写明是提交侧还是端到端口径。

---

## 7. 明确不做 / 暂缓

- **图模型、端口、连线路由、撤销、序列化、节点执行**：应用层职责，保持非目标。
  白板 demo 已示范应用层怎么做（`cmd/whiteboard/model.mbt`），不需要进库。
- **damage rect / 保留模式重绘**：只有在 T1 数据证明"重绘本身"是瓶颈后才考虑；
  当前瓶颈是 per-draw FFI 与 plan，做局部重绘没有数据支撑。
- **根包聚合门面**：MoonBit 的导入习惯是显式子包（`@core`/`@stage`），新增聚合层会
  制造第二套命名；暂不做，靠 README 的 Quick start 补足。
- **JS/TS 直接消费**：需要稳定的 wasm-gc/宿主绑定策略，属 0.5+ 战略问题，不在 0.4 排期。
- **填充命中**：等"点击填充区域"的真实需求，先补 even-odd 判定再谈（已定）。

---

## 8. 风险与缓解

| 风险 | 影响 | 缓解 |
|---|---|---|
| HTML-in-Canvas 是实验特性，批量 API 可能不存在 | T4 收益不确定，可能只能做"减少开销" | T4 第一步就是 spike；两种结论都要写进 README，不把假设当承诺 |
| 排序缓存陈旧 | 画面/命中与实际场景不一致，且难以复现 | 随机操作序列对拍测试作为硬门禁；缓存只缓存"排序结果"不缓存几何 |
| runner 瘦身改坏几何 | `dest_of`/`hit_test`/`canvasClip` 漂移，I12 类问题复发 | 先锁对拍测试再改；逐项打开 I3/I6/I8/I12 |
| 焦点事件来源不是卡片本身 | `focused()` 归因错误 | 用祖先查找最近的 `data-ms-node`；overlay 后端单独验证 |
| 无头 Chrome 的 FPS 不代表真实 GPU | T1 数字被误用 | 输出里带 `backend` 与测量环境；README 标注口径与局限 |
| 新增 API 要改三处（Stage/OverlayStage/Mounted） | 漏改导致后端语义分叉 | 本版先补齐转发测试；0.5 用 trait 收敛 |
| 继续增量兼容导致 API 堆积 | 0.5 破坏性迁移成本变大 | 0.5 窗口一次性处理 `Path.cmds`/`PathStrokeStyle`/组合成，不零散破坏 |

---

## 9. 交给全栈工程师的落地顺序

1. **T6（文档债）**：先修 README 版本漂移与 ROADMAP 快照标注，零风险，立刻可发 0.3.2。
2. **T1（FPS）**：只改 `cmd/bench` + `e2e/accept.mjs`，不动库；产出基线数字后再排后续。
3. **T2（排序缓存）**：先写对拍测试（红），再实现（绿），最后看 `?split=1` plan 列。
4. **T3（runner 瘦身）**：先用 `dest_of`/`hit_test` 对拍锁行为，再改 `Stage::repaint` 的簿记。
5. **T4（批处理）**：spike 结论先行；有批量入口才实现，没有就收口为"开销最小化 + 结论"。
6. **T5（焦点）**：先 `driver` 事件桥，再 `stage`/`fallback`/`Mounted` 转发，最后 demo + e2e。
7. 每个里程碑结束跑完整 DoD 与 `./e2e/local.sh`，数字与结论回写 README / CHANGELOG /
   `docs/AGENT_BRIEF.md`。
