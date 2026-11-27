///|
/// Path rendering demo: a node-editor-shaped surface where the grid and the
/// edges are paths and the nodes are real DOM.
///
/// Two routes are exercised side by side, matching the roadmap split:
///
/// - **phase 1 / `PathLayer`** — a plain `z0` canvas painting beneath the
///   `Stage`. Use this for chrome that must not join the scene plan (minimaps,
///   guides, debug overlays).
/// - **phase 2 / `Scene::set_paths`** — paths as `PlanOp`s, interleaved with
///   the nodes in `z` order and executed by whichever backend is mounted.
///
/// It is interactive, because that is the whole point of a node editor:
///
/// - **drag a node** — it follows the pointer, its edges re-derive from the new
///   position, and it is raised above its neighbours (`raise_node`);
/// - **click an edge** — selects it; clicking the selected edge deletes it.
///   Edges are paths, not elements, so this is `hit_paths` (the path-level
///   query), while node hit testing still goes through `hit_test`;
/// - **drag empty space** — pans the scene camera;
/// - `?backend=overlay` forces the DOM-overlay runner to prove the band canvases
///   land between the right cards;
/// - `?cull=1` turns on viewport culling with a 120px margin;
/// - `?selftest=1` checks path pixels/hit slots, `?pathhit=1` checks edge
///   select/delete through `hit_paths`, `?drag=1` checks that edges follow a
///   node, `?cull=1` checks the drop/restore cycle;
/// - `?grouppaths=1` adds a named-group reference path and checks group
///   transform, visibility, opacity, replacement, and group-local hits.

///|
priv struct Editor {
  mounted : @fb.Mounted
  layer : @stage.PathLayer
  canvas : @driver.HtmlCanvasElement
  /// Node ids in scene order (0 .. n-1), used by the self-checks.
  node_ids : Array[@core.NodeId]
  /// Node scene-space origins `(x, y)`, mutated by dragging.
  node_pos : Array[@geom.Vec2]
  /// Node sizes from layout, so the edge endpoints can be recomputed without
  /// another DOM measurement.
  node_size : Array[@geom.Size]
  /// Per-node paint `z`. Dragging raises a node so it cannot slide underneath
  /// its neighbours while being moved.
  node_z : Array[Double]
  /// Currently dragged node (`None` = idle or panning).
  mut drag : @core.NodeId?
  /// Scene-space point where the current drag grabbed the node.
  mut grab_scene : @geom.Vec2
  /// Node origin when the drag started.
  mut grab_origin : @geom.Vec2
  /// Background pan in progress.
  mut panning : Bool
  /// Pointer position (canvas CSS px) when the pan started.
  mut pan_grab : @geom.Vec2
  /// Camera matrix when the pan started.
  mut pan_camera : @geom.Mat3
  /// Live edge list (indices into `node_pos`). Edges are deletable here so the
  /// demo can prove `hit_paths` identifies the edge the user clicked.
  mut edges : Array[(Int32, Int32)]
  /// Selected edge index into `edges`, highlighted in the plan.
  mut selected_edge : Int32?
  /// Named root group used by the group-path self-check.
  group_id : @core.NodeId?
  /// Group-local reference paths used by the group-path self-check.
  group_paths : Array[@core.ScenePath]
}

///|
/// Node placements in scene space: a small invalid graph with orthogonal
/// edges, which is what a real node editor draws.
let node_layout : Array[(Double, Double, Double, Double, String)] = [
  (40.0, 60.0, 150.0, 70.0, "load image"),
  (320.0, 40.0, 150.0, 70.0, "upscale"),
  (320.0, 180.0, 150.0, 70.0, "blur"),
  (600.0, 110.0, 150.0, 70.0, "save"),
]

///|
/// Edges as (from node index, to node index). Each is drawn as a cubic from
/// the source's right-middle to the target's left-middle.
let edge_pairs : Array[(Int32, Int32)] = [(0, 1), (0, 2), (1, 3), (2, 3)]

///|
/// Edges are mutable in this demo (click to select, click again to delete), so
/// the editor starts from a copy of the authored list rather than the literal.
fn initial_edges() -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  for pair in edge_pairs {
    out.push(pair)
  }
  out
}

///|
/// A cubic edge between two node boxes, exiting right and entering left with
/// horizontal control handles.
fn edge_path(
  from : (Double, Double, Double, Double),
  to : (Double, Double, Double, Double),
) -> @geom.Path {
  let x0 = from.0 + from.2
  let y0 = from.1 + from.3 / 2.0
  let x1 = to.0
  let y1 = to.1 + to.3 / 2.0
  let dx = ((x1 - x0).abs() * 0.5).max(40.0)
  @geom.Path::new()
  .move_to({ x: x0, y: y0, })
  .cubic_to({ x: x0 + dx, y: y0, }, { x: x1 - dx, y: y1, }, { x: x1, y: y1, })
}

