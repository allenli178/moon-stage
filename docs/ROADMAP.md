# moon-stage 后续开发计划（0.3 收尾 → 0.4）

最后更新：2026-11-26
适用范围：`0.3` 工作树 → `0.4` 规划
配套文档：`docs/AGENT_BRIEF.md`（架构与约束）、`CHANGELOG.md`（已交付内容）

这份文档只写**待办与验收**，不重复架构说明。每项任务给出：为什么做、影响范围、
验收标准、规模（S ≤ 半天 / M ≤ 2 天 / L > 2 天）。规模是排序用的相对量级，不是承诺。

---

## 1. 当前状态快照（2026-11-26 实测）

| 项 | 状态 |
|---|---|
| 版本 | `moon.mod` 仍是 `0.2.0`；`CHANGELOG` 的 `Unreleased` 已含完整 0.3 内容 |
| 工作树 | 未提交：18 个修改 + 7 个新增（`core/path_hit.mbt` 与 4 个测试文件、`docs/AGENT_BRIEF.md`、`e2e/local.sh`），外加本文件 |
| 分支 | 本地 `main` 比 `origin/main` 领先 1 个提交 |
| tag | `v0.1.0`、`v0.2.0` 均在本地；**origin 上只有 `v0.1.0`** |
| 单元测试 | 151/151 通过（`moon test`；含 `internal/run` 新增 16 项 runner 纯逻辑测试） |
| 门禁 | `moon check --deny-warn`、`moon check --target all --deny-warn`、`moon fmt --check` 本地全绿；`moon info` 后 `.mbti` 仅新增 21 行、删除 0 行 |
| JS 构建 | 9 个 demo 全部构建通过 |
| 浏览器验收 | **本次未复跑**：本机沙箱禁用 `/bin/ps`，`e2e/local.sh` 的进程管理（`child_running`）无法工作，脚本无法完成 |

结论：0.3 的**代码已完成**，缺的是**发布收尾**与**健壮性加固**，不是新功能。

### 1.1 已定决策（来自 `AGENT_BRIEF.md` §7.4）

以下三项原为"待维护者确认"，现已确认，后续 agent 按此执行：

1. **FFI 批处理放 0.4**（0.3 不做）；
2. **fill 路径命中暂不做**——需要 even-odd/nonzero 点在多边形内判定，等有真实需求再补；
3. **0.3 继续保持 0.1 公开面的纯增量兼容**（`.mbti` diff 删除行必须为 0）。

破坏性修改（例如收窄 `Path.cmds` 可见性）一律推迟到 0.5，且必须升 minor 并写迁移说明。

---

## 2. P0：实测发现的缺陷

以下三条不是评审猜测，是在临时工作区内用 `geom`/`core` 源码副本 + `moonbitlang/core/bench`
实测验证的（js 目标，10 轮中位数）。三项都属于"公开面已承诺、实现却不满足"的契约漏洞。

### B1. `Scene::paths()` 泄漏内部数组（别名缺陷）— **已修复**

- **位置**：`core/scene.mbt:357`
- **证据**：调用 `let p = scene.paths()` 后对 `p` 执行 `clear()`，同一 `Scene` 的
  `plan_paint` 从 2 个 op 变成 1 个 op，`scene.paths().length()` 变成 0。
- **为什么是缺陷**：0.2 已经确立"数组所有权归场景"的规则（`set_paths`/`set_group_paths`
  都做防御性拷贝，`2.2.0` 的 Fixed 段专门修过同类问题）。getter 却把内部数组直接交出去，
  一次误用就能改掉已提交的计划——与同包其它 API 的契约相反。
- **修复**：返回副本；顺手审计所有返回 `Array`/可变结构的 getter。
- **验收**：新增测试断言"修改 getter 返回值不影响 `plan_paint` 输出"；`.mbti` 无变化
  （签名不变，语义收紧）。规模 S。

### B2. `Path::push_cmd` 是 O(n²)（链式构造陷阱）— **已修复（`PathBuilder`）**

