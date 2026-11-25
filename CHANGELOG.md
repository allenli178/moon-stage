# Changelog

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

## Unreleased

### Performance

- `hit_stack_next` is now linear in the op count. The previous version copied
  the whole stack on every move-to-top and re-scanned the drawn set when
  filtering, so a frame with N drawables cost O(N²). Measured on Chrome 158 /
  macOS (M5), 5000 piled cards went from 154 ms to 8.1 ms per frame and 10000
  from 966 ms to 182 ms. Semantics (auto push, `preserveHitTestOrder` keeps its
  slot, `clearElementGeometry` removes) are unchanged; all tests pass.
- `cmd/bench` gains `?spread=1`, which lays the cards out as a wide board
  instead of the 5x4 pile. It separates per-draw cost from overdraw: 10k
  cards = 13.4 ms, 20k = 29.9 ms, 50k = 87.6 ms per frame on the same setup.

### Demos

- `cmd/whiteboard`: infinite whiteboard built on the 0.1 API — notes, shapes
  and text stay real DOM inside the canvas. Marquee/group drag, handle resize,
  rotation, double-click editing, undo/redo, z-order, tones and localStorage
  persistence. `?selftest=1` runs 26 headless checks (hit, drag, handle
  geometry, resize, rotate, delete/restore, text edit, persistence, pan and
  cursor-anchored zoom); `e2e/accept.mjs` and CI run it with the rest of the
  matrix.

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

### Verification

- 48 pure MoonBit tests (property tests in `geom`, scheduler/hit-stack tests
  in `core`) plus the README doc tests.
- `e2e/accept.mjs`: 19 headless checks over CDP (I4–I20), skipping canvas
  checks when `drawElementImage` is absent and always exercising the overlay.
- `.github/workflows/ci.yml`: `moon check --deny-warn`, `moon test`, JS build
  and the acceptance suite on push/PR.

### Known limitations

- `extern "js"` is js-backend only; `geom`/`core` compile under wasm-gc.
- Rotation paints the element snapshot through the CTM (no re-rasterisation).
- Opacity uses per-element alpha, not offscreen group compositing.
- Hit testing is a local model; the browser remains the source of truth for
  native events, and `preserveHitTestOrder` keeps a slot rather than moving it.
