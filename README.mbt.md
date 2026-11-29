# moon-stage

Type-safe **HTML-in-Canvas** scene graph for MoonBit — the first MoonBit
package wrapping the [WICG HTML-in-Canvas API](https://github.com/WICG/html-in-canvas).
Chrome 158 exposes it without flags (verified on macOS); older builds need
`chrome://flags/#canvas-draw-element` or an origin-trial token.

Real DOM stays real: text remains searchable (Ctrl+F), inputs focusable,
content accessible — while the scene graph decides where and how every
element is painted into `<canvas content="drawable">`.

## What it looks like

![kanban board painted into a canvas with live inputs and draggable columns](docs/assets/kanban.gif)

`cmd/kanban`: the cards are real DOM inside `<canvas content="drawable">` —
type in them, search with Ctrl+F, drag a card or a column header, right-drag to
pan, wheel over empty space to zoom.

[full-resolution still](docs/assets/kanban.png)

![camera demo: eight cards under a pan/zoom camera](docs/assets/camera.png)

`cmd/camera`: one scene under a camera, plus a named column group and a clip
group (`?clip=1`). Screenshots and the GIF are produced by `e2e/shots.mjs` and
`e2e/make_gif.py` against a headless Chrome, not mocked up.

![whiteboard demo: notes, shapes and text as real DOM on an infinite canvas](docs/assets/whiteboard.png)

`cmd/whiteboard`: an infinite board where notes, shapes and text are real DOM
inside the canvas — double-click to edit, drag a marquee, resize from any
handle, rotate, undo, and reload with the board intact (`localStorage`).

## Architecture

```
geom     Mat3/Vec2/Rect + Path — pure 2D affine and path math, DOMMatrix-aligned
core     SceneNode ADT (Html / Group / Clip) + plan_paint — PURE scheduler
driver   extern "js" FFI shell (drawElementImage, updateElementGeometry,
         paint/pointer/wheel/resize bridges, feature detection)
stage    Stage facade — mount/set_scene/set_props(_many)/hit_test/set_camera,
         per-element layout observation, rotated and path draw paths,
         PathLayer for standalone vector chrome
fallback OverlayStage — the SAME PaintPlan executed as DOM overlay
         (CSS transforms); `mount_any` picks canvas or overlay
```

The scheduler is a pure function of its inputs, `(Scene, Viewport) ->
PaintPlan`, and has no outside-world effects: the only per-frame mutation is
consuming the dirty set, and node updates land in an override table rather
than rebuilding the tree. Plans are plain data, which makes them property-testable
without a browser, runnable by two backends (canvas snapshots / DOM overlay),
and reviewable as a formal API via generated `.mbti` interfaces.

## Quick start

```bash
moon add allenli178/moon-stage
```

### Build a scene and schedule a frame

```mbt check
///|
test {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 200.0, height: 80.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::translate(40.0, 30.0), [card]),
  )
  let plan = scene.plan_paint({
    size: { width: 800.0, height: 600.0, },
    dpr: 2.0,
  })
  debug_inspect(plan.ops.length(), content="1")
  match plan.ops[0] {
    @core.DrawElement(dest~, ..) =>
      debug_inspect(dest, content="{ x: 80, y: 60, width: 400, height: 160 }")
    _ => fail("expected DrawElement")
  }
}
```

Destination rects come out in canvas grid (device pixel) coordinates; the
scheduler keeps `canvasTransform` values in canvas CSS pixel space per the
spec. The 2D path lets the browser auto-sync geometry (hit testing + a11y),
so a plain card needs only one `DrawElement` op.

### Transforms compose child-first

```mbt check
///|
test {
  let m = @geom.Mat3::translate(3.0, 4.0).mul(@geom.Mat3::scale(2.0, 2.0))
  let p = m.apply({ x: 1.0, y: 1.0, })
  assert_true(p.approx_eq({ x: 5.0, y: 6.0, }))
}
```

### Dragging: replace props, get geometry sync for free

```mbt check
///|
test {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(
      size={ width: 50.0, height: 30.0, },
      transform=@geom.Mat3::translate(10.0, 20.0),
      preserve_hit_order=true,
    ),
  )
  guard card.id() is Some(id) else { fail("html node has id") }
  let scene = @core.Scene::new(root=card)
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 2.0,
  }
  // Frame 1 marks everything dirty: preserve_hit_order nodes get an
  // explicit UpdateGeometry (canvasTransform in CSS px) + a draw with
  // preserveElementGeometry=true, so their hit-stack position survives.
  let plan1 = scene.plan_paint(viewport)
  debug_inspect(plan1.ops.length(), content="2")
  // Frame 2 is clean: draw only — hit-stack position preserved.
  debug_inspect(scene.plan_paint(viewport).ops.length(), content="1")
  // Moving the card re-dirties it:
  let _ = scene.replace_props(
    id,
    @core.HtmlProps::make(
      size={ width: 50.0, height: 30.0, },
      transform=@geom.Mat3::translate(30.0, 40.0),
      preserve_hit_order=true,
    ),
  )
  debug_inspect(scene.plan_paint(viewport).ops.length(), content="2")
}
```

### Layout follows the DOM

`Stage::bind` tags each element and observes its border box, so a reflow
(text wrap, responsive rules, an input that grows) updates `props.size`, the
dest rect and the hit box without rebuilding the scene. A burst of
observations is coalesced into one repaint (`kanban/?sizes=1`).

### Rotation and skew

An axis-aligned transform keeps the fast AABB draw path. Rotation/shear
emits `DrawElementTransformed`: the snapshot is drawn in element space under
the context transform, the browser records the rotated quad for hit
testing/a11y, and `Stage::hit_test` inverse-maps the point into element space
(`kanban/?rotate=1` checks pixels, geometry and hits). `dest_of` still returns
the AABB for rotated nodes — use `hit_test` for exactness.

### Camera and named groups

The scene has a camera (`Stage::set_camera`) applied before the root, so pan
and zoom are one matrix update and `dest_of`/`hit_test` describe what is on
screen. `Mat3::around_point` builds zoom-at-cursor transforms. Columns and
panels built with `SceneBuilder::group_named` get an `NodeId` and can be moved
later with `Stage::set_group_transform`, without touching each child's props
(`camera/?selftest=1`, `camera/?group=1`).

### Clip groups

`SceneBuilder::clip(m, rect, children)` (or `clip_named`) clips a subtree to a
rectangle in its local space; nested clips intersect. The scheduler emits
balanced `PushClip`/`PopClip` ops, the canvas runner clips with `ctx.clip()`,
and the overlay runner applies an element-local `clip-path` polygon. Clipped
elements also get a `canvasClip`, so native hit testing and a11y geometry stop
at the clip instead of only the painted pixels (`camera/?clip=1`,
`fallback/?backend=overlay&clip=1`).

### Visibility

Named groups can be shown/hidden with `set_group_visible`. Hidden subtrees
emit no draw ops, and elements that were drawn before get a `ClearGeometry`,
so browser hit testing and a11y drop them too; showing the group re-adds
everything on the next frame. The overlay runner maps this to CSS
`visibility` (`kanban/?hide=1`, `fallback/?backend=overlay&hide=1`).

### Opacity

`set_group_opacity(id, alpha)` multiplies the drawing alpha for a group
subtree; nested groups multiply. Hit testing and a11y are intentionally
unchanged, matching CSS opacity. Canvas applies `globalAlpha` per element, so
overlapping children are not composited as a single layer; the overlay maps
the product to per-card CSS `opacity` (`kanban/?opacity=1`,
`fallback/?backend=overlay&opacity=1`).

### Group drags

`set_props` writes into an O(1) props override table; `set_props_many`
applies a whole selection with a single repaint. The kanban group drag uses
the batched call instead of one repaint per selected card.

### Paths: grids, edges and guides

`PaintPlan` carries `StrokePath` / `FillPath`, so vector art joins the same
plan as the elements and both runners execute it:

```mbt check
///|
test {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 120.0, height: 60.0, }, z=1.0),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [card]),
  )
  // Grid at z=-1 paints under the card, in the same plan.
  scene.set_paths([
    @core.ScenePath::stroke(
      path=@geom.Path::new()
        .move_to({ x: 0.0, y: 0.0, })
        .line_to({ x: 200.0, y: 0.0, }),
      style=@core.PathStrokeStyle::make(color="#cdd6e4", line_width=1.0),
      z=-1.0,
    ),
  ])
  let plan = scene.plan_paint({
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  })
  debug_inspect(plan.ops.length(), content="2")
  assert_true(plan.ops[0] is @core.StrokePath(..))
  assert_true(plan.ops[1] is @core.DrawElement(..))
}
```

Paths are specified in their own local space plus a `Mat3`, exactly like
`HtmlProps.transform`, and the scene camera prefixes them. `Path` (in `geom`)
holds `MoveTo` / `LineTo` / `QuadTo` / `CubicTo` / `Arc` / `Close`, with pure
`bounds`, `flatten` and `polyline_distance` helpers, so hit geometry, bounds
and the drawn pixels all come from one model.

Building a path with the chained helpers (`Path::new().move_to(..).line_to(..)`)
copies the command list once per call, so chaining n commands is Θ(n²). That is
fine for a handful of commands, but a grid or an edge layer must use
`PathBuilder`, which appends in one pass and matches `Path::from_cmds`:

```mbt check
///|
test {
  let builder = @geom.PathBuilder::with_capacity(4)
  let _ = builder.move_to({ x: 0.0, y: 0.0, }).line_to({ x: 10.0, y: 0.0, })
  let path = builder.build()
  debug_inspect(path.length(), content="2")
  // The builder copies on `build`, so it stays usable afterwards.
  let _ = builder.line_to({ x: 20.0, y: 0.0, })
  debug_inspect(builder.build().length(), content="3")
}
```

Measured on the js target (10 000 commands, median): chained helpers 218.7 ms
vs `PathBuilder` 0.139 ms — about 1580x, with `Path::from_cmds` (0.140 ms)
unchanged. `cmd/paths` builds its dot grid this way.

Ownership: `Scene::set_paths` copies the array, but each `ScenePath` keeps its
`Path` by value and `Path.cmds` is a shared array, so treat a submitted path as
immutable.

Two routes exist on purpose:

| route | API | use |
|---|---|---|
| plan paths | `Scene::set_paths` | root-level art that must interleave with root children in `z` (grids, edges) |
| group paths | `Scene::set_group_paths` | art owned by a named `Group`/`Clip`, interleaved with that group's immediate children |
| standalone layer | `@stage.PathLayer` | chrome that must stay out of the scene plan (minimaps, guides, debug overlays) |

Group paths are an independent list, not a new `SceneNode` variant. They inherit
`camera × ancestors × owner × ScenePath.m`, plus the owner's clip, visibility
and opacity. Children win equal-`z` ties; paths retain array order. At the root,
the equal-`z` priority is root children → root-owned paths → legacy `set_paths`.
The setter copies the array, returns `false` for unknown/element/structural ids,
and an empty list removes the owner's paths:

```mbt check
///|
test {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 120.0, height: 60.0, }, z=0.0),
  )
  let group = builder.group_named(@geom.Mat3::translate(20.0, 30.0), [card])
  guard group.id() is Some(gid) else { fail("named group has no id") }
  let scene = @core.Scene::new(root=group)
  assert_true(
    scene.set_group_paths(gid, [
      @core.ScenePath::stroke(
        path=@geom.Path::new()
          .move_to({ x: 0.0, y: 0.0, })
          .line_to({ x: 100.0, y: 0.0, }),
        style=@core.PathStrokeStyle::make(color="#db2777", line_width=2.0),
      ),
    ]),
  )
  let plan = scene.plan_paint({
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  })
  debug_inspect(plan.ops.length(), content="2")
  assert_true(plan.ops[0] is @core.DrawElement(..))
  assert_true(plan.ops[1] is @core.StrokePath(..))
  debug_inspect(
    scene.hit_group_paths(gid, { x: 70.0, y: 30.0, }).length(),
    content="1",
  )
}
```

On the overlay backend, a run of consecutive path ops becomes one absolutely
positioned band canvas whose `z-index` sits between the cards around it, so
`?backend=overlay` interleaves paths and cards the same way the canvas
backend does (`cmd/paths/?backend=overlay`).

### Path hit testing

Elements and paths answer different questions: `hit_test` walks the element
hit stack, `hit_paths` measures distance to stroke geometry. Both take canvas
CSS pixels, so a pointer handler can ask both at once and decide which wins.

```mbt check
///|
test {
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), []),
  )
  scene.set_paths([
    @core.ScenePath::stroke(
      path=@geom.Path::new()
        .move_to({ x: 0.0, y: 0.0, })
        .line_to({ x: 100.0, y: 0.0, }),
      style=@core.PathStrokeStyle::make(color="#7a8aa8", line_width=2.0),
    ),
  ])
  let hits = scene.hit_paths({ x: 50.0, y: 3.0, })
  debug_inspect(hits.length(), content="1")
  debug_inspect(hits[0].index, content="0")
  // 6px away: past the default 4px screen tolerance + 1px half width.
  debug_inspect(scene.hit_paths({ x: 50.0, y: 6.0, }).length(), content="0")
}
```

`tolerance` is a **screen-space** radius (default 4 CSS px) converted per path
by the scale of `camera × ScenePath.m`, so an edge stays equally clickable at
every zoom level. Half the stroke width is added in local units. Hits are
front-most first (larger `z`, then later array index), and `PathHit.distance`
is the centre-line distance in screen pixels. `Path` splits at `MoveTo`
(`subpaths` / `distance_to`), so disconnected subpaths never create phantom
segments between them — a dot grid is dots, not a zig-zag. Dashes are ignored
(gaps are hittable) and fills are not reported yet: the path model has no
point-in-polygon test.

Root-path hits follow the same visibility rules as painting: hiding the root
`Group`/`Clip` suppresses them, and a root `Clip` filters the query point after
inverse mapping through `camera ×` the group's current transform (including
`replace_group`). Group opacity and nested group visibility do not filter root
paths; a singular clip transform reports no hit.