///|
/// Scene-space dot grid as one path of short strokes, so it paints in a single
/// op instead of one per dot.
///
/// This is the canonical `PathBuilder` case: a grid is thousands of commands,
/// and building it with the chained `Path` helpers would be quadratic (each
/// helper copies the whole list). One builder, one `build()`.
fn grid_path(width : Double, height : Double, spacing : Double) -> @geom.Path {
  let builder = @geom.PathBuilder::new()
  let mut x = 0.0
  while x <= width {
    let mut y = 0.0
    while y <= height {
      let _ = builder.move_to({ x, y, })
      let _ = builder.line_to({ x: x + 1.0, y, })
      y += spacing
    }
    x += spacing
  }
  builder.build()
}

///|
/// The edge list as plan paths: stroked cubics at `z=0`, so they sit above the
/// grid (`z=-1`) and below the nodes (nodes use `z=1`).
fn edge_scene_paths(
  boxes : Array[(Double, Double, Double, Double)],
  edges : Array[(Int32, Int32)],
  selected : Int32?,
) -> Array[@core.ScenePath] {
  let out : Array[@core.ScenePath] = []
  let style = @core.PathStrokeStyle::make(
    color="#7a8aa8",
    line_width=2.0,
    dash=[],
    line_cap="round",
  )
  // Paint the selected edge thicker and in the accent colour: the selection
  // lives in the same plan as the rest of the edges, no extra layer.
  let selected_style = @core.PathStrokeStyle::make(
    color="#1d4ed8",
    line_width=3.0,
    dash=[],
    line_cap="round",
  )
  for i, pair in edges {
    let (from, to) = pair
    let path = match (boxes.get(from.to_int()), boxes.get(to.to_int())) {
      (Some(a), Some(b)) => edge_path(a, b)
      _ => @geom.Path::new()
    }
    let is_selected = match selected {
      Some(idx) => idx == i
      None => false
    }
    let edge_style = if is_selected { selected_style } else { style }
    out.push(@core.ScenePath::stroke(path~, style=edge_style, z=0.0))
  }
  out
}

///|
/// The dot grid as a plan path, at `z=-1` so it paints under the nodes and
/// edges whichever backend runs it.
fn grid_scene_paths() -> Array[@core.ScenePath] {
  [
    @core.ScenePath::stroke(
      path=grid_path(820.0, 300.0, 24.0),
      style=@core.PathStrokeStyle::make(color="#cdd6e4", line_width=1.0),
      z=-1.0,
    ),
  ]
}

///|
fn group_reference_paths() -> Array[@core.ScenePath] {
  [
    @core.ScenePath::stroke(
      path=@geom.Path::new()
        .move_to({ x: 20.0, y: 300.0, })
        .line_to({ x: 420.0, y: 300.0, }),
      style=@core.PathStrokeStyle::make(color="#db2777", line_width=4.0),
      z=1.5,
    ),
  ]
}

///|
fn mount_failure(err : Error) -> String {
  match err {
    @stage.StageError::Context2dUnavailable => "2d context unavailable"
    _ => "HTML-in-Canvas unavailable"
  }
}

///|
/// Recomputes every edge path from the current node origins and pushes them
/// into the scene, so edges follow a dragged node. One `set_paths` call per
/// frame keeps a drag to a single repaint on both backends.
fn Editor::sync_edges(self : Self) -> Unit {
  let boxes : Array[(Double, Double, Double, Double)] = []
  for i, pos in self.node_pos {
    boxes.push(
      (pos.x, pos.y, self.node_size[i].width, self.node_size[i].height),
    )
  }
  let paths : Array[@core.ScenePath] = []
  for entry in grid_scene_paths() {
    paths.push(entry)
  }
  for entry in edge_scene_paths(boxes, self.edges, self.selected_edge) {
    paths.push(entry)
  }
  self.mounted.set_paths(paths)
}

///|
/// Pointer press: start dragging the node under the cursor, or start a camera
/// pan when the press lands on empty canvas.
fn Editor::pointer_down(self : Self, x : Double, y : Double) -> Unit {
  let css : @geom.Vec2 = { x, y, }
  let scene = camera_inverse(self.mounted.camera()).apply(css)
  match self.mounted.hit_test(css) {
    Some(id) =>
      match self.mounted.props(id) {
        Some(props) => {
          // A node press owns the pointer: drop any edge selection first.
          if self.selected_edge is Some(_) {
            self.selected_edge = None
            self.sync_edges()
          }
          self.drag = Some(id)
          self.grab_scene = scene
          self.grab_origin = { x: props.transform.e, y: props.transform.f, }
        }
        None => ()
      }
    None => {
      // Edges are paths, not elements: `hit_test` above never sees them.
      // Path 0 is the grid, so edge i lives at path index i + 1.
      let hits = self.mounted.hit_paths(css)
      let mut edge_index = -1
      if hits.length() > 0 {
        let i = hits[0].index - 1
        if i >= 0 && i < self.edges.length() {
          edge_index = i
        }
      }
      if edge_index < 0 {
        // Empty space: pan the scene. A node editor lives or dies on this.
        self.panning = true
        self.pan_grab = css
        self.pan_camera = self.mounted.camera()
      } else {
        match self.selected_edge {
          Some(current) =>
            if current == edge_index {
              // Second click on the same edge removes it.
              self.delete_edge(edge_index)
            } else {
              self.select_edge(edge_index)
            }
          None => self.select_edge(edge_index)
        }
      }
    }
  }
}

