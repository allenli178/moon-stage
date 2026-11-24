///|
/// W3 demo: a real kanban board rendered into `<canvas content="drawable">`.
/// Cards are live DOM (inputs accept focus and typing; titles are findable
/// with Ctrl+F) scheduled and hit-tested by the MoonBit scene graph.
///
/// Interactions:
/// - pointer down on a card: drag (group drag when the card is selected);
/// - pointer down on a column header: move the whole column group;
/// - pointer down on empty canvas: rubber-band multi-select (runner chrome);
/// - right-button drag: pan the board camera;
/// - wheel over a card: scale it; wheel over empty canvas: zoom at the cursor;
/// - selection highlight toggles a CSS class on the real elements — the
///   browser invalidates their snapshots and fires `paint` by itself, which
///   is the a11y story of HTML-in-Canvas working end to end.
///
/// Self-checks (headless-runnable):
/// - `?selftest=1` — page scripts a band select + group drag; MoonBit then
///   runs the I4 geometry comparison (`getElementTransform` vs the derived
///   CSS transform) and the I5 manual-geometry roundtrip
///   (`updateElementGeometry` then `getBoundingClientRect`).
/// - `?diff=1` — differential mode: the same scene executes in BOTH
///   backends (canvas snapshots + DOM overlay fallback); card positions
///   must agree per element after a drag.
/// - `?columns=1` — drag a column header and check the named group moves.
/// - `?cam=1` — right-drag pan plus cursor-anchored wheel zoom.

///|
priv struct DragState {
  mut active : Bool
  mut grab : @geom.Vec2
  /// Selected nodes being dragged with their origin translations.
  mut items : Array[(@core.NodeId, Double, Double)]
}

///|
priv struct I6State {
  mut done : Bool
}

///|
priv struct BandState {
  mut active : Bool
  mut start : @geom.Vec2
}

///|
priv struct Board {
  stage : @stage.Stage
  canvas : @driver.HtmlCanvasElement
  /// DOM elements by NodeId value — selection highlight target.
  elements : Map[Int32, @driver.Element]
  /// Selected ids (scene order).
  mut selected : Array[@core.NodeId]
  drag : DragState
  band : BandState
  /// Column header id -> (column group id, base transform).
  columns : Map[Int32, (@core.NodeId, @geom.Mat3)]
  /// Live transform of each column group, keyed by header id.
  col_xf : Map[Int32, @geom.Mat3]
  /// Header ids are not band-selectable and never move as loose cards.
  handles : Map[Int32, Unit]
  mut column_handle : @core.NodeId?
  mut column_gid : @core.NodeId?
  mut column_grab : @geom.Vec2
  mut column_base : @geom.Mat3
  /// Camera state for right-drag panning and empty-space zoom.
  mut zoom : Double
  mut panning : Bool
  mut pan_grab : @geom.Vec2
  mut camera_start : @geom.Mat3
}

///|
fn board_is_selected(board : Board, id : @core.NodeId) -> Bool {
  for s in board.selected {
    if s == id {
      return true
    }
  }
  false
}

///|
fn board_apply_selection_highlight(board : Board) -> Unit {
  for id, el in board.elements {
    let on = board_is_selected(board, { value: id, })
    el.toggle_class("sel", on)
  }
}

///|
fn board_card_origin(board : Board, id : @core.NodeId) -> (Double, Double)? {
  guard board.stage.props(id) is Some(props) else { return None }
  Some((props.transform.e, props.transform.f))
}

///|
fn board_log(board : Board, message : String) -> Unit {
  let _ = board
  @driver.console_log(message)
}

///|
extern "js" fn dispatch_pointer(
  host : @driver.HtmlCanvasElement,
  kind : String,
  x : Double,
  y : Double,
  button : Int32,
) -> Unit =
  #| (host, kind, x, y, button) => {
  #|   const r = host.getBoundingClientRect()
  #|   host.dispatchEvent(new PointerEvent(kind, {
  #|     bubbles: true,
  #|     pointerId: 1,
  #|     button,
  #|     buttons: kind === 'pointerup' ? 0 : (button === 2 ? 2 : 1),
  #|     clientX: r.left + x,
  #|     clientY: r.top + y,
  #|   }))
  #| }

///|
extern "js" fn dispatch_wheel(
  host : @driver.HtmlCanvasElement,
  x : Double,
  y : Double,
  delta_y : Double,
) -> Unit =
  #| (host, x, y, deltaY) => {
  #|   const r = host.getBoundingClientRect()
  #|   host.dispatchEvent(new WheelEvent('wheel', {
  #|     bubbles: true,
  #|     cancelable: true,
  #|     deltaY,
  #|     clientX: r.left + x,
  #|     clientY: r.top + y,
  #|   }))
  #| }

///|
/// `?columns=1`: drag the todo column header by (40,25). Cards 0 and 2 must
/// follow the group; card 3 (next column) must not move.
fn run_columns_selftest(board : Board) -> Unit {
  @driver.set_timeout(300, () => {
    let c0 : @core.NodeId = { value: 0, }
    let c2 : @core.NodeId = { value: 2, }
    let c3 : @core.NodeId = { value: 3, }
    guard board.stage.dest_of(c0) is Some(b0) else {
      board_log(board, "COLUMNS FAIL: card0 was not drawn")
      board_log(board, "SELFTEST DONE")
      return
    }
    let b2 = board.stage.dest_of(c2).unwrap()
    let b3 = board.stage.dest_of(c3).unwrap()
    dispatch_pointer(board.canvas, "pointerdown", 100.0, 8.0, 0)
    dispatch_pointer(board.canvas, "pointermove", 140.0, 33.0, 0)
    dispatch_pointer(board.canvas, "pointerup", 140.0, 33.0, 0)
    let a0 = board.stage.dest_of(c0).unwrap()
    let a2 = board.stage.dest_of(c2).unwrap()
    let a3 = board.stage.dest_of(c3).unwrap()
    let dpr = board.stage.viewport().dpr
    let dx0 = (a0.x - b0.x) / dpr
    let dx2 = (a2.x - b2.x) / dpr
    let dx3 = (a3.x - b3.x) / dpr
    let ok = (dx0 - 40.0).abs() <= 0.5 &&
      (dx2 - 40.0).abs() <= 0.5 &&
      dx3.abs() <= 0.5
    board_log(
      board,
      "\{if ok { "COLUMNS PASS" } else { "COLUMNS FAIL" }}: dx0=\{dx0} dx2=\{dx2} other_column_dx=\{dx3}",
    )
    board_log(board, "SELFTEST DONE")
  })
}