`hit_group_paths(gid, point, tolerance~)` queries only that exact owner's list.
It composes the camera, every ancestor and the owner transform, filters the point
through every inherited clip, and suppresses hits when the owner or an ancestor
is hidden. Opacity (including zero) and viewport culling do not filter hits, and
singular transforms report none. `PathHit.index` is local to the owner's list.
`Stage`, `OverlayStage` and `Mounted` forward both path setters and queries.

Paths still never enter `hit_stack`. Keeping the queries separate preserves the
0.1 hit semantics: `hit_test` keeps answering "which element", `hit_paths`
answers "which edge", and neither commandeers the other. The `cmd/paths` demo
uses this to select an edge (first click) and delete it (second click) while
node drags stay on `hit_test`.

### Viewport culling

Culling is **off by default**, so the 0.1 behaviour is unchanged unless asked
for:

```mbt nocheck
stage.set_cull(Some(120.0))  // CSS-pixel margin, enables culling
stage.set_cull(None)         // back to drawing everything
```

With it on, an `Html` leaf whose scene AABB misses the viewport expanded by
the margin emits no draw op. Because the leaf also leaves the drawn set, the
scheduler's existing teardown runs `ClearGeometry` and drops it from the hit
stack — no extra per-frame bookkeeping. A leaf that reappears is treated as
dirty, so its explicit geometry (`preserveHitTestOrder`, `canvasClip`, a11y)
is re-emitted instead of assumed stale.