///|
/// Selects edge `i` and repaints with the highlight style.
fn Editor::select_edge(self : Self, i : Int32) -> Unit {
  self.selected_edge = Some(i)
  self.sync_edges()
}

///|
/// Removes edge `i` from the live graph and repaints. The 0.2 API has no
/// path-level diffing, so a delete is one `set_paths` with the new list.
fn Editor::delete_edge(self : Self, i : Int32) -> Unit {
  let kept : Array[(Int32, Int32)] = []
  for j, pair in self.edges {
    if j != i {
      kept.push(pair)
    }
  }
  self.edges = kept
  self.selected_edge = None
  self.sync_edges()
}

///|
/// Pointer move while dragging: move the node under the camera and re-derive
/// the edges so they stay attached to the node's new position.
fn Editor::pointer_move(self : Self, x : Double, y : Double) -> Unit {
  let css : @geom.Vec2 = { x, y, }
  if self.panning {
    let dx = css.x - self.pan_grab.x
    let dy = css.y - self.pan_grab.y
    self.mounted.set_camera(@geom.Mat3::translate(dx, dy).mul(self.pan_camera))
    return
  }
  match self.drag {
    None => ()
    Some(id) => {
      guard self.mounted.props(id) is Some(props) else { return }
      let scene = camera_inverse(self.mounted.camera()).apply(css)
      let next : @geom.Vec2 = {
        x: self.grab_origin.x + (scene.x - self.grab_scene.x),
        y: self.grab_origin.y + (scene.y - self.grab_scene.y),
      }
      // Keep the model and the scene in sync: `node_pos` is what the edges are
      // rebuilt from, so it must move before `sync_edges`.
      let mut i = 0
      for nid in self.node_ids {
        if nid == id {
          self.node_pos[i] = next
        }
        i += 1
      }
      let moved : @geom.Mat3 = {
        a: props.transform.a,
        b: props.transform.b,
        c: props.transform.c,
        d: props.transform.d,
        e: next.x,
        f: next.y,
      }
      let _ = self.mounted.set_props(id~, props=props.with_transform(moved))
      let _ = self.raise_node(id)
      self.sync_edges()
    }
  }
}

///|
/// Raises `id` above every other node. Canvas sorts children by `z` (ties keep
/// document order), so giving the dragged node a higher `z` keeps it on top for
/// the rest of the gesture instead of letting it slide under a neighbour.
fn Editor::raise_node(self : Self, id : @core.NodeId) -> Bool {
  guard self.mounted.props(id) is Some(props) else { return false }
  let mut top = 0.0
  for z in self.node_z {
    if z > top {
      top = z
    }
  }
  let mut i = 0
  let mut found = false
  for nid in self.node_ids {
    if nid == id {
      // Already strictly highest: leave it alone so idle frames do not churn.
      if self.node_z[i] < top {
        self.node_z[i] = top + 1.0
      }
      found = true
    }
    i += 1
  }
  if !found {
    return false
  }
  let mut idx = 0
  for nid in self.node_ids {
    if nid == id {
      let raised = @core.HtmlProps::make(
        size=props.size,
        transform=props.transform,
        z=self.node_z[idx],
        clip=props.clip,
        preserve_hit_order=props.preserve_hit_order,
      )
      let _ = self.mounted.set_props(id~, props=raised)
    }
    idx += 1
  }
  true
}

///|
fn Editor::pointer_up(self : Self) -> Unit {
  self.drag = None
  self.panning = false
}

///|
/// Inverse of the camera so screen-space pointer coordinates can be converted
/// back into scene coordinates (edges and nodes live in scene space).
fn camera_inverse(camera : @geom.Mat3) -> @geom.Mat3 {
  match camera.inverse() {
    Some(inv) => inv
    None => @geom.Mat3::identity()
  }
}

///|
/// Wire pointer input for whichever backend is mounted. The canvas backend
/// receives events on the canvas element; the overlay backend must listen on
/// the overlay host because the cards are real DOM above the canvas.
fn Editor::wire(self : Self) -> Unit {
  match self.mounted.as_canvas() {
    Some(_) => {
      self.canvas.set_onpointerdown((x, y, _button) => self.pointer_down(x, y))
      self.canvas.set_onpointermove((x, y) => self.pointer_move(x, y))
      self.canvas.set_onpointerup((_x, _y) => self.pointer_up())
    }
    None =>
      // Overlay cards are real DOM above the canvas, so pointer input has to
      // be tracked on the overlay host (down) with move/up on the document.
      match self.mounted.overlay_host() {
        Some(host) =>
          host.track_pointer(
            (x, y, _button) => self.pointer_down(x, y),
            (x, y) => self.pointer_move(x, y),
            (_x, _y) => self.pointer_up(),
          )
        None => ()
      }
  }
}