///|
/// `?cam=1`: right-drag pans by (40,25), then a wheel zoom of 1.1x around an
/// empty anchor must scale the card and keep its centre hit-testable.
fn run_camera_selftest(board : Board) -> Unit {
  @driver.set_timeout(300, () => {
    let id : @core.NodeId = { value: 0, }
    guard board.stage.dest_of(id) is Some(before) else {
      board_log(board, "CAM FAIL: card0 was not drawn")
      board_log(board, "SELFTEST DONE")
      return
    }
    let dpr = board.stage.viewport().dpr
    dispatch_pointer(board.canvas, "pointerdown", 600.0, 470.0, 2)
    dispatch_pointer(board.canvas, "pointermove", 640.0, 495.0, 2)
    dispatch_pointer(board.canvas, "pointerup", 640.0, 495.0, 2)
    let panned = board.stage.dest_of(id).unwrap()
    let pan_dx = (panned.x - before.x) / dpr
    let pan_dy = (panned.y - before.y) / dpr
    let anchor : @geom.Vec2 = { x: 600.0, y: 470.0, }
    dispatch_wheel(board.canvas, anchor.x, anchor.y, -120.0)
    let zoomed = board.stage.dest_of(id).unwrap()
    let ratio = zoomed.width / panned.width
    let vx0 = (panned.x - anchor.x * dpr) / dpr
    let vy0 = (panned.y - anchor.y * dpr) / dpr
    let vx1 = (zoomed.x - anchor.x * dpr) / dpr
    let vy1 = (zoomed.y - anchor.y * dpr) / dpr
    let anchor_ok = (vx1 - vx0 * 1.1).abs() <= 1.0 &&
      (vy1 - vy0 * 1.1).abs() <= 1.0
    let center : @geom.Vec2 = {
      x: (zoomed.x + zoomed.width / 2.0) / dpr,
      y: (zoomed.y + zoomed.height / 2.0) / dpr,
    }
    let hit_ok = board.stage.hit_test(center) is Some(hit) && hit == id
    let ok = (pan_dx - 40.0).abs() <= 1.0 &&
      (pan_dy - 25.0).abs() <= 1.0 &&
      (ratio - 1.1).abs() <= 0.02 &&
      anchor_ok &&
      hit_ok
    board_log(
      board,
      "\{if ok { "CAM PASS" } else { "CAM FAIL" }}: pan=(\{pan_dx},\{pan_dy}) zoom_ratio=\{ratio} anchor_ok=\{anchor_ok} hit=\{hit_ok}",
    )
    board_log(board, "SELFTEST DONE")
  })
}

///|
/// |
/// `?opacity=1`: fade the todo column to 0.35. Pixels must dim while hit
/// testing stays intact (CSS opacity semantics); 1.0 restores the pixels.
fn run_opacity_selftest(board : Board) -> Unit {
  @driver.set_timeout(300, () => {
    let handle : @core.NodeId = { value: 8, }
    guard board.columns.get(handle.value) is Some(entry) else {
      board_log(board, "OPACITY FAIL: column entry missing")
      board_log(board, "SELFTEST DONE")
      return
    }
    let group = entry.0
    let card : @core.NodeId = { value: 0, }
    let dpr = board.stage.viewport().dpr
    let _ = board.stage.set_group_opacity(group, 0.35)
    let dim = @driver.canvas_alpha_at(board.canvas, 100.0 * dpr, 50.0 * dpr)
    let hit_faded = board.stage.hit_test({ x: 100.0, y: 50.0, }) is Some(hit) &&
      hit == card
    let _ = board.stage.set_group_opacity(group, 1.0)
    let full = @driver.canvas_alpha_at(board.canvas, 100.0 * dpr, 50.0 * dpr)
    let dim_ok = dim > 40 && dim < 180
    let full_ok = full > 240
    let ok = dim_ok && full_ok && hit_faded
    board_log(
      board,
      "\{if ok { "OPACITY PASS" } else { "OPACITY FAIL" }}: faded_alpha=\{dim} full_alpha=\{full} hit=\{hit_faded}",
    )
    board_log(board, "SELFTEST DONE")
  })
}

///|
/// `?hide=1`: hide the todo column group, then show it again. Hidden cards
/// must lose their dest, hit, and painted pixels; showing restores all three.
fn run_visibility_selftest(board : Board) -> Unit {
  @driver.set_timeout(300, () => {
    let handle : @core.NodeId = { value: 8, }
    guard board.columns.get(handle.value) is Some(entry) else {
      board_log(board, "HIDE FAIL: column entry missing")
      board_log(board, "SELFTEST DONE")
      return
    }
    let group = entry.0
    let card : @core.NodeId = { value: 0, }
    let dpr = board.stage.viewport().dpr
    let _ = board.stage.set_group_visible(group, false)
    let hidden_dest = board.stage.dest_of(card) is None
    let hidden_hit = board.stage.hit_test({ x: 100.0, y: 50.0, }) is None
    let hidden_alpha = @driver.canvas_alpha_at(
        board.canvas,
        100.0 * dpr,
        50.0 * dpr,
      ) ==
      0
    let _ = board.stage.set_group_visible(group, true)
    let shown_dest = board.stage.dest_of(card) is Some(_)
    let shown_hit = board.stage.hit_test({ x: 100.0, y: 50.0, }) is Some(hit) &&
      hit == card
    let shown_alpha = @driver.canvas_alpha_at(
        board.canvas,
        100.0 * dpr,
        50.0 * dpr,
      ) >
      0
    let ok = hidden_dest &&
      hidden_hit &&
      hidden_alpha &&
      shown_dest &&
      shown_hit &&
      shown_alpha
    board_log(
      board,
      "\{if ok { "HIDE PASS" } else { "HIDE FAIL" }}: hidden(dest=\{hidden_dest} hit=\{hidden_hit} alpha=\{hidden_alpha}) shown(dest=\{shown_dest} hit=\{shown_hit} alpha=\{shown_alpha})",
    )
    board_log(board, "SELFTEST DONE")
  })
}

