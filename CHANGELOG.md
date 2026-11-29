# Changelog

## 0.3.1 — 2026-11-29

Patch release: test strengthening, a coverage gate in CI, and a packaging fix.
No public API change — the `.mbti` diff against 0.3.0 is empty.

### Fixed

- The published 0.3.0 archive carried mode 0600 on four files
  (`cmd/paths/moon.pkg`, `cmd/paths/index.html`, `driver/canvas_path.mbt`,
  `stage/path_layer.mbt`) because they were packed from a tree with a
  restrictive local umask, while git records them as 100644. All 113 entries
  matched 0.3.0 byte for byte in content, so this changes nothing when the
  package is consumed, but it meant "rebuild from the tag" and "download from
  the registry" did not produce identical archives. File modes are normalized
  before packing, so `git checkout v0.3.1 && moon package` now reproduces the
  registry archive bit for bit. 0.3.0 stays published and usable.

### Changed

- Test suite 151 → 168. `PlanOp::approx_eq` — the assertion primitive every
  plan test in `core` is written against — had only its `DrawElement` arm
  executed, so a comparison bug in any other arm would have made unrelated
  tests pass for the wrong reason. All arms are now covered field by field and
  the no-op cases are asserted unequal; the same for `Path::approx_eq`.
  Verified by mutation (ignoring alpha, transformed size height,
  `preserve_hit_order`, or the dash pattern each turns the suite red).
- Previously untested public APIs now have tests: `geom.Size::new` /
  `approx_eq`, `Rect::to_fixed_array`, `Rect`/`Mat3::opt_approx_eq`,
  `Vec2::new`, `PathBuilder::arc`/`circle`, `Path::transformed`'s arc radius,
  `PaintPlan::draw_order`. No API change: the `.mbti` diff is empty.
- CI measures coverage instead of assuming it: `moon coverage analyze` plus
  `e2e/coverage_gate.mjs`, which fails below 90% on the backend-agnostic
  packages or when any of them drops to zero. Pure-package coverage is 93.3%
  (871/934 lines); `core/plan.mbt` went from 48% to 96%.
- `moon.mod` `repository` now names the canonical GitHub repository; gitcode
  is the mirror.

## 0.3.0 — 2026-11-27

### Added

- `geom.PathBuilder`: a Θ(n) path constructor for paths with many commands.
  `Path` keeps value semantics, so each chained helper (`Path::move_to`,
  `Path::line_to`, …) copies the whole command list and chaining n commands is
  Θ(n²). `PathBuilder` appends into one buffer (`with_capacity`, `move_to`,
  `line_to`, `quad_to`, `cubic_to`, `arc`, `circle`, `close`, `add_path`,
  `add_cmds`, `build`). Measured on the js target, 10 000 commands, median:
  chained helpers 218.7 ms → `PathBuilder` 0.139 ms (~1580x), matching
  `Path::from_cmds` (0.140 ms). `cmd/paths` now builds its dot grid with it.
  Additive only: no existing signature changed.
- `Scene::hit_paths(point, tolerance~)` and `PathHit`: a pure stroke hit query
  for `ScenePath`. The tolerance is screen-space (default 4 CSS px) and is
  converted per path by the scale of `camera × ScenePath.m`, half the stroke
  width is added in local units, and hits come back front-most first (larger
  `z`, then later array index). `hit_test` and `hit_stack` are untouched:
  paths still never take a hit slot, so the element and path queries can be
  asked independently.
- `Stage::hit_paths`, `OverlayStage::hit_paths` and `Mounted::hit_paths` — the
  same query on both runners.
- `Path::subpaths` and `Path::distance_to` (`geom`): flattening a path to one
  polyline invents segments between `MoveTo` subpaths, so distance queries now
  walk each subpath separately.
- `cmd/paths`: click an edge to select it, click the selected edge to delete
  it, with the selection highlighted in the plan. `?pathhit=1` checks the
  select/delete flow, and `e2e/accept.mjs` gains I26 for it.