The margin is hysteresis: panning by less than the margin does not flip
membership, so a continuous gesture does not re-bind elements on every pointer
move. 64-200 px suits a pan/zoom canvas. Culling only skips leaves — groups
and clips always recurse.

Root and group paths are culled too, by their own rule: the path's conservative
`bounds`, inflated by the Canvas2D miter limit (5 × line width from a vertex),
is transformed by the fully composed path matrix (`camera × ScenePath.m` for
legacy root paths, plus inherited group transforms for group paths) and tested
against the same expanded viewport. A thick edge whose centre line sits just
outside the viewport still draws; off-screen edges emit no
`StrokePath`/`FillPath` at all. Paths carry no browser geometry, so a culled path
needs no `ClearGeometry` and nothing to rebuild when it returns. Path-only boards measure the effect (`cmd/bench`
`?paths=10000&cull=1`, submission side, p50/p95): 10000 edges 1.80/2.50 ms →
1.20/2.10 ms; 20000 edges 3.70/5.80 ms → 2.10/3.70 ms. Those frames have no
element snapshots, so the absolute cost stays far below the card numbers
above; the ratio is the point.

### Choosing a backend

`@fallback.mount_any(canvas~, overlay~)` mounts the canvas runner when the API
exists and the overlay runner otherwise; `Mounted` forwards `bind`,
`set_scene`, `set_props(_many)`, `hit_test`, `dest_of` and `unmount`, so scene
code never branches on the backend. The overlay host must be positioned
exactly over the canvas, and pointer tracking goes through
`Element::track_pointer` (down on the host, move/up on the document) because
overlay cards are real DOM above the canvas.