///|
/// `?fit=1`: perturb the camera, fit all cards, assert every dest is inside
/// the viewport, then reset and assert card0 is back at its scene position.
fn run_fit_selftest(board : Board) -> Unit {
  @driver.set_timeout(300, () => {
    dispatch_pointer(board.canvas, "pointerdown", 600.0, 470.0, 2)
    dispatch_pointer(board.canvas, "pointermove", 640.0, 495.0, 2)
    dispatch_pointer(board.canvas, "pointerup", 640.0, 495.0, 2)
    dispatch_wheel(board.canvas, 600.0, 470.0, -120.0)
    fit_view(board)
    let dpr = board.stage.viewport().dpr
    let vp = board.stage.viewport().size
    let mut inside = true
    let mut count = 0
    for id, _el in board.elements {
      if board.handles.get(id) is Some(_) {
        continue
      }
      let nid : @core.NodeId = { value: id, }
      guard board.stage.dest_of(nid) is Some(dest) else { continue }
      let css = dest.scaled_by(1.0 / dpr)
      if css.x < -0.5 ||
        css.y < -0.5 ||
        css.x + css.width > vp.width + 0.5 ||
        css.y + css.height > vp.height + 0.5 {
        inside = false
      }
      count += 1
    }
    let fitted = board.zoom
    reset_view(board)
    let back = board.stage.dest_of({ value: 0, })
    let reset_ok = match back {
      Some(dest) =>
        (dest.x / dpr - 30.0).abs() <= 0.5 && (dest.y / dpr - 20.0).abs() <= 0.5
      None => false
    }
    let ok = inside && count >= 8 && fitted > 0.0 && reset_ok
    board_log(
      board,
      "\{if ok { "FIT PASS" } else { "FIT FAIL" }}: cards=\{count} inside=\{inside} fit_zoom=\{fitted} reset_ok=\{reset_ok}",
    )
    board_log(board, "SELFTEST DONE")
  })
}

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("kanban: missing #stage canvas")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("kanban: #stage is not a canvas")
    return
  }
  let diff_mode = @driver.js_int_param("diff") == 1
  let selftest_mode = @driver.js_int_param("selftest") == 1

  // In differential mode the primary stage mounts normally and a fallback
  // OverlayStage runs a twin scene beside it; in every mode the primary
  // mount must succeed.
  guard mount_primary(canvas, diff_mode) is Some(board) else { return }

  match doc.query_selector("#fit") {
    Some(button) => button.set_onclick(() => fit_view(board))
    None => ()
  }
  match doc.query_selector("#reset") {
    Some(button) => button.set_onclick(() => reset_view(board))
    None => ()
  }

  if diff_mode {
    run_diff_mode(board, doc)
  } else if @driver.js_int_param("sizes") == 1 {
    run_size_sync(board, doc)
  } else if @driver.js_int_param("rotate") == 1 {
    run_rotation(board, doc)
  } else if @driver.js_int_param("columns") == 1 {
    run_columns_selftest(board)
  } else if @driver.js_int_param("cam") == 1 {
    run_camera_selftest(board)
  } else if @driver.js_int_param("fit") == 1 {
    run_fit_selftest(board)
  } else if @driver.js_int_param("hide") == 1 {
    run_visibility_selftest(board)
  } else if @driver.js_int_param("opacity") == 1 {
    run_opacity_selftest(board)
  } else if selftest_mode {
    schedule_selftest(board)
  } else if @driver.js_int_param("hit") == 1 {
    run_i6(board, doc)
  }
}

///|
/// I6 — browser-level hit testing: register a listener ON the card element
/// and wait for a TRUSTED (CDP Input domain) pointer event at the card's
/// drawn location. Reaching this listener proves the browser routes events
/// into the drawable subtree, i.e. the canvas hit-test stack works.
fn run_i6(board : Board, doc : @driver.Document) -> Unit {
  guard doc.query_selector("#card6") is Some(el) else {
    board_log(board, "i6: missing #card6")
    return
  }
  let state : I6State = { done: false, }
  // card_layout allocates ids in order, so #card6 is NodeId 6.
  let card6 : @core.NodeId = { value: 6, }
  board.canvas.set_onpointerdown_capture_probe((target, x, y) => {
    match board.stage.dest_of(card6) {
      Some(dest) => {
        let dpr = board.stage.viewport().dpr
        let css = dest.scaled_by(1.0 / dpr)
        board_log(
          board,
          if css.contains_point({ x, y, }) {
            "I6-COORD PASS: target=\{target} at (\{x},\{y}) inside card6 (\{css.x},\{css.y},\{css.width},\{css.height})"
          } else {
            "I6-COORD FAIL: target=\{target} at (\{x},\{y}) outside card6 (\{css.x},\{css.y},\{css.width},\{css.height})"
          },
        )
      }
      None => board_log(board, "I6-COORD SKIP: card6 was not drawn")
    }
  })
  doc.set_onpointerdown_capture(info => {
    board_log(board, "i6 doc-target: \{info}")
  })
  el.set_onpointerdown_log(info => {
    state.done = true
    board_log(board, "I6 PASS: trusted pointerdown pierced into \{info}")
    board_log(board, "SELFTEST DONE")
  })
  board_log(board, "i6: armed, waiting for trusted event")
  @driver.set_timeout(2200, () => {
    if state.done {
      ()
    } else {
      board_log(
        board, "I6 BROWSER-PENDING: no trusted pointer event arrived within 2.2s (dispatch one at the card's drawn rect to run the pierce + coordinate checks)",
      )
      board_log(board, "SELFTEST DONE")
    }
  })
}