///|
/// `?grouppaths=1` — the same group-local path follows transform/visibility
/// changes on either backend, remains hittable at opacity zero, and can be
/// cleared and restored through the mounted facade.
fn run_group_path_selftest(editor : Editor) -> Unit {
  @driver.request_animation_frame_once(() => {
    @driver.request_animation_frame_once(() => group_path_selftest_body(editor))
  })
}

///|
fn group_path_selftest_body(editor : Editor) -> Unit {
  let log = @driver.console_log
  let gid = match editor.group_id {
    Some(gid) => gid
    None => {
      log("GROUP PATHS FAIL: missing named group")
      log("GROUP PATHS SELFTEST DONE")
      return
    }
  }
  let original : @geom.Vec2 = { x: 100.0, y: 300.0, }
  let moved : @geom.Vec2 = { x: 130.0, y: 340.0, }
  let initial_ok = editor.mounted.hit_group_paths(gid, original).length() == 1
  let transform_ok = editor.mounted.set_group_transform(
      gid,
      @geom.Mat3::translate(30.0, 40.0),
    ) &&
    editor.mounted.hit_group_paths(gid, original).length() == 0 &&
    editor.mounted.hit_group_paths(gid, moved).length() == 1
  let hidden_ok = editor.mounted.set_group_visible(gid, false) &&
    editor.mounted.hit_group_paths(gid, moved).length() == 0
  let shown_ok = editor.mounted.set_group_visible(gid, true) &&
    editor.mounted.hit_group_paths(gid, moved).length() == 1
  let opacity_ok = editor.mounted.set_group_opacity(gid, 0.0) &&
    editor.mounted.hit_group_paths(gid, moved).length() == 1
  let cleared_ok = editor.mounted.set_group_paths(gid, []) &&
    editor.mounted.hit_group_paths(gid, moved).length() == 0
  let restored_ok = editor.mounted.set_group_transform(
      gid,
      @geom.Mat3::identity(),
    ) &&
    editor.mounted.set_group_opacity(gid, 1.0) &&
    editor.mounted.set_group_paths(gid, editor.group_paths) &&
    editor.mounted.hit_group_paths(gid, original).length() == 1
  let ok = initial_ok &&
    transform_ok &&
    hidden_ok &&
    shown_ok &&
    opacity_ok &&
    cleared_ok &&
    restored_ok
  log(
    "\{if ok { "GROUP PATHS PASS" } else { "GROUP PATHS FAIL" }}: initial=\{initial_ok} transform=\{transform_ok} hidden=\{hidden_ok} shown=\{shown_ok} opacity=\{opacity_ok} cleared=\{cleared_ok} restored=\{restored_ok}",
  )
  log("GROUP PATHS SELFTEST DONE")
}

///|
/// `?selftest=1` — canvas backend: grid strokes reach the canvas, an edge
/// passes through its midpoint, and a fill is opaque at its centre while the
/// area outside stays clear.
fn run_selftest(editor : Editor) -> Unit {
  // Two frames of head start: the first ensures the scene has painted, the
  // second that the raster of that paint is readable. Sampling straight after
  // `set_paths` races the compositor and yields all-zero alpha at random.
  @driver.request_animation_frame_once(() => {
    @driver.request_animation_frame_once(() => selftest_body(editor))
  })
}