## Browser wiring (demo)

```mbt nocheck
let stage = @stage.Stage::mount(canvas) // feature detection + RO wiring
stage.bind(id~, element=form)           // NodeId -> drawable element
stage.set_scene(root~)                  // marks dirty, paints, requestPaint
stage.set_props(id~, props~)            // drag/scale hot path (O(1))
stage.set_props_many(updates)           // group drag: one repaint
stage.set_camera(m)                     // pan/zoom the whole scene
stage.set_group_transform(gid, m)       // move a named column/panel
// fit/reset are demo-level math over Stage::dest_of + Stage::set_camera
stage.hit_test({ x, y })                // local hit model (front-most first, quad-aware)
stage.unmount()                         // disconnect observers + paint handler
```

DOM mutations belong in input handlers, never inside `paint` (they apply on
the NEXT rendering update per the spec) — `set_props` repaints synchronously
and forces `requestPaint` because a transform change does not alter the
element snapshot.

Pointer and wheel bridges deliver coordinates in canvas CSS pixels derived
from `clientX/clientY` minus the canvas border box. Do **not** switch them to
`offsetX/offsetY`: once browser hit testing pierces into the drawable
subtree, the event target is the card's own input, so `offsetX` is measured
from that element while the event still bubbles to the canvas.

## Demos (js target, served over http)