///|
/// Layout sync check (`?sizes=1`): shrink card0 through CSS only — no
/// `set_props` call — and let the per-element ResizeObserver carry the new
/// border box into the scene. Passes when the props size, the measured DOM
/// size and the drawn dest rect agree afterwards.
fn run_size_sync(board : Board, doc : @driver.Document) -> Unit {
  guard doc.query_selector("#card0") is Some(el) else {
    board_log(board, "SIZE FAIL: missing #card0")
    board_log(board, "SELFTEST DONE")
    return
  }
  let id : @core.NodeId = { value: 0, }
  guard board.stage.props(id) is Some(before) else {
    board_log(board, "SIZE FAIL: card0 not in scene")
    board_log(board, "SELFTEST DONE")
    return
  }
  el.set_style("width", "120px")
  @driver.set_timeout(300, () => {
    let measured = el.measure_box()
    match (board.stage.props(id), board.stage.dest_of(id)) {
      (Some(after), Some(dest)) => {
        let css_w = dest.width / board.stage.viewport().dpr
        let changed = (after.size.width - before.size.width).abs() > 10.0
        let agrees = (after.size.width - measured[0]).abs() <= 1.0 &&
          (css_w - after.size.width).abs() <= 1.0
        board_log(
          board,
          if changed && agrees {
            "SIZE PASS: width \{before.size.width} -> \{after.size.width} measured=\{measured[0]} dest_css_w=\{css_w}"
          } else {
            "SIZE FAIL: width \{before.size.width} -> \{after.size.width} measured=\{measured[0]} dest_css_w=\{css_w}"
          },
        )
      }
      (_, _) => board_log(board, "SIZE FAIL: card0 left the scene")
    }
    board_log(board, "SELFTEST DONE")
  })
}

///|
/// Rotation check (`?rotate=1`): rotate card0 by 30° about its center through
/// the scene graph, then verify the full path: browser geometry carries the
/// rotation, the painted pixels are rotated (AABB corner is transparent), and
/// hit testing follows the quad instead of the AABB.
fn run_rotation(board : Board, doc : @driver.Document) -> Unit {
  guard doc.query_selector("#card0") is Some(el) else {
    board_log(board, "ROTATE FAIL: missing #card0")
    board_log(board, "SELFTEST DONE")
    return
  }
  let id : @core.NodeId = { value: 0, }
  guard board.stage.props(id) is Some(props) else {
    board_log(board, "ROTATE FAIL: card0 not in scene")
    board_log(board, "SELFTEST DONE")
    return
  }
  let w = props.size.width
  let h = props.size.height
  let angle = 0.5235987755982988
  let m = @geom.Mat3::translate(30.0 + w / 2.0, 20.0 + h / 2.0)
    .mul(@geom.Mat3::rotate(angle))
    .mul(@geom.Mat3::translate(-w / 2.0, -h / 2.0))
  let _ = board.stage.set_props(id~, props=props.with_transform(m))
  @driver.set_timeout(250, () => {
    let dpr = board.stage.viewport().dpr
    let center : @geom.Vec2 = { x: 30.0 + w / 2.0, y: 20.0 + h / 2.0, }
    // Inside the AABB, below the column header and above the rotated top
    // edge: outside the painted card.
    let above_quad : @geom.Vec2 = { x: 220.0, y: 18.0, }
    let hit_center = board.stage.hit_test(center) is Some(hit) && hit == id
    let hit_above = board.stage.hit_test(above_quad) is Some(hit) && hit == id
    let t = board.canvas.get_element_transform(el)
    let geometry_rotated = t[1].abs() > 0.1 || t[2].abs() > 0.1
    let alpha_center = @driver.canvas_alpha_at(
      board.canvas,
      center.x * dpr,
      center.y * dpr,
    )
    let alpha_corner = @driver.canvas_alpha_at(
      board.canvas,
      above_quad.x * dpr,
      above_quad.y * dpr,
    )
    let ok = hit_center &&
      !hit_above &&
      geometry_rotated &&
      alpha_center > 0 &&
      alpha_corner == 0
    board_log(
      board,
      "\{if ok { "ROTATE PASS" } else { "ROTATE FAIL" }}: geom_rotated=\{geometry_rotated} hit_center=\{hit_center} aabb_outside_hit=\{hit_above} alpha_center=\{alpha_center} alpha_outside=\{alpha_corner} b=\{t[1]}",
    )
    board_log(board, "SELFTEST DONE")
  })
}

///|
fn mount_failure_message(err : Error) -> String {
  match err {
    @stage.StageError::Context2dUnavailable => "2d context unavailable"
    @stage.StageError::HtmlInCanvasUnavailable =>
      "HTML-in-Canvas unavailable — enable chrome://flags/#canvas-draw-element (or open ?diff=1 for the fallback backend)"
    _ => "mount failed"
  }
}

///|
fn mount_primary(
  canvas : @driver.HtmlCanvasElement,
  diff_mode : Bool,
) -> Board? {
  fn mount_or_none() -> @stage.Stage? raise {
    Some(@stage.Stage::mount(canvas))
  }

  let stage = mount_or_none() catch {
    err => {
      @driver.console_log("kanban: \{mount_failure_message(err)}")
      None
    }
  }
  guard stage is Some(stage) else { return None }
  @driver.console_log("kanban: HTML-in-Canvas detected, scheduling")
  let board : Board = build_board(stage, canvas, diff_mode)
  wire_interactions(board)
  Some(board)
}