- `cmd/bench/?split=1`: approximate plan / execute / `drawElementImage` /
  residual-runner attribution for the card benchmark, with avg/p50/p95 and
  actual FFI calls per frame. A mirror `Scene` times the pure plan; a page-local
  wrapper times the draw calls; I27 checks field validity, accounting, default
  behavior and the card-only limitation. On Edge 158 / Apple M5, 5k piled cards
  measured 2.16 ms plan + 24.09 ms execute (21.80 ms draw FFI); a 50k wide board
  measured 31.33 + 75.34 ms (44.51 ms FFI); with 50k culling the split total was
  13.20 ms, of which plan was 8.83 ms and FFI 2.24 ms. These are wrapper-inclusive
  submission-side estimates, not native FFI costs or end-to-end FPS.
- `Scene::set_group_paths` / `Scene::hit_group_paths`: named `Group` and
  `Clip` owners can now hold their own copied path lists. Paths inherit the
  camera, ancestor/owner transforms, clips, visibility and opacity, merge
  with immediate children by `z` (children first at ties), and never enter
  `hit_stack`. Invalid owners are rejected; an empty list removes ownership.
- `Stage`, `OverlayStage` and `Mounted` forward the group-path APIs, and
  `cmd/paths` gains `?grouppaths=1` with transform, hide/show, opacity and
  clear/restore checks. E2E I28 verifies both backends and that the overlay
  band paints above a card.
- Group-path A/B on Edge 158 / Apple M5, same source and release profile,
  three-run medians: with no group paths, 5k piled cards measured 23.51 →
  23.57 ms avg and 2.07 → 2.08 ms plan; 10k spread with culling measured
  1.63 → 1.64 ms avg and 1.20 → 1.20 ms plan. Empty owner lists use the
  original fast path; no meaningful no-group-path regression was observed.
- `e2e/local.sh`: one-command local acceptance that discovers Chrome/Edge,
  builds and copies all nine JS demos, starts a loopback server and temporary
  headless profile, and runs the 27-check suite. `BROWSER`, `HTTP_PORT` and
  `CDP_PORT` are configurable; port conflicts fail before building, acceptance
  has a 90-second overall deadline, and exit/failure/interruption clean up owned
  processes/files while failures print HTTP/browser log tails. CI setup remains
  explicit and unchanged.

### Changed

- The pure decisions both runners make now live in `internal/run` and are unit
  tested on any target: clip-stack snapshotting, clip containment (including
  the singular-matrix case), opacity multiplication, and the CSS `transform` /
  `clip-path` strings the overlay backend emits. `stage` and `fallback` had no
  unit tests at all — correctness was covered only by browser self-checks — and
  the two copies of this logic could drift apart. Behaviour is unchanged: the
  runners now delegate, so the 151-test suite covers what previously only
  `e2e/accept.mjs` exercised. `internal/run` is not public API.
- `Scene::set_paths` / `Scene::set_group_paths` document their ownership
  boundary explicitly: the array is copied, but each `ScenePath` keeps its
  `Path` by value and `Path.cmds` is a shared `pub(all)` array, so a submitted
  path must be treated as immutable. The same caveat now applies to
  `PathStrokeStyle` built with a struct literal (only `PathStrokeStyle::make`
  copies the dash pattern). A regression test locks the current behaviour;
  narrowing `Path.cmds` to `priv` is a breaking change deferred to a later
  minor release.
- CI now gates the full definition of done, not just `moon check` and
  `moon test`: `moon fmt --check`, `moon info` followed by
  `git diff --exit-code -- '*.mbti'` (generated interfaces must be committed
  and current), and `moon check --target all --deny-warn` (the backend-agnostic
  `geom`/`core` claim is now enforced).
- `Scene::set_cull` now culls root paths as well as `Html` leaves. A path is
  dropped when its conservative bounds, inflated by the Canvas2D miter limit
  (5 × line width) and transformed by `camera × ScenePath.m`, miss the expanded
  viewport. Paths carry no browser geometry, so a culled path is an omitted
  `StrokePath`/`FillPath` op and nothing else. The default stays off, and the
  path rule is conservative: a wide stroke straddling the edge still draws.