| demo | command | shows |
|---|---|---|
| hello | `moon build --target js cmd/hello` | form painted into canvas, input stays live |
| drag | `moon build --target js cmd/drag` | pointer drag + wheel scale, scripted selftest |
| fallback | `moon build --target js cmd/fallback` | `mount_any` canvas/overlay switch; `?backend=overlay` forces the DOM runner, `?selftest=1` drags card0, `?clip=1` clip parity, `?hide=1` visibility parity, `?opacity=1` opacity parity |
| camera | `moon build --target js cmd/camera` | pan/zoom camera, zoom-at-cursor, named column group, clip group; `?selftest=1` `?group=1` `?clip=1` |
| kanban | `moon build --target js cmd/kanban` | rubber-band multi-select, card/column drag, camera pan+zoom+fit, Ctrl+F; `?selftest=1` `?diff=1` `?hit=1` `?sizes=1` `?rotate=1` `?columns=1` `?cam=1` `?fit=1` `?hide=1` `?opacity=1` |
| whiteboard | `moon build --target js cmd/whiteboard` | infinite canvas: notes/shapes/text, marquee, handle resize+rotate, undo/redo, z-order, localStorage; `?selftest=1` (26 checks) |
| paths | `moon build --target js cmd/paths` | interactive node editor: drag a node and its edges follow, click an edge to select it and click again to delete it, drag empty space to pan; `?selftest=1` (pixels/hit/PathLayer), `?pathhit=1` (edge select/delete), `?drag=1` (edges re-attach), `?cull=1` culling, `?grouppaths=1` group-owned reference line + transform/visibility/opacity/hit checks, `?backend=overlay` band canvases |
| bench | `moon build --target js cmd/bench` | `?n=1000` / `?n=5000` throughput; `?spread=1` spreads the cards over a wide board; `?cull=1&margin=120` compares culling on/off; `?split=1` adds approximate plan/execute/draw-FFI/runner avg/p50/p95; reports p50/p95/max |
| glass | `moon build --target js cmd/glass` | WebGPU texture path, manual geometry sync (I5-3D) |

Chrome 158 runs these without flags (verified on macOS). On older Chrome,
enable `chrome://flags/#canvas-draw-element` or register an origin-trial
token (the trial covers Chrome ≤ 154). Serve over http.

## Verification matrix

| # | invariant | where |
|---|---|---|
| I1 | plan == hand derivation; deterministic | pure MoonBit, 168 tests |
| I2 | Mat3 associativity / identity / inverse roundtrip / affine interpolation | pure MoonBit |
| I3 | hit stack follows draw order; `preserveHitTestOrder` keeps an existing slot (pure model + tests) | pure MoonBit |
| I4 | browser `getElementTransform` == derived CSS transform (11/11 nodes: 8 cards + 3 column headers) | headless Chrome 158 (`kanban/?selftest=1`) |
| I5 | manual `updateElementGeometry` -> `getBoundingClientRect` match; also on the animated WebGPU path (I5-3D) | headless Chrome 158 (`kanban/?selftest=1`), I5-3D on Edge |
| I6 | trusted pointer events pierce into the drawable subtree, and the canvas-relative coords land inside the card (`I6-COORD`) | headless Chrome 158, CDP `Input` — PASS |
| I7 | element reflow (CSS-only width change) reaches `props.size`, the dest rect and the hit box | headless Chrome 158 (`?sizes=1`) — PASS |
| I8 | rotated node: geometry matrix rotated, pixels rotated (AABB corner empty), quad-accurate hit test | headless Chrome 158 (`?rotate=1`) — PASS |
| I9 | auto backend selection plus trusted drag on both runners | headless Chrome 158 (`cmd/fallback`, canvas + `?backend=overlay`) — PASS |
| I10 | camera pan/zoom: dests follow the matrix, zoom keeps the cursor hit | headless Chrome 158 (`camera/?selftest=1`) — PASS |
| I11 | named group transform moves its subtree only | headless Chrome 158 (`camera/?group=1`) — PASS |
| I12 | clip group: pixels clipped, local hits filtered, `canvasClip` bounds native hits/a11y | headless Chrome 158 (`camera/?clip=1`) — PASS |
| I13 | overlay clip: element-local `clip-path` polygon and clipped hit testing | headless Chrome 158 (`fallback/?backend=overlay&clip=1`) — PASS |
| I14 | column header drag moves its named group only | headless Chrome 158 (`kanban/?columns=1`) — PASS |
| I15 | right-drag pan + cursor-anchored zoom in the real board | headless Chrome 158 (`kanban/?cam=1`) — PASS |
| I16 | fit frames every card inside the viewport; reset restores the origin | headless Chrome 158 (`kanban/?fit=1`) — PASS |
| I17 | hiding a named group drops dest/hit/pixels and restores on show | headless Chrome 158 (`kanban/?hide=1`) — PASS |
| I18 | overlay group visibility: DOM `visibility` plus hit filtering | headless Chrome 158 (`fallback/?backend=overlay&hide=1`) — PASS |
| I19 | group opacity dims pixels and keeps the hit target | headless Chrome 158 (`kanban/?opacity=1`) — PASS |
| I20 | overlay opacity maps to per-card CSS `opacity`, hits unchanged | headless Chrome 158 (`fallback/?backend=overlay&opacity=1`) — PASS |
| I21 | whiteboard: hit/drag, handle geometry + resize, rotate, undo/redo, delete-restore, persistence, cursor-anchored zoom, DOM text edit | headless Chrome 158 (`whiteboard/?selftest=1`, 26 checks) — PASS |
| I22 | paths: grid stroke and edge cubic reach the canvas, empty space stays clear, the `PathLayer` grid paints, node hit testing still works, paths occupy no hit slot | headless Chrome 158 (`paths/?selftest=1`) — PASS |
| I23 | culling: an off-screen leaf drops out of `dest_of` and `hit_test`, and its geometry is restored when the camera returns | headless Chrome 158 (`paths/?cull=1`) — PASS |
| I24 | overlay paths: one band canvas is created between the cards and every node keeps a dest | headless Chrome 158 (`paths/?backend=overlay&selftest=1`) — PASS |
| I25 | dragging a node moves its dest, re-derives the edges attached to it, and leaves unrelated edges untouched | headless Chrome 158 (`paths/?drag=1`) — PASS |
| I26 | `hit_paths` identifies the clicked edge (index 4, grid is 0), first click selects without panning, second click deletes it and it stops being hittable; `hit_test` still ignores paths | headless Chrome 158 (`paths/?pathhit=1`) — PASS |
| I27 | split benchmark reports finite plan/execute/draw-FFI/runner avg/p50/p95 fields, exact accounting and 20 FFI calls/frame; default output stays unsplit and path mode warns that split is card-only | headless Edge 158 (`bench/?n=20&split=1`) — PASS |
| I28 | group paths follow transform/visibility/opacity, clear and restore through `Mounted`; the magenta line paints above a card and the overlay band follows that card | headless Edge 158 (`paths/?grouppaths=1`, canvas + forced overlay) — PASS |