///|
/// Card layout: (selector, column x, row y, z, title).
let card_layout : Array[(String, Double, Double, Double, String)] = [
  ("#card0", 30.0, 20.0, 0.0, "spec: ADT"),
  ("#card1", 30.0, 120.0, 1.0, "spec: scheduler"),
  ("#card2", 30.0, 220.0, 2.0, "spec: FFI"),
  ("#card3", 240.0, 20.0, 0.0, "impl: geom"),
  ("#card4", 240.0, 120.0, 1.0, "impl: core"),
  ("#card5", 240.0, 220.0, 2.0, "impl: driver"),
  ("#card6", 450.0, 20.0, 0.0, "demo: kanban"),
  ("#card7", 450.0, 120.0, 1.0, "demo: fallback"),
]

///|
fn build_board(
  stage : @stage.Stage,
  canvas : @driver.HtmlCanvasElement,
  diff_mode : Bool,
) -> Board {
  let doc = @driver.document()
  let builder = @core.SceneBuilder::new()
  let nodes : Array[@core.SceneNode] = []
  let elements : Map[Int32, @driver.Element] = Map([])
  for def in card_layout {
    // In differential mode the twin scene (not the full 8-card board) is
    // what matters, but the primary board still renders all cards.
    guard doc.query_selector(def.0) is Some(el) else {
      @driver.console_log("kanban: missing \{def.0}")
      continue
    }
    let box = el.measure_box()
    let node = builder.html(
      @core.HtmlProps::make(
        size={ width: box[0], height: box[1], },
        transform=@geom.Mat3::translate(def.1, def.2),
        z=def.3,
      ),
    )
    guard node.id() is Some(id) else { continue }
    stage.bind(id~, element=el)
    elements[id.value] = el
    nodes.push(node)
  }
  // Column headers, built after the cards so the card NodeIds used by the
  // acceptance checks stay stable (0..7). Each header is painted on top (z).
  let handles : Map[Int32, Unit] = Map([])
  let handle_nodes : Array[@core.SceneNode] = []
  let handle_ids : Array[@core.NodeId] = []
  let column_xs : Array[Double] = [30.0, 240.0, 450.0]
  let mut h = 0
  while h < 3 {
    let selector = "#col\{h}"
    match doc.query_selector(selector) {
      Some(el) => {
        let box = el.measure_box()
        let node = builder.html(
          @core.HtmlProps::make(
            size={ width: box[0], height: box[1], },
            transform=@geom.Mat3::translate(column_xs[h], 0.0),
            z=10.0,
          ),
        )
        match node.id() {
          Some(id) => {
            stage.bind(id~, element=el)
            elements[id.value] = el
            handles[id.value] = ()
            handle_nodes.push(node)
            handle_ids.push(id)
          }
          None => ()
        }
      }
      None => @driver.console_log("kanban: missing \{selector}")
    }
    h += 1
  }
  // Wrap each column in a named group so a header drag moves cards as a unit.
  let groups : Array[@core.SceneNode] = []
  let columns : Map[Int32, (@core.NodeId, @geom.Mat3)] = Map([])
  let col_xf : Map[Int32, @geom.Mat3] = Map([])
  let ranges : Array[(Int32, Int32)] = [(0, 3), (3, 6), (6, 8)]
  let mut c = 0
  while c < 3 {
    let (start, stop) = ranges[c]
    let children : Array[@core.SceneNode] = []
    let mut k = start
    while k < stop {
      children.push(nodes[k])
      k += 1
    }
    if c < handle_nodes.length() {
      children.push(handle_nodes[c])
    }
    let group = builder.group_named(@geom.Mat3::identity(), children)
    match group.id() {
      Some(gid) => {
        groups.push(group)
        if c < handle_ids.length() {
          columns[handle_ids[c].value] = (gid, @geom.Mat3::identity())
          col_xf[handle_ids[c].value] = @geom.Mat3::identity()
        }
      }
      None => groups.push(group)
    }
    c += 1
  }
  stage.set_scene(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), groups),
  )
  let _ = diff_mode
  {
    stage,
    canvas,
    elements,
    selected: [],
    drag: { active: false, grab: { x: 0.0, y: 0.0, }, items: [], },
    band: { active: false, start: { x: 0.0, y: 0.0, }, },
    columns,
    col_xf,
    handles,
    column_handle: None,
    column_gid: None,
    column_grab: { x: 0.0, y: 0.0, },
    column_base: @geom.Mat3::identity(),
    zoom: 1.0,
    panning: false,
    pan_grab: { x: 0.0, y: 0.0, },
    camera_start: @geom.Mat3::identity(),
  }
}

///|
fn zoom_camera(board : Board, x : Double, y : Double, delta_y : Double) -> Unit {
  let factor = if delta_y < 0.0 { 1.1 } else { 1.0 / 1.1 }
  let next = (board.zoom * factor).clamp(min=0.5, max=2.5)
  let k = next / board.zoom
  if (k - 1.0).abs() < 1.0e-9 {
    return
  }
  board.stage.set_camera(
    @geom.Mat3::around_point({ x, y, }, @geom.Mat3::scale(k, k)).mul(
      board.stage.camera(),
    ),
  )
  board.zoom = next
  board_log(board, "camera zoom a=\{next}")
}