- `cmd/bench` gains `?paths=N`: a path-only board (N cubic edges) that
  measures `StrokePath` plan/execute cost and path culling separately from the
  card `drawElementImage` path. Measured on Edge 158 / macOS, 1000x900,
  60 frames, submission side (p50/p95): 10 000 edges 1.80/2.50 ms →
  1.20/2.10 ms with `?cull=1&margin=120`; 20 000 edges 3.70/5.80 ms →
  2.10/3.70 ms. These frames contain no element snapshots, so the absolute
  cost stays far below the card numbers; the ratio (~1.5-1.8x) is what the
  rule buys on a path-heavy board.

### Fixed

- `Scene::paths()` now returns a **copy** instead of the scene's internal
  array. Handing out the live list let a caller mutate a plan that was already
  scheduled: `scene.paths().clear()` silently dropped every root path from the
  next `plan_paint` (measured: 2 ops → 1 op). This was inconsistent with
  `set_paths`/`set_group_paths`, which have copied their input arrays since
  0.2. Signature unchanged; only the ownership guarantee is tightened.
- I27 no longer rejects slightly negative `execute`/`runner` values in the
  split benchmark: both are derived by subtracting independent timings, so a
  tiny scene can legitimately produce a negative residual. Direct durations
  must still be finite and nonnegative, all fields must be finite, and the
  accounting identities remain exact.
- `Scene::hit_paths` now matches root-path painting visibility: a hidden root
  `Group`/`Clip` reports no hits, and a root `Clip` filters the query point
  through `camera ×` the group's current transform. Group opacity and nested
  group visibility remain irrelevant to root paths, matching CSS opacity and
  the root-level path model.
- Path distance for multi-subpath geometry used a single flattened polyline,
  so gaps between subpaths counted as drawn segments (a dot grid became one
  long zig-zag and every point on it reported distance 0). Found by the
  `?pathhit=1` demo check before release; `Path::distance_to` is the fixed
  entry point.

## 0.2.0 — 2026-11-25

Path drawing and viewport culling. Every 0.1 shape is unchanged; all new API
is additive (`.mbti` diffs for `geom`, `core`, `driver`, `stage`, `fallback`
contain zero removed lines).

### Core

- `geom.Path` / `PathCmd`: `MoveTo`, `LineTo`, `QuadTo`, `CubicTo`, `Arc`,
  `Close`, with pure `bounds` (conservative), `flatten` (deterministic),
  `transformed`, `concat`, `approx_eq`, plus `segment_distance` and
  `polyline_distance` for hit geometry. No FFI — compiles under wasm-gc.
- `PlanOp::StrokePath` / `FillPath` with `PathStrokeStyle` (colour, width,
  dash, cap, join) and `PathFillStyle`. Both are no-ops for `hit_stack_next`:
  paths are not elements.
- `ScenePath` + `Scene::set_paths`: root-level paths merged with the root
  children by `z` (stable, children win ties so element-only scenes keep the
  exact 0.1 order). Paths take the scene camera prefix.
- `Scene::set_cull(margin?)`: viewport culling, **off by default**. Leaves
  whose AABB misses the expanded viewport emit no draw op; because they also
  leave the drawn set, the existing teardown clears their geometry and drops
  them from the hit stack. Reappearing leaves are treated as dirty so
  `preserveHitTestOrder`/`canvasClip`/a11y geometry is rebuilt. A viewport
  change also dirties the scene, so a resize reveals new leaves.
- `geom.Rect::intersects_inclusive` (touching edges and zero-area rects
  count) — culling uses it instead of changing `intersects`, which
  rubber-band selection depends on.

### Runners

- `stage::PathLayer`: a standalone Canvas2D path layer on an ordinary
  `<canvas>`, for chrome outside the plan (minimaps, guides, debug overlays).
- `Stage::repaint` executes path ops; `OverlayStage` renders each run of
  consecutive path ops into one band canvas whose `z-index` interleaves with
  the cards, so paths and DOM compose the same way on both backends.
- `Stage`/`OverlayStage`/`Mounted` gain `set_paths` and `set_cull`.
- `OverlayStage::host` / `Mounted::overlay_host` expose the overlay container,
  so a demo can attach `track_pointer` to the element that actually receives
  events when the cards are real DOM above the canvas.