Differential test: the same scene runs through BOTH backends (canvas
snapshots and DOM overlay); element positions agree 4/4, before and after a
drag (`kanban/?diff=1`).

Run the full local acceptance suite with:

```bash
./e2e/local.sh
```

The script requires MoonBit, Node ≥ 22, Python 3 and `curl`. It finds Chrome or
Edge on `PATH` (also in the standard macOS Applications locations), builds and
copies all nine JS demos, starts a loopback HTTP server and a headless browser
with a temporary profile, then runs the whole 27-check matrix. Both ports must
be free; the script rejects conflicts before building. Override `BROWSER`,
`HTTP_PORT` (default 8765) or `CDP_PORT` (default 9333) as needed. Acceptance has
a 90-second overall deadline. Exit, failure and interruption clean up only the
processes and temporary files it started; failed runs print the HTTP/browser
log tails.

To drive `e2e/accept.mjs` directly, serve the repo and open a Chrome/Edge CDP
port yourself (Node ≥ 22 provides WebSocket). It skips canvas checks when
`drawElementImage` is missing and always exercises the overlay runner. Set
`REQUIRE_CANVAS=1` to make that absence fail, or `SIMULATE_NO_CANVAS=1` to test
the fallback on a capable browser. `.github/workflows/ci.yml` runs its explicit
build/setup plus this suite on every push/PR.

### Coverage gate

CI does not assume the suite still covers what it used to. Alongside
`moon test` it runs `moon coverage analyze` and pipes the summary through
`e2e/coverage_gate.mjs`, which fails the build below 90% on the
backend-agnostic packages (`core`, `geom`, `internal`) or when any of them
drops to zero coverage:

```bash
moon coverage analyze
moon coverage report -f summary --source-paths . > coverage-summary.txt
node e2e/coverage_gate.mjs coverage-summary.txt 90
```

Current pure-package coverage is 93.3% (871/934 lines). The js-only runners
(`stage`, `fallback`, `driver`) and the `cmd/*` demos read 0% in that report by
design: they need a browser, and the 27-check acceptance matrix is what covers
them.

Benchmark (real-clock, CDP; initial headless-Edge run, then re-run on
Chrome 158 / macOS): 1000 cards = 0.8 / 0.86 ms per frame (1000
`drawElementImage` + full replan), cold start 8.7 / 10.4 ms; 5000 cards =
20 / 4.5-5.0 ms per frame, cold start 17.4 / 21.5-27.2 ms. Platform
difference is large at this scale; treat these as submission costs (plan plus
draw calls inside the input handler). Raster/composite happens asynchronously
and is not included, and `fps_est` is capped at 60 rather than measured.
Artifact size: kanban demo 36.8 KB gzipped, no runtime dependencies.

Culling (`cmd/bench/?cull=1&margin=120`, Edge 158 / macOS, wide board, 60
frames, submission-side only):

| n | culling off (p50 / p95) | culling on (p50 / p95) |
|---|---|---|
| 10 000 | 33.5 / 37.5 ms | 5.0 / 6.2 ms |
| 50 000 | 243.4 / 275.0 ms | 37.9 / 46.1 ms |