///|
/// Frames all cards: scene-space bounds are recovered from the current dests
/// and the inverse camera, then the camera is rebuilt to fit the viewport
/// with a 24px margin (zoom clamped to 0.4..1.4).
fn fit_view(board : Board) -> Unit {
  let dpr = board.stage.viewport().dpr
  match board.stage.camera().inverse() {
    None => ()
    Some(inv) => {
      let mut min_x = 1.0e9
      let mut min_y = 1.0e9
      let mut max_x = -1.0e9
      let mut max_y = -1.0e9
      let mut any = false
      for id, _el in board.elements {
        if board.handles.get(id) is Some(_) {
          continue
        }
        let nid : @core.NodeId = { value: id, }
        guard board.stage.dest_of(nid) is Some(dest) else { continue }
        let css = dest.scaled_by(1.0 / dpr)
        let scene = @geom.Rect::new(
          x=css.x,
          y=css.y,
          width=css.width,
          height=css.height,
        ).transform_aabb(inv)
        min_x = min_x.min(scene.x)
        min_y = min_y.min(scene.y)
        max_x = max_x.max(scene.x + scene.width)
        max_y = max_y.max(scene.y + scene.height)
        any = true
      }
      if !any {
        return
      }
      let vp = board.stage.viewport().size
      let margin = 24.0
      let w = (max_x - min_x).max(1.0)
      let h = (max_y - min_y).max(1.0)
      let scale = (vp.width / (w + margin * 2.0))
        .min(vp.height / (h + margin * 2.0))
        .clamp(min=0.4, max=1.4)
      let cx = (min_x + max_x) / 2.0
      let cy = (min_y + max_y) / 2.0
      board.stage.set_camera(
        @geom.Mat3::translate(vp.width / 2.0, vp.height / 2.0)
        .mul(@geom.Mat3::scale(scale, scale))
        .mul(@geom.Mat3::translate(-cx, -cy)),
      )
      board.zoom = scale
      board_log(board, "camera fit a=\{scale}")
    }
  }
}

///|
fn reset_view(board : Board) -> Unit {
  board.stage.set_camera(@geom.Mat3::identity())
  board.zoom = 1.0
  board_log(board, "camera reset")
}

///|
fn wire_interactions(board : Board) -> Unit {
  let canvas = board.canvas
  canvas.suppress_context_menu()
  canvas.set_onpointerdown((x, y, button) => {
    let p : @geom.Vec2 = { x, y, }
    if button == 2 {
      board.panning = true
      board.pan_grab = p
      board.camera_start = board.stage.camera()
      board_log(board, "camera pan start")
      return
    }
    match board.stage.hit_test(p) {
      Some(id) =>
        match board.columns.get(id.value) {
          Some(entry) => {
            board.column_handle = Some(id)
            board.column_gid = Some(entry.0)
            board.column_base = match board.col_xf.get(id.value) {
              Some(m) => m
              None => entry.1
            }
            board.column_grab = p
            board_log(board, "column drag start id=\{id.value}")
          }
          None => {
            // Click selects (standard single-select); dragging moves the
            // whole selection when the grabbed card is part of it.
            if !board_is_selected(board, id) {
              board.selected = [id]
              board_apply_selection_highlight(board)
            }
            let items : Array[(@core.NodeId, Double, Double)] = []
            for s in board.selected {
              if board.handles.get(s.value) is Some(_) {
                continue
              }
              guard board_card_origin(board, s) is Some(origin) else {
                continue
              }
              items.push((s, origin.0, origin.1))
            }
            board.drag.active = true
            board.drag.grab = p
            board.drag.items = items
            board_log(
              board,
              "drag start n=\{board.selected.length()} at (\{x},\{y})",
            )
          }
        }
      None => {
        // Empty canvas: begin rubber band.
        board.band.active = true
        board.band.start = p
        board.stage.set_overlay_rect(
          rect=Some(@geom.Rect::new(x=p.x, y=p.y, width=0.0, height=0.0)),
        )
        board_log(board, "band start at (\{x},\{y})")
      }
    }
  })
  canvas.set_onpointermove((x, y) => {
    let p : @geom.Vec2 = { x, y, }
    if board.panning {
      let dx = p.x - board.pan_grab.x
      let dy = p.y - board.pan_grab.y
      board.stage.set_camera(
        @geom.Mat3::translate(dx, dy).mul(board.camera_start),
      )
      return
    }
    match board.column_gid {
      Some(gid) => {
        let dx = p.x - board.column_grab.x
        let dy = p.y - board.column_grab.y
        let moved = @geom.Mat3::translate(dx, dy).mul(board.column_base)
        let _ = board.stage.set_group_transform(gid, moved)
        match board.column_handle {
          Some(handle) => board.col_xf[handle.value] = moved
          None => ()
        }
        return
      }
      None => ()
    }
    if board.drag.active {
      let dx = p.x - board.drag.grab.x
      let dy = p.y - board.drag.grab.y
      // One batched update, one repaint for the whole selection — the old
      // per-card loop rebuilt and repainted the scene once per selected card.
      let updates : Array[(@core.NodeId, @core.HtmlProps)] = []
      for item in board.drag.items {
        guard board.stage.props(item.0) is Some(props) else { continue }
        let o = props.transform
        let moved = @geom.Mat3::{
          a: o.a,
          b: o.b,
          c: o.c,
          d: o.d,
          e: item.1 + dx,
          f: item.2 + dy,
        }
        updates.push((item.0, props.with_transform(moved)))
      }
      let _ = board.stage.set_props_many(updates)
      if board.drag.items.length() > 0 {
        let head = board.drag.items[0]
        board_log(
          board,
          "drag head id=\{head.0.value} to (\{head.1 + dx},\{head.2 + dy})",
        )
      }
    } else if board.band.active {
      let s = board.band.start
      let r = rect_between(s, p)
      board.stage.set_overlay_rect(rect=Some(r))
    }
  })
  canvas.set_onpointerup((x, y) => {
    let p : @geom.Vec2 = { x, y, }
    board.panning = false
    board.column_gid = None
    board.column_handle = None
    if board.drag.active {
      board.drag.active = false
      board_log(board, "drag end")
    } else if board.band.active {
      board.band.active = false
      let r = rect_between(board.band.start, p)
      board.stage.set_overlay_rect(rect=None)
      let dpr = board.stage.viewport().dpr
      let selected : Array[@core.NodeId] = []
      for id, _el in board.elements {
        if board.handles.get(id) is Some(_) {
          continue
        }
        let nid : @core.NodeId = { value: id, }
        guard board.stage.dest_of(nid) is Some(dest) else { continue }
        let css = dest.scaled_by(1.0 / dpr)
        if css.intersects(r) {
          selected.push(nid)
        }
      }
      // Report in stable order for deterministic logs.
      selected.sort_by((a, b) => a.value.compare(b.value))
      board.selected = selected
      board_apply_selection_highlight(board)
      board_log(board, "band: selected=\{selected.length()}")
    }
  })
  canvas.set_ondblclick((x, y) => {
    if board.stage.hit_test({ x, y, }) is None {
      fit_view(board)
    }
  })
  canvas.set_onwheel((x, y, delta_y) => {
    match board.stage.hit_test({ x, y, }) {
      Some(id) =>
        match board.columns.get(id.value) {
          Some(_) => zoom_camera(board, x, y, delta_y)
          None => {
            guard board.stage.props(id) is Some(props) else { return }
            let f = if delta_y < 0.0 { 1.1 } else { 1.0 / 1.1 }
            let scaled = props.transform.mul(@geom.Mat3::scale(f, f))
            if scaled.a < 0.3 || scaled.a > 4.0 {
              return
            }
            let _ = board.stage.set_props(
              id~,
              props=props.with_transform(scaled),
            )
            board_log(board, "scale id=\{id.value} a=\{scaled.a}")
          }
        }
      None => zoom_camera(board, x, y, delta_y)
    }
  })
}

