# moon-stage — one-pager

**Type-safe HTML-in-Canvas scene graph for MoonBit.** MoonBit 生态第一个
HTML-in-Canvas 封装：把真实 DOM（可输入、可选中、可 Ctrl+F、可访问）调度进
`<canvas content="drawable">`，核心调度器是零 FFI 的纯函数。

## 评分对位

**02 技术贡献**
- `core` 零 FFI：`(Scene, Viewport) -> PaintPlan` 纯函数调度器，脏集驱动的
  UpdateGeometry 发射规则（preserveHitTestOrder / canvasClip），稳定 z 排序，
  CSS↔设备像素闭式推导——全部属性测试覆盖，无需浏览器即可验证。
- props 覆盖表：单节点更新 O(1)（不再整树重建），`set_props_many` 一次重绘完成
  组拖拽；元素级 ResizeObserver 把 DOM reflow 同步回场景。
- 旋转/斜切走 `DrawElementTransformed`：画布 CTM 绘制 + 浏览器自动几何，
  命中用逆变换判定四边形，AABB 只用于布局兜底。
- 相机前缀整个场景（`set_camera`），`around_point` 实现光标缩放；命名组
  （`group_named`）可整体 `set_group_transform`，命中/绘制自动跟随。
- 裁剪组（`Clip`）发 PushClip/PopClip：canvas 用 `ctx.clip()`，overlay 用
  元素局部 `clip-path` 多边形；被裁剪元素同步 `canvasClip`，原生命中与
  a11y 几何一起收口。
- `driver` 薄 FFI 壳：`extern "js"` 全套绑定 + nullable 编组模式 + 快照竞态
  处理；`geom`/`core` 后端无关（wasm-gc/native 可编）。
- 生成的 `.mbti` 即形式化 API 文档，评审可直接 diff。

**03 生态增量**
- mooncakes 首个 HTML-in-Canvas 场景图库（调研确认无同类）。
- `mount_any` 自动后端选择 + `Mounted` 统一门面：同一份场景代码跑 canvas
  或 DOM overlay，`cmd/fallback` 演示两种后端与真实拖拽。
- 双后端 runner 复用同一 PaintPlan：canvas 快照 + DOM overlay fallback，
  天然差分可测。
- 工具链边界实测沉淀：webapi 0.5.0 元数据不兼容、`T?` 编组、`#borrow`、
  虚拟时间测量陷阱——为后来的 MoonBit Web 项目铺路。

**04 验证**
- 48 项纯 MoonBit 测试（I1–I3：调度结构 / 几何性质 / 命中栈语义）。
- I7 元素尺寸随 DOM reflow 同步（`?sizes=1`）：只改 CSS，props / dest / 命中框三者一致。
- I8 旋转链路（`?rotate=1`）：几何矩阵旋转、像素确实旋转（AABB 角透明）、命中按四边形判定。
- I9 自动后端：`mount_any` 选中 canvas / `?backend=overlay` 强制 overlay，
  两种后端都通过可信指针拖拽验收。
- I10 相机：平移 (40,25)、光标处 1.1x 缩放，dest 跟随且光标下命中不变。
- I11 命名组：整列移动 40px，列内卡片同步、另一列不动。
- I12 canvas 裁剪：像素裁剪、局部命中过滤、`canvasClip` 让原生命中
  （`elementFromPoint`）同样止于裁剪边界。
- I13 overlay 裁剪：元素局部 `clip-path` 多边形 + 裁剪内外的命中差异。
- I14 kanban 列头拖拽：整列移动 40px，另一列不动。
- I15 kanban 相机：右键拖拽平移 (40,25)，空白处滚轮 1.1x 缩放且锚点稳定。
- I16 适配/复位：扰动相机后一键 fit 使 8 张卡全部落入视口，reset 回到原点。
- I17/I18 组可见性：隐藏后 dest/命中/像素全部消失（canvas 清几何，overlay
  用 DOM visibility），显示后恢复。
- I19/I20 组透明度：0.35 时像素 alpha=89、1.0 恢复 255，命中始终不变；
  overlay 落到逐元素 CSS opacity。
- preserveHitTestOrder 命中栈由纯函数 `hit_stack_next` 建模（保留槽位 /
  重新压栈 / 清除），canvas 与 overlay 各自按自身语义命中。
- `e2e/accept.mjs` 一条命令跑完全部验收（无 API 时跳过 canvas 项、仍跑
  overlay），CI 在每次 push/PR 执行 `moon check --deny-warn` + 测试 + 构建
  + 浏览器验收。
- 浏览器对拍 I4（11/11 节点 `getElementTransform` ≈ 推导）、I5（手动几何往返），
  WebGPU 动画路径 I5-3D PASS。
- I6 真实指针穿透 PASS（Chrome 158 + CDP `Input`），并断言事件按
  `clientX - canvas 边框` 换算后落在卡片内（`I6-COORD`）。
- 双后端差分：canvas vs DOM overlay 4/4 一致（含拖拽后）。
- 基准（真实时钟 CDP）：1000 卡 0.8ms/帧、冷启动 8.7ms；5000 卡 20ms/帧、
  17.4ms（headless Edge）；Chrome 158/macOS 复跑为 0.86ms 与 4.5-5.0ms。
  该指标是提交侧成本（plan + draw 调用），光栅/合成异步完成、不计入。
  产物 gzip 36.8KB，零运行时依赖。
- 浏览器实现边界如实报告：元素纹理快照边界（webgpu 上下文拿不到 paint
  record）——glass demo 降级为仅几何同步并精确上报。

## Demo

![kanban](assets/kanban.gif)

| 页面 | 亮点 |
|---|---|
| hello | form 画进 canvas，输入仍活 |
| drag | 拖拽 + 滚轮缩放，脚本化自检 |
| kanban | 框选/组拖拽/列头拖列、相机平移缩放与 fit、Ctrl+F、可见性与透明度自检 |
| whiteboard | 便签/形状/文字真 DOM、框选、8 向手柄缩放、旋转、撤销重做、层级、本地持久化；`?selftest=1` 26 项自检 |
| camera | 光标缩放、命名组、裁剪组；`?selftest=1` `?group=1` `?clip=1` |
| fallback | `mount_any` 自动后端；`?backend=overlay` 强制 overlay，含裁剪/可见性/透明度自检 |
| bench | `?n=1000/5000` 吞吐 |
| glass | WebGPU 纹理路径 + 手动 `updateElementGeometry`（I5-3D） |

所有 demo 支持无头验收（`e2e/accept.mjs` + CDP，Chrome 158 实机）。

## Roadmap

- 0.2+：真正的组组合成（离屏层）用于透明度、视口剔除与 FFI 批处理、
  键盘焦点与多指手势；展示场景已落到 `cmd/whiteboard`（增删改、手柄缩放/旋转、
  撤销重做、持久化）与 kanban（相机/列组/裁剪/可见性/透明度）。
- 其余浏览器实现缺口探测随 Chromium 补齐自动转 PASS（I6 已转 PASS）
- OffscreenCanvas/worker 快照路径（`captureElementImage` transfer）
- wasm-gc 调度核心（host-import FFI）与 WebGPU 绑定包