~6.4x at both sizes, because the cost that disappears is the per-draw
`drawElementImage` call for leaves the viewport cannot reach, not the plan
itself. Absolute numbers here are lower than the `?spread=1` figures quoted
above because the headless software rasterizer used for this run differs; the
ratio is the transferable result.

The default layout piles every card into a 5x4 spot grid, so above ~2k it
mostly measures overdraw. `?spread=1` lays the same cards out as a wide board
and tracks draw cost alone (Chrome 158 / macOS, M5): 10k = 13.4 ms,
20k = 29.9 ms, 50k = 87.6 ms per frame — linear in N, i.e. ~1.3-1.8 µs per
element for replan + `drawElementImage`. `hit_stack_next` is linear too; the
previous copy-per-move implementation made the 5k piled run 154 ms instead of
8 ms.

### Split attribution (`?split=1`)

`cmd/bench/?split=1` keeps a mirror `Scene` synchronized with the cards and
times its pure `plan_paint` separately. `execute` is the remaining time inside
`Stage::set_props`; a page-local wrapper times and counts
`drawElementImage`; `runner = execute - draw_ffi`. Each component reports
avg/p50/p95. This is approximate attribution, not a `Stage` profiler: the
wrapper adds two `performance.now()` calls per draw, the mirror plan is not the
same allocation profile as the runner's internal plan, and asynchronous
raster/composite work after the measured call is excluded. Because the components
are timed independently, derived `execute`/`runner` values can be slightly
negative on tiny scenes; I27 checks finite values and exact accounting rather
than requiring a nonnegative residual. The split total
also starts at `set_props`, while default mode includes the preceding props
lookup and matrix construction.

Fresh release-build measurements (Edge 158.0.4370.33 / macOS 27.2.1 / Apple M5,
1000×900 viewport, 240 frames for 1k and 60 for larger scenes):

| scene | default avg | plan avg (p50/p95) | execute avg (p50/p95) | draw FFI avg (p50/p95) | runner avg (p50/p95) | FFI calls/frame |
|---|---:|---:|---:|---:|---:|---:|
| 1k cards, piled | 1.16 ms | 0.28 (0.30/0.40) | 1.01 (1.00/1.20) | 0.60 (0.60/0.80) | 0.41 (0.40/0.80) | 1 000 |
| 5k cards, piled | 24.69 ms | 2.16 (2.10/2.70) | 24.09 (23.90/25.10) | 21.80 (21.90/22.80) | 2.29 (2.30/3.30) | 5 000 |
| 10k cards, spread | 14.61 ms | 4.57 (4.40/5.40) | 11.32 (11.40/12.70) | 7.82 (7.80/8.70) | 3.50 (3.60/4.80) | 10 000 |
| 50k cards, spread | 99.26 ms | 31.33 (30.00/35.20) | 75.34 (72.50/91.30) | 44.51 (44.00/50.10) | 30.82 (27.00/43.90) | 50 000 |
| 10k cards, spread, cull 120 | 1.73 ms | 1.28 (1.20/1.80) | 0.53 (0.50/1.00) | 0.32 (0.30/0.50) | 0.21 (0.20/0.80) | 441 |
| 50k cards, spread, cull 120 | 12.88 ms | 8.83 (7.70/11.90) | 4.37 (3.70/8.60) | 2.24 (2.20/2.80) | 2.13 (1.30/6.30) | 2 016 |

All component values are milliseconds; parentheses are p50/p95. In paired
runs, the instrumented total was about 3-11% above default mode, so use these
numbers for attribution rather than as replacement throughput figures. They
show why FFI batching is attractive when most cards are visible (draw FFI is
~83% of the 5k piled split total), but not sufficient by itself on a wide 50k
board (~42% FFI, ~29% plan, ~29% runner). With culling at 50k, planning becomes
~67% of the split total and draw FFI only ~17%.

T5 group-path A/B (same source and release profile, Edge 158 / Apple M5,
three-run medians, no group paths installed): restoring the old root two-way
merge as the baseline gave 5k piled `avg_ms` 23.51 → 23.57 and plan 2.07 →
2.08 ms; 10k spread with culling gave `avg_ms` 1.63 → 1.64 and plan 1.20 →
1.20 ms. Empty owner lists take the original fast path; only non-empty group
path lists pay for the additional merge.

## Known boundaries

- `extern "js"` is js-backend-only in the current toolchain; `geom`/`core`
  are backend-agnostic and compile under wasm-gc/native.
- Hit testing: Chrome 158 pierces trusted pointer events into the drawable
  subtree (I6 PASS). Browsers that stop events at the canvas still work
  through `Stage::hit_test`, but native focus/typing inside a card requires
  the pierce.