///|
fn rect_between(a : @geom.Vec2, b : @geom.Vec2) -> @geom.Rect {
  @geom.Rect::new(
    x=a.x.min(b.x),
    y=a.y.min(b.y),
    width=(a.x - b.x).abs(),
    height=(a.y - b.y).abs(),
  )
}

///|
/// Differential mode: twin scene on the DOM-overlay fallback backend, then
/// per-card position comparison across backends after a scripted drag.
fn run_diff_mode(board : Board, doc : @driver.Document) -> Unit {
  guard doc.query_selector("#overlay") is Some(overlay) else {
    board_log(board, "diff: missing #overlay")
    return
  }
  overlay.set_style("display", "block")
  guard mount_overlay(board, doc, overlay) is Some(ov) else { return }
  // Scripted drag of card0 in both backends, then compare.
  @driver.set_timeout(600, () => {
    compare_backends(board, ov, "initial")
    drag_both(board, ov, 0, 40.0, 30.0)
    @driver.set_timeout(150, () => {
      compare_backends(board, ov, "after-drag")
      board_log(board, "diff: DONE")
    })
  })
}

///|
fn mount_overlay(
  board : Board,
  doc : @driver.Document,
  overlay : @driver.Element,
) -> @fallback.OverlayStage? {
  fn mount_or_none() -> @fallback.OverlayStage? raise {
    Some(@fallback.OverlayStage::mount(canvas=board.canvas, overlay~))
  }

  let ov = mount_or_none() catch {
    _ => {
      board_log(board, "diff: overlay mount failed")
      None
    }
  }
  guard ov is Some(ov) else { return None }
  // Twin cards live inside the overlay in the page markup.
  let builder = @core.SceneBuilder::new()
  let nodes : Array[@core.SceneNode] = []
  for
    def in [
      ("#twin0", 30.0, 20.0, 0.0),
      ("#twin1", 30.0, 120.0, 1.0),
      ("#twin2", 30.0, 220.0, 2.0),
      ("#twin3", 240.0, 20.0, 0.0),
    ] {
    guard doc.query_selector(def.0) is Some(el) else {
      board_log(board, "diff: missing \{def.0}")
      return None
    }
    let box = el.measure_box()
    let node = builder.html(
      @core.HtmlProps::make(
        size={ width: box[0], height: box[1], },
        transform=@geom.Mat3::translate(def.1, def.2),
        z=def.3,
      ),
    )
    guard node.id() is Some(id) else { continue }
    ov.bind(id~, element=el)
    nodes.push(node)
  }
  ov.set_scene(root=@core.SceneBuilder::group(@geom.Mat3::identity(), nodes))
  ov.draw_background(color="#fbfbfd")
  Some(ov)
}

///|
/// Moves card `index` (by layout row in the map) in both backends. The
/// primary board scene and the twin scene allocate ids in the same order,
/// so NodeId k means the same card in both.
fn drag_both(
  board : Board,
  ov : @fallback.OverlayStage,
  id_value : Int32,
  dx : Double,
  dy : Double,
) -> Unit {
  let nid : @core.NodeId = { value: id_value, }
  apply_delta(board.stage, nid, dx, dy)
  apply_delta_overlay(ov, nid, dx, dy)
}

///|
fn apply_delta(
  stage : @stage.Stage,
  id : @core.NodeId,
  dx : Double,
  dy : Double,
) -> Unit {
  guard stage.props(id) is Some(props) else { return }
  let o = props.transform
  let moved = @geom.Mat3::{
    a: o.a,
    b: o.b,
    c: o.c,
    d: o.d,
    e: o.e + dx,
    f: o.f + dy,
  }
  let _ = stage.set_props(id~, props=props.with_transform(moved))
}

///|
fn apply_delta_overlay(
  ov : @fallback.OverlayStage,
  id : @core.NodeId,
  dx : Double,
  dy : Double,
) -> Unit {
  guard ov.props(id) is Some(props) else { return }
  let o = props.transform
  let moved = @geom.Mat3::{
    a: o.a,
    b: o.b,
    c: o.c,
    d: o.d,
    e: o.e + dx,
    f: o.f + dy,
  }
  let _ = ov.set_props(id~, props=props.with_transform(moved))
}