- `driver/canvas_path.mbt`: `moveTo`/`lineTo`/`bezierCurveTo`/
  `quadraticCurveTo`/`arc`/`closePath`/`stroke`/`fill`/`setLineDash`/
  dash offset/cap/join.

### Demos

- `cmd/paths`: an interactive node editor — dot grid and cubic edges as
  paths, four real DOM forms as nodes. **Drag a node** and it follows the
  pointer, its edges are re-derived from the new position, and it is raised
  above its neighbours; **drag empty space** to pan the scene. Demonstrates
  both routes (`PathLayer` z0 layer plus `Scene::set_paths`), `?cull=1`, and
  `?backend=overlay` band canvases. `?selftest=1`, `?drag=1`, `?cull=1` and
  `?backend=overlay&selftest=1` run headless checks.
- `cmd/bench`: `?cull=1&margin=` compares culling on/off and now reports
  `p50_ms`/`p95_ms` alongside avg/max.

### Verification

- 87 tests (was 52): 83 source tests plus the 4 `mbt check` examples in the
  README. 22 of them are path-geometry tests (`geom/path_test.mbt`), and the
  rest cover the culling invariants (off-by-default equivalence, drop +
  `ClearGeometry`, restore with explicit geometry, margin hysteresis,
  viewport-growth reveal).
- `e2e/accept.mjs`: 24 checks (was 20). New: I22 paths, I23 culling,
  I24 overlay path bands, I25 node drag. The 20 existing assertions are
  unchanged, which is the "culling off is a no-op" regression evidence.
- Culling benchmark (`?cull=1&margin=120`, wide board, 60 frames, submission
  side only): 10k nodes 33.5/37.5 ms → 5.0/6.2 ms (p50/p95); 50k nodes
  243.4/275.0 ms → 37.9/46.1 ms. ~6.4x at both sizes.
- CI copies `cmd/paths` with the other demos.

### Fixed (found by auditing array ownership)

- `Scene::set_paths` and `PathStrokeStyle::make` now copy their input arrays.
  Both held the caller's array by reference, so a caller that reused a buffer
  (or mutated a dash pattern after handing it over) could silently change a
  plan that was already scheduled. `Path::from_cmds` already copied; these two
  were the inconsistent ones.
- `cmd/paths`: `?cull=1&drag=1` used to run the culling check only, because
  `cull` was tested before `drag`. Dragging with culling enabled is now the
  path that combination exercises.

### Fixed (found by running the demo on a real 2x display)

- `stage`: the CTM is now applied **before** the path is built. Canvas2D bakes
  the current transform into each point as it is added, so building first and
  transforming at `stroke()` transformed the geometry twice; on a 1x display
  that hid inside the first stroke, but it clipped most of a multi-curve path.
  `stroke_path_op` / `fill_path_op` both follow the correct order now.
- `stage`: a stage mounted before the device-pixel observer fires used to pin
  `viewport.dpr` at 1, which drew each frame at half scale in the top-left
  corner on any high-DPI screen. The initial viewport now takes the live
  `window.devicePixelRatio`, and `sync_viewport` prefers it whenever the
  measured grid ratio disagrees.
- `stage::PathLayer`: follows `window.devicePixelRatio` per paint and owns a
  device-pixel observer, instead of taking a snapshot of the ratio at mount
  time. On a 2x display the old behaviour sized the backing store at CSS size
  and stretched a too-small bitmap (`?dpr` is unaffected: overlay stays 1).
- `fallback`: `flush_band` now clears its accumulator arrays. Without that,
  every later band repainted all earlier paths, so a four-edge board produced
  five identical band canvases instead of one.

### Known limitations

- Paths are root-level only: `ScenePath` interleaves with root children, not
  with nodes inside a `Group`/`Clip`. Fold a group transform into
  `ScenePath.m` to place a path inside one.
- Paths never enter `hit_stack`; clickable edges need application-level hit
  geometry (`@geom.flatten` + `polyline_distance`).
- Culling skips leaves only — group subtrees are always traversed and paths
  are never culled. `dest_of` narrows to "drawn this frame".