- WebGPU: the element-texture path requires a paint record that a
  webgpu-context canvas cannot obtain yet (the glass demo degrades to
  geometry-sync-only and reports this precisely).
- `preserveHitTestOrder` is modeled by `hit_stack_next` (pure, tested):
  auto geometry pushes, `preserveHitTestOrder` keeps an existing slot, and
  `clearElementGeometry` removes. The DOM-overlay runner hit-tests in visual
  paint order because the flag has no meaning there.
- The local stack is reset by `set_scene`. With a stable element set it
  mirrors the browser; if a caller keeps browser geometry across a rebuild,
  it should clear/re-bind those elements.
- Rotated nodes are painted through the context transform; the snapshot is
  not re-rastered at the rotated resolution, so extreme scales soften.
- Clip groups clip rendering, local hit testing and native `canvasClip` on
  both backends. Rotated clips are exact for local hits; the browser-facing
  `canvasClip` is their AABB, so native piercing can still reach a corner
  just outside a rotated clip.
- Group opacity is per-element alpha, not offscreen layer compositing: two
  overlapping children of a 0.5 group do not blend as one layer (I19/I20
  verify the per-element behaviour both backends agree on).
- Legacy `set_paths` entries remain root-level and camera-only. Use
  `set_group_paths` for paths that must inherit a named group's transform,
  clip, visibility or opacity; structural groups without ids cannot own paths.
- Path hit testing is a query, not event routing: `hit_paths` and
  `hit_group_paths` report strokes within a screen-pixel tolerance, but fills
  are unsupported (no point-in-polygon in the path model), dashes are ignored,
  and paths still never enter `hit_stack`. Pair either query with `hit_test`,
  or use your own `@geom.polyline_distance` geometry, when edges must be
  clickable.

## API stability

0.1 froze the surface the demos and the acceptance suite exercise; 0.2 adds
to it without changing any of it (`.mbti` diffs for 0.2 are additions only):

| frozen | notes |
|---|---|
| `SceneNode` | `Html(id, props)`, `Group(id?, transform, children)`, `Clip(id?, transform, rect, children)` |
| `HtmlProps` | `size`, `transform`, `z`, `clip`, `preserve_hit_order` |
| `PaintPlan` | `DrawElement`, `DrawElementTransformed`, `UpdateGeometry`, `ClearGeometry`, preserve-aware `hit_stack` |
| `Scene` | camera, `replace_props(_many)`, `replace_group`, `set_group_visible`, `set_group_opacity`, hit-stack model |
| runners | `Stage`, `OverlayStage`, `Mounted` expose the same scene API |
| hit testing | front-most first, quad-aware for rotation, preserve-aware on canvas |

Added in 0.2 (additive — no 0.1 shape changed):

| added | notes |
|---|---|
| `Path` / `PathCmd` (`geom`) | `MoveTo`/`LineTo`/`QuadTo`/`CubicTo`/`Arc`/`Close`; pure `bounds`, `flatten`, `polyline_distance`, `segment_distance` |
| `PlanOp::StrokePath` / `FillPath` | path ops in the plan; never enter `hit_stack` |
| `ScenePath` + `Scene::set_paths` | root-level art interleaved with root children by `z` |
| `Scene::set_cull` | viewport culling, off by default |
| `@stage.PathLayer` | standalone Canvas2D path layer for chrome outside the plan |
| `Stage`/`OverlayStage`/`Mounted::set_paths`, `set_cull` | the same calls on both runners |

Unreleased (0.3) adds, also without changing any existing shape:

| added | notes |
|---|---|
| `PathHit` + `Scene::hit_paths` | stroke hit query in screen-space tolerance; front-most first; never touches `hit_stack` |
| `Stage`/`OverlayStage`/`Mounted::hit_paths` | the same query on both runners |
| `Path::subpaths` / `Path::distance_to` (`geom`) | per-subpath geometry so `MoveTo` gaps are not bridged |
| `Scene::set_group_paths` / `hit_group_paths` | named-group path ownership with inherited transform/clip/visibility/opacity and exact-owner stroke hits |
| `Stage`/`OverlayStage`/`Mounted` group-path forwarding | the same setter and query on both runners |

Still deferred:

- true group compositing (offscreen layer) for opacity; the current
  implementation is per-element alpha;
- batched FFI calls (the per-frame `drawElementImage` count is still the main
  submission cost);
- OffscreenCanvas/worker snapshots;
- keyboard focus model and multi-pointer gestures.

`cmd/paths` is the paths showcase: an interactive node editor built on
`Scene::set_paths`, `Scene::set_group_paths`, `PathLayer` and opt-in culling.

`cmd/whiteboard` is the showcase demo, built on this frozen surface: items,
selection, handles, history and persistence exercise the scene API without
changing it.

See [CHANGELOG.md](CHANGELOG.md) for the 0.3.0 feature set.

## License

Apache-2.0