- **位置**：`geom/path.mbt:48`
- **证据**（同一进程、同一机器）：

  | 构造方式 | 10 000 条命令中位数 |
  |---|---:|
  | `Path::new().line_to(..)` 链式 | **256.6 ms** |
  | `Path::from_cmds(cmds)` 批量 | **0.118 ms** |

  约 2170 倍。每条命令都复制整个 `cmds` 数组，因此 n 条命令是 Θ(n²)。
  4 000 条命令时链式 27.8 ms vs 批量 0.03 ms，已经能卡掉一帧。
- **为什么是缺陷**：README 把链式 API 作为主推写法（`Path::new().move_to(p).line_to(q)`），
  真实场景（网格、边集、路径追踪）很容易上百成千条命令。`from_cmds` 的注释已提到它是
  "hot constructor"，但没有量化警告，也没有让链式写法安全退出的路径。
- **修复（不破坏值语义）**：保留 `Path` 不可变语义，新增增量构造器
  `PathBuilder`（内部持有一个可变数组，`build()` 时一次性产出 `Path`），
  文档把链式写法标注为"仅用于 ≤ 数十条命令，否则用 `PathBuilder`/`from_cmds`"。
  不要通过"共享数组 + 写时复制"改进 `push_cmd`：那会让 `Path` 的 observable 行为依赖
  别名，正是 B1/B3 要消掉的东西。
- **验收**：`PathBuilder` 构造 10k 命令 ≤ `from_cmds` 的 2 倍；新增基准条目并写入
  README；链式路径的既有测试不变。规模 M。

### B3. `set_paths` 的拷贝是浅拷贝（`Path.cmds` 可被外部改写）— **已记录契约（收窄字段推迟）**

- **位置**：`core/scene.mbt:343`（拷贝 `ScenePath` 数组）配合 `geom/pkg.generated.mbti:49`
  （`Path` 的 `cmds` 是 `pub(all)` 字段）
- **证据**：把同一个 `Path` 交给 `set_paths` 后，调用方对 `path.cmds` 执行 `push`，
  场景内那条路径的命令数从 1 变成 2——已提交的计划被静默改写。
- **为什么是缺陷**：0.2 的 `set_paths` 修复说明写的是"copy their input arrays"，读者会理解成
  深拷贝。实际只拷贝了外层数组。这属于文档承诺与实现不符。
- **修复（分两步，第一步不破坏兼容）**：
  1. 0.3：在 `set_paths`/`set_group_paths` 的文档里明确"拷贝到 `ScenePath` 层级，`Path`
     按值共享，调用方不得在交出后改写 `Path.cmds`"；补一条回归测试锁住当前行为；
  2. 0.5：把 `Path.cmds` 收窄为 `priv`（破坏性，升 minor），从根上消除这条规则。
- **验收**：0.3 只要求文档 + 回归测试；`.mbti` 不变。规模 S。

---

## 3. 阶段 A：0.3 发布收尾

目标：把已经写完的 0.3 变成可复现、可追溯、能对外说的一个版本。

| ID | 任务 | 为什么 | 验收 | 规模 |
|---|---|---|---|---|
| A1 | **已完成** 按包拆分提交（7 个提交：geom / core / internal.run / runners / demos+e2e / ci / docs） | 25 个未提交改动跨了 5 个包，一次提交无法审阅 | 每个提交均 `moon check --deny-warn` + `moon test` 通过（实测 95/132/148/148/148/148/151） | S |
| A2 | **已完成** `moon.mod` 版本 `0.2.0` → `0.3.0` | 版本号是注册表与依赖解析的唯一依据 | `moon.mod` 已是 `0.3.0`（tag 待 A5） | S |
| A3 | **已完成** `Unreleased` 归位为 `## 0.3.0 — 2026-11-27` | 0.1.0 发布时曾漏归位（0.3 的 P0 就是修这个）；不要重犯 | 已无 `Unreleased` 段 | S |
| A4 | **已完成** 修正版本引用与测试计数（README 尾注、AGENT_BRIEF 头部/事实表、151 项计数） | 三处引用会同时过期，读者无法判断文档描述的是哪个版本 | 剩余 `0.2.0` 只在历史段落 | S |
| A5 | **已完成** 推送 `main` 与 `v0.3.0` tag；补推遗漏的 `v0.2.0` | `v0.2.0` 目前只在本地，注册表可见的版本与仓库 tag 不一致 | `git ls-remote --tags origin` 含 `v0.1.0`/`v0.2.0`/`v0.3.0` | S |
| A6 | **已完成** 浏览器验收 27/27 | 此前沙箱禁用 `ps`，`local.sh` 无法运行；用文档保留的手工路径（自起 HTTP + CDP）完成 | 见下 | S |