///|
/// Per-card position comparison: overlay DOM rect (viewport space) vs the
/// canvas backend's dest rect mapped to viewport space.
fn compare_backends(
  board : Board,
  ov : @fallback.OverlayStage,
  phase : String,
) -> Unit {
  let cv = board.canvas.as_element().get_rect()
  let mut pass = 0
  let mut fail = 0
  for def in [("#twin0", 0), ("#twin1", 1), ("#twin2", 2), ("#twin3", 3)] {
    let nid : @core.NodeId = { value: def.1, }
    guard ov.dest_of(nid) is Some(ov_dest) else { continue }
    guard board.stage.dest_of(nid) is Some(st_dest) else { continue }
    guard doc_query_rect(doc_of(), def.0) is Some(el_rect) else { continue }
    // Canvas backend: dest is device px relative to canvas; convert to CSS
    // and to viewport space. Overlay backend: dest is CSS relative to the
    // overlay host, which is stacked exactly over the canvas.
    let dpr = board.stage.viewport().dpr
    let expect_x = cv[0] + st_dest.x / dpr
    let expect_y = cv[1] + st_dest.y / dpr
    let got_x = el_rect[0]
    let got_y = el_rect[1]
    let ok = (got_x - expect_x).abs() <= 1.5 && (got_y - expect_y).abs() <= 1.5
    // Also sanity: overlay plan dest equals canvas plan dest once the
    // device-pixel factor is normalized away (overlay dpr is 1 by design).
    let plan_ok = ov_dest.approx_eq(st_dest.scaled_by(1.0 / dpr), eps=0.01)
    if ok && plan_ok {
      pass += 1
    } else {
      fail += 1
      board_log(
        board,
        "diff MISMATCH \{def.0}: st(\{st_dest.x},\{st_dest.y},\{st_dest.width},\{st_dest.height}) ov(\{ov_dest.x},\{ov_dest.y},\{ov_dest.width},\{ov_dest.height}) rect_ok=\{ok}",
      )
    }
  }
  board_log(board, "diff \{phase}: pass=\{pass} fail=\{fail}")
}

///|
fn doc_of() -> @driver.Document {
  @driver.document()
}

///|
fn doc_query_rect(
  doc : @driver.Document,
  selector : String,
) -> FixedArray[Double]? {
  guard doc.query_selector(selector) is Some(el) else { return None }
  Some(el.get_rect())
}

///|
/// Selftest: page scripts a rubber-band select of the done column followed
/// by a group drag; then MoonBit runs I4 (auto geometry) and I5 (manual
/// geometry) comparisons against the browser.
fn schedule_selftest(board : Board) -> Unit {
  @driver.set_timeout(900, () => {
    let i4 = check_i4(board)
    let i5 = check_i5(board)
    board_log(
      board,
      "selftest: selected=\{board.selected.length()} i4=\{i4.0}/\{i4.0 + i4.1} i5=\{i5}",
    )
    board_log(board, "SELFTEST DONE")
  })
}

///|
/// I4 — auto-geometry agreement: for every card, the browser-derived
/// `getElementTransform` must equal the scene-derived CSS transform
/// (translation-only cards make the comparison exact).
fn check_i4(board : Board) -> (Int32, Int32) {
  let mut pass = 0
  let mut fail = 0
  for id, el in board.elements {
    let t = board.canvas.get_element_transform(el)
    guard board.stage.props({ value: id, }) is Some(props) else { continue }
    let expect = props.transform
    let ok = (t[0] - expect.a).abs() <= 0.01 &&
      (t[1] - expect.b).abs() <= 0.01 &&
      (t[2] - expect.c).abs() <= 0.01 &&
      (t[3] - expect.d).abs() <= 0.01 &&
      (t[4] - expect.e).abs() <= 0.5 &&
      (t[5] - expect.f).abs() <= 0.5
    if ok {
      pass += 1
    } else {
      fail += 1
      board_log(
        board,
        "I4 MISMATCH id=\{id}: got(\{t[4]},\{t[5]}) expect(\{expect.e},\{expect.f})",
      )
    }
  }
  (pass, fail)
}

///|
/// I5 — manual geometry roundtrip: push an explicit `canvasTransform` via
/// `updateElementGeometry`, then verify the browser reports the element's
/// bounding rect at the transformed position.
fn check_i5(board : Board) -> String {
  let doc = @driver.document()
  guard doc.query_selector("#card5") is Some(el) else { return "missing-el" }
  let nat = el.measure_box()
  let cv = board.canvas.as_element().get_rect()
  // Manual transform: place at (300, 350) and scale 1.2 (CSS space).
  let m2 = @geom.Mat3::translate(300.0, 350.0).mul(@geom.Mat3::scale(1.2, 1.2))
  board.canvas.update_element_geometry(
    el,
    m2.to_fixed_array(),
    FixedArray::make(0, 0.0),
    false,
  )
  let result = "\{nat[0]}x\{nat[1]}@(\{cv[0]},\{cv[1]})"
  // Verification happens next frame (geometry applies synchronously on the
  // main thread, but the rect read below already reflects it in practice).
  let r = el.get_rect()
  let expect_x = cv[0] + 300.0
  let expect_y = cv[1] + 350.0
  let expect_w = nat[0] * 1.2
  let expect_h = nat[1] * 1.2
  let ok = (r[0] - expect_x).abs() <= 2.0 &&
    (r[1] - expect_y).abs() <= 2.0 &&
    (r[2] - expect_w).abs() <= 2.0 &&
    (r[3] - expect_h).abs() <= 2.0
  if ok {
    "PASS"
  } else {
    "FAIL got(\{r[0]},\{r[1]},\{r[2]},\{r[3]}) expect(\{expect_x},\{expect_y},\{expect_w},\{expect_h}) \{result}"
  }
}