- On the overlay backend a frame with many alternating path/card runs creates
  one band canvas per run; batch `set_paths` to keep the band count low.

### Migration from 0.1

Nothing to change: culling is off by default and paths are empty unless
`set_paths` is called. `Scene::dest_of` callers that turn culling on should
treat `None` as "not drawn this frame" rather than "not in the scene".

## 0.1.0 — 2026-11-24

Initial release: a type-safe HTML-in-Canvas scene graph for MoonBit with a
pure scheduler and two runners.

### Core

- `SceneNode` with `Html`, `Group` and `Clip`; named groups
  (`group_named` / `clip_named`) can be moved, hidden and faded after build.
- `plan_paint(Scene, Viewport) -> PaintPlan` with a scene camera, stable
  z-order, dirty-set driven `UpdateGeometry`, and a preserve-aware hit stack
  model (`hit_stack_next`).
- `HtmlProps` updates land in an O(1) override table; `replace_props_many`
  applies a whole selection with one repaint.
- Rotation/skew emit `DrawElementTransformed` with the full matrix; AABB is
  only used where the transform is axis-aligned.
- Clip groups emit `PushClip`/`PopClip`, and clipped elements also get a
  `canvasClip` so native hit testing and a11y stop at the clip boundary.
- Group visibility clears the browser geometry of hidden elements; group
  opacity emits `PushOpacity`/`PopOpacity` (per-element alpha on canvas).

### Runners

- `stage::Stage`: HTML-in-Canvas 2D runner with pointer/wheel bridges,
  element-size observation, rotation, clips, camera, `set_props_many`,
  visibility/opacity and `unmount`.
- `fallback::OverlayStage`: the same plans executed as a DOM overlay
  (CSS transforms, `clip-path`, visibility, opacity).
- `fallback::mount_any`: picks canvas or overlay automatically; `Mounted`
  forwards the whole scene API so callers never branch on the backend.

### Demos

- `hello`, `drag`, `kanban` (camera, column groups, selection, fit/reset,
  visibility/opacity), `camera`, `fallback`, `bench`, `glass`.
- `whiteboard`: infinite whiteboard built on the 0.1 API — notes, shapes and
  text stay real DOM inside the canvas. Marquee/group drag, handle resize,
  rotation, double-click editing, undo/redo, z-order, tones and localStorage
  persistence. `?selftest=1` runs 26 headless checks (hit, drag, handle
  geometry, resize, rotate, delete/restore, text edit, persistence, pan and
  cursor-anchored zoom); `e2e/accept.mjs` and CI run it with the rest of the
  matrix.

### Performance

- `hit_stack_next` is linear in the op count. The previous version copied the
  whole stack on every move-to-top and re-scanned the drawn set when
  filtering, so a frame with N drawables cost O(N²). Measured on Chrome 158 /
  macOS (M5), 5000 piled cards went from 154 ms to 8.1 ms per frame and 10000
  from 966 ms to 182 ms. Semantics (auto push, `preserveHitTestOrder` keeps its
  slot, `clearElementGeometry` removes) are unchanged.
- `cmd/bench` gains `?spread=1`, which lays the cards out as a wide board
  instead of the 5x4 pile. It separates per-draw cost from overdraw: 10k
  cards = 13.4 ms, 20k = 29.9 ms, 50k = 87.6 ms per frame on the same setup.

### Verification

- 48 pure MoonBit tests (property tests in `geom`, scheduler/hit-stack tests
  in `core`) plus the README doc tests (52 total).
- `e2e/accept.mjs`: 20 headless checks over CDP (I4–I21), skipping canvas
  checks when `drawElementImage` is absent and always exercising the overlay.
- `.github/workflows/ci.yml`: `moon check --deny-warn`, `moon test`, JS build
  and the acceptance suite on push/PR.

### Known limitations

- `extern "js"` is js-backend only; `geom`/`core` compile under wasm-gc.
- Rotation paints the element snapshot through the CTM (no re-rasterisation).
- Opacity uses per-element alpha, not offscreen group compositing.
- Hit testing is a local model; the browser remains the source of truth for
  native events, and `preserveHitTestOrder` keeps a slot rather than moving it.