A1–A5 是纯机械工作，A6 是唯一需要真实环境的一步：**A6 未通过前不要打 tag**。

A6 实测（2026-11-27，headless Edge 158.0.4370.33 / macOS，手工起 HTTP 8765 + CDP 9333
后直接跑 `node e2e/accept.mjs`）：

- 默认：**27 passed, 0 failed, 0 skipped**（19 项 Canvas 条件 + 8 项常驻全部执行）；
- `SIMULATE_NO_CANVAS=1`：**8 passed, 0 failed, 19 skipped**，与预期一致；
- I26 命中第 3 条边、I28 canvas/overlay 双后端与 band 顺序、I27 split 字段与 20 次
  FFI/帧均通过。

仍待补的一步：`./e2e/local.sh` 本身未能在本机跑通（它依赖 `ps` 做子进程管理，本沙箱
禁用 `/bin/ps`）。该脚本的逻辑（端口预检、构建复制、90 秒总时限、清理）在上次有 GUI
的环境里已实测过；本次是用它文档中记录的手工路径拿到同样的 27/27。CI 的显式
启动流程不变。

---

## 4. 阶段 B：健壮性加固

目标：让"不小心改坏"在 CI 里就失败，而不是等发版后由用户发现。

| ID | 任务 | 为什么 | 验收 | 规模 |
|---|---|---|---|---|
| B1 | **已完成** 修 `Scene::paths()` 别名（见 §2 B1） | 公开面契约漏洞 | 新测试经反证：还原缺陷即失败 | S |
| B2 | **已完成** 加 `PathBuilder`（见 §2 B2） | 链式 O(n²) 是主推写法的陷阱 | 实测 218.7 → 0.139 ms（约 1580x） | M |
| B3 | **已完成** `set_paths` 所有权文档 + 回归测试（见 §2 B3） | 承诺与实现不符 | 文档 + 锁定当前契约的测试 | S |
| B4 | **已完成** CI 补齐 DoD 三项门禁：`moon fmt --check`、`moon info` 后 `git diff --exit-code -- '*.mbti'`、`moon check --target all --deny-warn` | 现在 CI 只跑 `check`+`test`+JS 构建；`.mbti` 是提交进仓库的生成物，没有门禁就会漂移；`geom`/`core` 的后端无关性没人守 | 故意格式化一处 / 手改一个 `.mbti`，CI 必须红 | S |
| B5 | **已完成** 把 runner 的纯逻辑抽到 `internal/run` 并补测试：裁剪栈快照、裁剪包含判定（含奇异矩阵）、透明度乘积、overlay 的 CSS `transform`/`clip-path` 字符串 | `stage`、`fallback` 此前**没有任何单元测试**，正确性只靠浏览器自检，且两份同样的逻辑会各自漂移 | 16 项纯测试；两个 runner 改为委托，行为不变 | M |
| B5b | 未做：band 分段与 dest 记账仍内联（见下） | 这两处依赖 `@driver` 的 canvas/DOM 对象，抽纯函数要先抽象出接口，成本高于收益 | — | — |
| B6 | **已完成** 别名规则统一审计：列出所有返回 `Array`/`Map`/`Path` 的 `pub fn`，逐个标注"拷贝 / 借用"，写进 `AGENT_BRIEF` §3.4 | B1/B3 是同一类问题的两次个案；规则不写下来会第三次出现 | 审计表入文档；每个 getter 有明确标注 | S |