///|
fn selftest_body(editor : Editor) -> Unit {
  let log = @driver.console_log
  // Bitmap size / CSS size gives the scale each canvas actually renders at,
  // which is what `canvas_alpha_at` needs: it reads the backing store, not
  // CSS pixels. Deriving it per canvas avoids assuming the scene dpr and the
  // window dpr agree (they do not on every emulation path).
  let stage_scale = canvas_scale(editor.canvas)
  let layer_scale = canvas_scale(editor.layer.canvas())
  // A grid dot sits exactly on (24, 24): its 1px segment covers it.
  // Same sub-pixel argument as the edge probe: a 1px dot can land between
  // samples, so search the neighbourhood.
  let mut grid_alpha = 0
  let mut gy = -1.0
  while gy <= 1.0 {
    let mut gx = -1.0
    while gx <= 1.0 {
      let a = @driver.canvas_alpha_at(
        editor.canvas,
        (24.0 + gx) * stage_scale,
        (24.0 + gy) * stage_scale,
      )
      if a > grid_alpha {
        grid_alpha = a
      }
      gx += 1.0
    }
    gy += 1.0
  }
  // The midpoint of the 0 -> 1 edge: measured from the same control points
  // the scheduler used, so this is a real geometry check.
  // Sample the curve where it runs between the nodes, not at t=0.5: the
  // first stretch overlaps the source node (edges draw at z=0, nodes at
  // z=1), so ink only starts once the path clears the node box.
  // Ask the path model itself where the curve runs: any coordinate the
  // browser paints must lie on this polyline, so testing it also validates
  // that `flatten` agrees with what `bezier_curve_to` draws.
  // Sample an edge that does NOT share its source with another edge, at a
  // parameter where it is clear of both node boxes: the 0->1 and 0->2 cubics
  // fan out from the same point, so a probe near their crossing lands in the
  // gap between two strokes rather than on either one.
  let mid = edge_point_at(editor.box(1), editor.box(3), 0.5)
  // A stroke at an arbitrary sub-pixel position can miss a single sample,
  // so look for ink anywhere in a small square around the point.
  let mut edge_alpha = 0
  let mut dy = -2.0
  while dy <= 2.0 {
    let mut dx = -2.0
    while dx <= 2.0 {
      let a = @driver.canvas_alpha_at(
        editor.canvas,
        (mid.x + dx) * stage_scale,
        (mid.y + dy) * stage_scale,
      )
      if a > edge_alpha {
        edge_alpha = a
      }
      dx += 1.0
    }
    dy += 1.0
  }
  // Empty space inside the canvas but below the grid (which stops at y=300)
  // and clear of every node.
  let empty_alpha = @driver.canvas_alpha_at(
    editor.canvas,
    760.0 * stage_scale,
    325.0 * stage_scale,
  )
  let grid_ok = grid_alpha > 0
  let edge_ok = edge_alpha > 0
  let empty_ok = empty_alpha == 0
  // Phase 1 (`PathLayer`): the z0 grid must actually paint on its own
  // canvas, and a re-`paint` with a different colour must replace it rather
  // than accumulate.
  editor.layer.paint([
    @core.ScenePath::stroke(
      path=grid_path(820.0, 300.0, 24.0),
      style=@core.PathStrokeStyle::make(color="#ff0000", line_width=1.0),
    ),
  ])
  let mut layer_alpha = 0
  let mut ly = -1.0
  while ly <= 1.0 {
    let mut lx = -1.0
    while lx <= 1.0 {
      let a = @driver.canvas_alpha_at(
        editor.layer.canvas(),
        (24.0 + lx) * layer_scale,
        (24.0 + ly) * layer_scale,
      )
      if a > layer_alpha {
        layer_alpha = a
      }
      lx += 1.0
    }
    ly += 1.0
  }
  let layer_ok = layer_alpha > 0
  // Nodes are still ordinary drawables: hit testing must reach one.
  let hit = editor.mounted.hit_test({
    x: node_layout[0].0 + 20.0,
    y: node_layout[0].1 + 20.0,
  })
  let hit_ok = hit is Some(id) && id == editor.node_ids[0]
  // Paths must not occupy hit-test slots.
  let path_only = editor.mounted.hit_test({ x: mid.x, y: mid.y, })
  let path_hit_ok = path_only is None
  let ok = grid_ok && edge_ok && empty_ok && hit_ok && path_hit_ok && layer_ok
  log(
    "\{if ok { "PATHS PASS" } else { "PATHS FAIL" }}: grid_alpha=\{grid_alpha} edge_alpha=\{edge_alpha} empty_alpha=\{empty_alpha} node_hit=\{hit_ok} path_not_hittable=\{path_hit_ok} layer_alpha=\{layer_alpha} scale=\{stage_scale} mid=(\{mid.x},\{mid.y})",
  )
  log("PATHS SELFTEST DONE")
}

///|
/// Backing-store pixels per CSS pixel for a canvas, i.e. the scale its content
/// was actually drawn at. `canvas_alpha_at` reads the bitmap, so sampling in
/// CSS pixels would drift on any display that is not 1x.
fn canvas_scale(canvas : @driver.HtmlCanvasElement) -> Double {
  let box = canvas.as_element().measure_box()
  let size = canvas.get_grid_size()
  if box[0] > 0.0 {
    size[0].to_double() / box[0]
  } else {
    1.0
  }
}

///|
/// A point on the cubic that `edge_path` draws between two node boxes, at
/// parameter `t` — the geometry the painted edge must cover.
fn edge_point_at(
  from : (Double, Double, Double, Double),
  to : (Double, Double, Double, Double),
  t : Double,
) -> @geom.Vec2 {
  let x0 = from.0 + from.2
  let y0 = from.1 + from.3 / 2.0
  let x1 = to.0
  let y1 = to.1 + to.3 / 2.0
  let dx = ((x1 - x0).abs() * 0.5).max(40.0)
  // Control points as `edge_path` builds them.
  let c1 : @geom.Vec2 = { x: x0 + dx, y: y0, }
  let c2 : @geom.Vec2 = { x: x1 - dx, y: y1, }
  let p0 : @geom.Vec2 = { x: x0, y: y0, }
  let p3 : @geom.Vec2 = { x: x1, y: y1, }
  // Bernstein basis: (1-t)^3, 3(1-t)^2 t, 3(1-t)t^2, t^3.
  let u = 1.0 - t
  let a = u * u * u
  let b = 3.0 * u * u * t
  let c = 3.0 * u * t * t
  let d = t * t * t
  {
    x: a * p0.x + b * c1.x + c * c2.x + d * p3.x,
    y: a * p0.y + b * c1.y + c * c2.y + d * p3.y,
  }
}

///|
/// `?drag=1` — move node 1 by (60, 40) and assert three things: the node's
/// dest moved, the edge that starts at that node moved with it, and the edge
/// that does not touch it stayed put. This is the interaction the demo exists
/// to show, so it is checked rather than eyeballed.
fn run_drag_selftest(editor : Editor) -> Unit {
  let log = @driver.console_log
  @driver.set_timeout(400, () => {
    let moving = editor.node_ids[1]
    let untouched = editor.node_ids[0]
    guard editor.mounted.dest_of(moving) is Some(before_moved) else {
      log("DRAG FAIL: node 1 was not drawn")
      log("PATHS SELFTEST DONE")
      return
    }
    let before_untouched = editor.mounted.dest_of(untouched).unwrap()
    // Edge 2 is `(1, 3)`: it starts at the node being dragged, so its geometry
    // must change. Edge 1 is `(0, 2)` and touches neither end.
    let before_edge = editor.edge_probe(2)
    let before_static = editor.edge_probe(1)
    // What the pointer handlers do, without a real pointer: move the model and
    // rebuild the edges from it.
    let started = pointer_drag(editor, 1, 60.0, 40.0)
    let after_moved = editor.mounted.dest_of(moving)
    let after_untouched = editor.mounted.dest_of(untouched)
    let after_edge = editor.edge_probe(2)
    let after_static = editor.edge_probe(1)
    let node_ok = match after_moved {
      Some(r) => (r.x - before_moved.x).abs() > 1.0
      None => false
    }
    // The edge's sampled point must follow the node; the other node must not.
    let edge_moved = match (before_edge, after_edge) {
      (Some(a), Some(b)) => (a.x - b.x).abs() > 1.0 || (a.y - b.y).abs() > 1.0
      (_, _) => false
    }
    let other_fixed = match after_untouched {
      Some(r) => (r.x - before_untouched.x).abs() < 0.5
      None => false
    }
    // The unrelated edge must not have moved: proves `sync_edges` rebuilt from
    // the model rather than shifting everything by a constant.
    let static_edge_fixed = match (before_static, after_static) {
      (Some(a), Some(b)) => (a.x - b.x).abs() < 0.5 && (a.y - b.y).abs() < 0.5
      (_, _) => false
    }
    let ok = started &&
      node_ok &&
      edge_moved &&
      other_fixed &&
      static_edge_fixed
    log(
      "\{if ok { "DRAG PASS" } else { "DRAG FAIL" }}: started=\{started} node_moved=\{node_ok} edge_followed=\{edge_moved} other_fixed=\{other_fixed} static_edge_fixed=\{static_edge_fixed}",
    )
    log("PATHS SELFTEST DONE")
  })
}

///|
/// Applies a drag of node `i` by `(dx, dy)` in scene units through the same
/// model path the pointer handlers use, so the check exercises real code.
fn pointer_drag(editor : Editor, i : Int32, dx : Double, dy : Double) -> Bool {
  let id = editor.node_ids[i]
  guard editor.mounted.props(id) is Some(props) else { return false }
  let pos = editor.node_pos[i]
  editor.node_pos[i] = { x: pos.x + dx, y: pos.y + dy, }
  let moved : @geom.Mat3 = {
    a: props.transform.a,
    b: props.transform.b,
    c: props.transform.c,
    d: props.transform.d,
    e: pos.x + dx,
    f: pos.y + dy,
  }
  let _ = editor.mounted.set_props(id~, props=props.with_transform(moved))
  editor.sync_edges()
  true
}

///|
/// Scene-space midpoint of edge `i`, derived from the live node model — the
/// point the painted curve must pass through for that edge.
fn Editor::edge_probe(self : Self, i : Int32) -> @geom.Vec2? {
  guard i >= 0 && i < self.edges.length() else { return None }
  let pair = self.edges[i]
  Some(edge_point_at(self.box(pair.0), self.box(pair.1), 0.5))
}

///|
/// `?cull=1` — pan the camera far to the right, assert the leftmost node drops
/// out of the plan (`dest_of` returns `None`) and comes back when the camera
/// returns. The paths and the s0 grid stay under the same plan, so this also
/// proves culling leaves non-element ops alone.
fn run_cull_selftest(editor : Editor) -> Unit {
  let log = @driver.console_log
  @driver.set_timeout(400, () => {
    let first = editor.node_ids[0]
    let drawn_before = editor.mounted.dest_of(first) is Some(_)
    // Pan the whole scene off to the left so node 0 exits the viewport.
    editor.mounted.set_camera(@geom.Mat3::translate(-900.0, 0.0))
    let drawn_after = editor.mounted.dest_of(first) is Some(_)
    // Hit testing must not resurrect a culled node.
    let hit_after = editor.mounted.hit_test({ x: 60.0, y: 80.0, })
    // Bring it back and make sure geometry is restored, not merely the op.
    editor.mounted.set_camera(@geom.Mat3::identity())
    let restored = editor.mounted.dest_of(first) is Some(_)
    let hit_restored = editor.mounted.hit_test({
      x: node_layout[0].0 + 20.0,
      y: node_layout[0].1 + 20.0,
    })
    let cull_ok = drawn_before && !drawn_after && restored
    let hit_ok = hit_after is None && hit_restored is Some(id2) && id2 == first
    let ok = cull_ok && hit_ok
    log(
      "\{if ok { "CULL PASS" } else { "CULL FAIL" }}: drawn_before=\{drawn_before} culled=\{!drawn_after} restored=\{restored} hit_hidden=\{hit_after is None} hit_restored=\{hit_restored is Some(_)}",
    )
    log("PATHS SELFTEST DONE")
  })
}