B5b 记录的是一个刻意的取舍：`flush_band` 的分段规则（连续路径 op 合并成一张 band、每段
清空累积数组）确实是纯逻辑，但它直接调用 `@driver` 的 canvas 句柄；要单测就得先引入一个
绘制接口抽象。当前把"一次 flush 后累积数组被清空"这条最容易回归的规则交给 e2e I24/I28
覆盖，暂不为了可测性改造 runner 的绘制结构。

B4 的成本很低、收益最高，建议与阶段 A 一起做（A1 之前就先加，这样 A1 的提交本身受保护）。

---

## 5. 阶段 C：0.4 候选

按已定决策，0.4 的主题是**提交侧成本**；fill 命中与破坏性清理不进 0.4。

### C1. FFI 批处理（0.4 主线）

- **为什么**：`?split=1` 归因显示 5k 堆叠场景 draw FFI 21.80 ms 占 split 总耗时（plan 2.16 +
  execute 24.09 = 26.25 ms）约 **83%**；10k 宽板 7.82 ms（plan 4.57 + execute 11.32 =
  15.89 ms）约 **49%**。这是唯一有十毫秒级收益的单项。
- **要注意**：50k 宽板开剔除后 plan 变成主项（8.83 ms / 13.20 ms ≈ 67%），FFI 只占 17%。
  所以批处理**不是**通用解，只对"多数卡片可见"的场景有效；必须同时说明适用范围。
- **验收**：
  - `cmd/bench/?split=1` 给出 before/after 的 plan / execute / draw FFI / runner 四项；
  - 两个后端都能执行批处理后的计划，或明确记录只有 canvas 后端支持；
  - `hit_stack` 语义不变（I3 + I6 必须仍通过）；
  - 数字写入 README 的 Split attribution 表。
- **风险**：`drawElementImage` 的批处理形态取决于规范是否提供；若浏览器没有批量入口，
  这条路实际是"减少每次调用开销"（例如缓存 dest 记账、避免重复 `scene.props()` 查询），
  结论要写清楚是哪种。规模 L。

### C2. 计划侧：消除每帧重排

- **实测**：`z_sorted` 每帧为每个 group 重建 `(z, index, node)` 键数组并排序。
  同规模排序开销中位数：5k 约 150 µs、10k 约 396 µs、50k 约 3.70 ms。
  对照本次实测的纯 plan 成本 5k ≈ 1.72 ms（约 0.28 ms @1k），排序占比约 9%。
- **做法**：`Scene` 缓存每个 owner 的排序结果，只在子节点集合或 `z` 变化时失效
  （`replace_props` 改动 `z` 时要能检测到）。
- **验收**：`?split=1` 的 plan 列在 5k/50k 两个规模上不回退、在有 `z` 变更的用例上仍正确；
  新增纯测试：同 `z` 的稳定顺序、`z` 变更后重新排序。规模 M。

### C3. 端到端 FPS / overlay FPS 测量

- **为什么**：`AGENT_BRIEF` §4 明确写了"这些数字是提交侧成本，不能直接当作端到端 FPS。
  做性能结论时必须同时测浏览器光栅/合成和 overlay FPS"——目前**没有**这项数据，
  `fps_est` 只是 `1000/avg` 且上限 60。
- **验收**：`cmd/bench` 增加基于 `requestAnimationFrame` 的真实帧率模式（raster+composite 计入），
  canvas 与 `?backend=overlay` 各一组数字；README 明确标注测量口径。规模 M。

### C4. 明确不进 0.4 的项

- **fill 路径命中**：已定不做。重新评估的触发条件——出现"点击填充区域"的真实需求，
  且 `geom` 补上 even-odd/nonzero 点在多边形内判定（含自交路径用例）。
- **键盘焦点模型、多指手势、OffscreenCanvas/worker、WebGPU 绑定包、wasm-gc 宿主绑定**：
  仍在 README "Still deferred" 里，0.4 不排期。
- **收窄 `Path.cmds` 可见性**：破坏性，最早 0.5。

---

## 6. 执行顺序建议

```text
[B4 B1 B3 B6 B2 B5 已完成]  →  A1..A5 (收尾/版本/tag)  →  A6 (真实浏览器 27/27)
      →  C2 (计划侧)  →  C3 (端到端 FPS)  →  C1 (FFI 批处理)
```