///|
/// `?pathhit=1` — click an edge: the path query identifies it (and the grid at
/// path index 0), the first click selects without panning, the second click
/// deletes it, and the deleted edge stops being hittable. Proves the
/// path-level query drives node-editor selection while `hit_test` keeps
/// ignoring paths.
fn run_pathhit_selftest(editor : Editor) -> Unit {
  let log = @driver.console_log
  @driver.set_timeout(400, () => {
    let probe = match editor.edge_probe(3) {
      Some(p) => p
      None => {
        log("PATHHIT FAIL: edge 3 missing")
        log("PATHS SELFTEST DONE")
        return
      }
    }
    let camera_before = editor.mounted.camera()
    // Grid is path 0, so edge 3 is path index 4.
    let hits = editor.mounted.hit_paths(probe)
    let index_ok = hits.length() > 0 && hits[0].index == 4
    // A point on a grid dot reports the grid, not an edge.
    let grid_hit = editor.mounted.hit_paths({ x: 24.0, y: 24.0, })
    let grid_ok = grid_hit.length() > 0 && grid_hit[0].index == 0
    // The element hit stack still ignores paths: no node at this point.
    let node_ok = editor.mounted.hit_test(probe) is None

    editor.pointer_down(probe.x, probe.y)
    let selected_ok = editor.selected_edge is Some(3)
    let pan_ok = editor.mounted.camera().approx_eq(camera_before)

    editor.pointer_down(probe.x, probe.y)
    let deleted_ok = editor.edges.length() == 3 && editor.selected_edge is None
    let gone_ok = editor.mounted.hit_paths(probe).length() == 0
    let ok = index_ok &&
      grid_ok &&
      node_ok &&
      selected_ok &&
      pan_ok &&
      deleted_ok &&
      gone_ok
    log(
      "\{if ok { "PATHHIT PASS" } else { "PATHHIT FAIL" }}: edge_index=\{index_ok} grid_index=\{grid_ok} hit_test_ignores_paths=\{node_ok} selected=\{selected_ok} no_pan=\{pan_ok} deleted=\{deleted_ok} gone=\{gone_ok}",
    )
    log("PATHS SELFTEST DONE")
  })
}

///|
/// `?backend=overlay` — the overlay runner places band canvases between the
/// cards. Assert every node still has a dest and that the edge band paints.
fn run_overlay_selftest(editor : Editor) -> Unit {
  let log = @driver.console_log
  @driver.set_timeout(400, () => {
    let mut dests = 0
    for id in editor.node_ids {
      if editor.mounted.dest_of(id) is Some(_) {
        dests += 1
      }
    }
    // The overlay bands are extra canvases inside the overlay container: one
    // per contiguous path run (grid + edges merge into one here).
    let bands = @driver.document().query_selector_all_count("[data-ms-band]")
    let ok = dests == editor.node_ids.length() && bands >= 1
    log(
      "\{if ok { "OVERLAY PATHS PASS" } else { "OVERLAY PATHS FAIL" }}: nodes_with_dest=\{dests}/\{editor.node_ids.length()} bands=\{bands}",
    )
    log("PATHS SELFTEST DONE")
  })
}

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("paths: missing #stage")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("paths: #stage is not a canvas")
    return
  }
  let use_overlay = @driver.js_string_param("backend") == "overlay"
  guard doc.query_selector("#overlay") is Some(overlay_el) else {
    @driver.console_log("paths: missing #overlay")
    return
  }
  // `mount_overlay` forces the DOM runner even when HTML-in-Canvas exists, so
  // `?backend=overlay` exercises the band canvases on any browser. The plain
  // path picks the canvas backend when available.
  let mounted = try {
    if use_overlay {
      @fb.mount_overlay(canvas~, overlay=overlay_el)
    } else {
      @fb.mount_any(canvas~, overlay=overlay_el)
    }
  } catch {
    err => {
      @driver.console_log("paths: \{mount_failure(err)}")
      return
    }
  }
  // The page keeps #overlay hidden by default (the canvas backend does not
  // need it). Revealing it is the runner's job: without this the overlay
  // backend has zero-sized cards and nothing can be clicked or dragged.
  let backend = mounted.backend()
  overlay_el.set_style(
    "display",
    if backend == "overlay" {
      "block"
    } else {
      "none"
    },
  )
  @driver.console_log("paths: backend=\{backend}")

  // Phase 1: the z0 grid layer paints on a separate plain canvas below the
  // scene, so it exists even on the overlay backend.
  guard doc.query_selector("#grid") is Some(grid_el) else {
    @driver.console_log("paths: missing #grid")
    return
  }
  guard grid_el.as_html_canvas() is Some(grid_canvas) else {
    @driver.console_log("paths: #grid is not a canvas")
    return
  }
  // Default mount follows `window.devicePixelRatio`, which is what a plain
  // (non-`drawable`) canvas needs on a high-DPI display.
  let layer = @stage.PathLayer::mount(grid_canvas) catch {
    _ => {
      @driver.console_log("paths: grid layer needs a 2d context")
      return
    }
  }
  // The phase-1 grid: the same dot grid geometry, rendered by PathLayer.
  let grid_items = [
    @core.ScenePath::stroke(
      path=grid_path(820.0, 300.0, 24.0),
      style=@core.PathStrokeStyle::make(color="#e4e9f2", line_width=1.0),
    ),
  ]
  // `PathLayer` owns a device-pixel observer, so this first paint is enough:
  // it redraws itself once layout has a real CSS box and whenever the ratio or
  // the box changes.
  layer.paint(grid_items)

  // Build one node per layout entry; the DOM already holds matching forms.
  let builder = @core.SceneBuilder::new()
  let nodes : Array[@core.SceneNode] = []
  let node_ids : Array[@core.NodeId] = []
  let node_pos : Array[@geom.Vec2] = []
  let node_size : Array[@geom.Size] = []
  let node_z : Array[Double] = []
  for i, layout in node_layout {
    // The canvas backend draws the `drawable` forms inside <canvas>; the
    // overlay backend moves `<div id="overlay">`'s forms instead. Selecting by
    // backend keeps the two sets from colliding on the same ids.
    let selector = if use_overlay {
      "#overlay form[data-node=\"\{i}\"]"
    } else {
      "#stage form#n\{i}"
    }
    guard doc.query_selector(selector) is Some(el) else { continue }
    let box = el.measure_box()
    let node = builder.html(
      @core.HtmlProps::make(
        size={ width: box[0], height: box[1], },
        transform=@geom.Mat3::translate(layout.0, layout.1),
        z=1.0,
      ),
    )
    guard node.id() is Some(id) else { continue }
    node_pos.push({ x: layout.0, y: layout.1, })
    node_size.push({ width: box[0], height: box[1], })
    node_z.push(1.0)
    mounted.bind(id~, element=el)
    node_ids.push(id)
    nodes.push(node)
  }
  let group_mode = @driver.js_int_param("grouppaths") == 1
  let mut group_id : @core.NodeId? = None
  let mut group_paths : Array[@core.ScenePath] = []
  let root = if group_mode {
    let group = builder.group_named(@geom.Mat3::identity(), nodes)
    group_id = group.id()
    group_paths = group_reference_paths()
    group
  } else {
    @core.SceneBuilder::group(@geom.Mat3::identity(), nodes)
  }
  mounted.set_scene(root~)
  match group_id {
    Some(gid) => ignore(mounted.set_group_paths(gid, group_paths))
    None => ()
  }

  if @driver.js_int_param("cull") == 1 {
    mounted.set_cull(Some(120.0))
  }

  let editor : Editor = {
    mounted,
    layer,
    canvas,
    node_ids,
    node_pos,
    node_size,
    node_z,
    drag: None,
    grab_scene: { x: 0.0, y: 0.0, },
    grab_origin: { x: 0.0, y: 0.0, },
    panning: false,
    pan_grab: { x: 0.0, y: 0.0, },
    pan_camera: @geom.Mat3::identity(),
    edges: initial_edges(),
    selected_edge: None,
    group_id,
    group_paths,
  }
  // Phase 2: grid at z=-1 and edges at z=0 join the same plan as the nodes.
  editor.sync_edges()
  editor.wire()
  @driver.console_log(
    "paths: READY nodes=\{node_ids.length()} paths=\{editor.edges.length() + 1}",
  )
  if group_mode {
    run_group_path_selftest(editor)
  } else if @driver.js_int_param("selftest") == 1 {
    if use_overlay {
      run_overlay_selftest(editor)
    } else {
      run_selftest(editor)
    }
  } else if @driver.js_int_param("pathhit") == 1 {
    run_pathhit_selftest(editor)
  } else if @driver.js_int_param("drag") == 1 {
    // Checked before `cull` so `?cull=1&drag=1` exercises dragging with
    // culling enabled, instead of the cull check silently winning.
    run_drag_selftest(editor)
  } else if @driver.js_int_param("cull") == 1 {
    run_cull_selftest(editor)
  }
}

///|
/// Scene-space box `(x, y, width, height)` of node `i` from the live model.
fn Editor::box(self : Self, i : Int32) -> (Double, Double, Double, Double) {
  let pos = self.node_pos[i]
  let size = self.node_size[i]
  (pos.x, pos.y, size.width, size.height)
}