阶段 B 已按此顺序完成：先加门禁（B4），再修别名（B1/B3）并把规则写下来（B6），然后
补 `PathBuilder`（B2）与 runner 测试（B5）。剩余工作是阶段 A 的发布收尾，其中 A6 是
唯一需要真实浏览器的门禁——**A6 通过前不打 tag**。C1 放最后是因为它最贵，且需要
C2/C3 提供的基线与测量口径才能判断值不值。

---

## 7. 每项的 DoD（对所有任务生效）

```bash
moon check --deny-warn
moon check --target all --deny-warn
moon test
moon fmt --check
moon info            # .mbti 无意外 diff（0.3/0.4 只允许新增行）
moon build --target js cmd/<touched-demo>
./e2e/local.sh       # 涉及浏览器行为时，目标 27/27
```

- 公开 API 变化：同步 README、CHANGELOG、本文件与 `docs/AGENT_BRIEF.md`；
- 新增 `PlanOp`：两个后端都实现 + 测试；
- 性能改动：先跑 `cmd/bench` 给 before/after 数字，不接受"感觉更快"；
- 不引入运行时依赖（示例 gzip 体积不得增长）。

---

## 8. 风险

| 风险 | 影响 | 应对 |
|---|---|---|
| HTML-in-Canvas 仍是实验特性，规范可能改 | 批处理方案（C1）可能依赖不存在的 API | C1 先做可行性验证再排期；结论写清"减少调用开销"还是"真批处理" |
| 浏览器验收只能在有 GUI 的机器上跑 | 0.3/0.4 的浏览器结论不可复现 | 把 `local.sh` 的失败原因写进发布说明；CI 保持跑 27/27 |
| 别名类缺陷可能还有第三、第四例 | 用户遇到"计划被悄悄改掉" | B6 把规则写进 `AGENT_BRIEF` §3.4，之后新 API 按规则审查 |
| 计划侧优化收益有限（排序仅约 9%） | C2 投入产出比一般 | C2 排在 C1 之前但规模控制在 M；若实测不达标就记录结论并停止 |

---

## 9. 0.3.1 发布与验收记录（2026-11-29）

0.3.0 已于 2026-11-27 发布；随后发现并修复两处"看起来通过、实则未验证"的问题，
因此发布 0.3.1（补丁版本，`.mbti` 相对 0.3.0 无变化）。

| 项 | 结论 |
|---|---|
| 0.3.1 发布 | mooncakes.io 可见；`latest_version = 0.3.1`，`build_status = success` |
| tag 可复现 | 从 `v0.3.1` 干净克隆重建的包 sha256 = `84404074…`，与注册表发布包一致 |
| 0.3.0 归档瑕疵 | 4 个文件因本机 umask 被打成 0600；113 个条目内容逐字节相同，故不影响使用，仅影响"逐字节重建" |
| 测试 | 168/168（0.3.0 为 151）；`PlanOp::approx_eq`、`Path::approx_eq` 由变异测试验证有效 |
| 覆盖率 | 后端无关包 93.3%（871/934 行），`core/plan.mbt` 48% → 96%；CI 门禁 90% |
| CI | push 与 PR 全流程通过：check（含 all targets）、fmt、test、.mbti 新鲜度、覆盖率、打包可复现、9 个 demo 构建、27/27 浏览器验收 |
| 仓库 | GitHub 公开可匿名克隆；gitcode 为同源镜像，`main` 与 `v0.2.0`/`v0.3.0`/`v0.3.1` 均已同步 |

一个值得记下的教训：打包可复现门禁首次在 CI 失败，原因不是包本身，而是脚本把
第一个 zip 复制到了仓库根目录，`moon package` 会把它扫进第二个包。本地之所以"通过"，
是因为先删了 `_build/publish` 且没有在树里留下多余文件——本地验证没有覆盖 CI 的真实顺序。
修复后同时验证了"旧顺序能复现失败、新顺序逐字节一致、改动源码仍会失败"三件事，
避免把门禁改成永远通过。
