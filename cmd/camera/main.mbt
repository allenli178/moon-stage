///|
/// W5 demo: a pan/zoom camera over a scene larger than the viewport.
///
/// - drag the empty background to pan (`camera = translate * camera`)
/// - wheel over the canvas to zoom at the cursor
///   (`camera = around_point(cursor, scale) * camera`)
///
/// Hit testing follows because the scheduler applies the camera before the
/// root, so `dest_of`/`hit_test` always describe what is on screen.
///
/// `?selftest=1` pans by (40, 25), then zooms 1.1x around card0's center and
/// asserts the dest moved/zoomed and that the card under the cursor stayed.

///|
priv struct Board {
  stage : @stage.Stage
  canvas : @driver.HtmlCanvasElement
  /// Left column group, movable as a unit (right column stays put).
  col0 : @core.NodeId
  /// First card of the right column (used to prove it did not move).
  right_card : @core.NodeId
  mut zoom : Double
  mut panning : Bool
  mut grab : @geom.Vec2
  mut camera_start : @geom.Mat3
}

///|
extern "js" fn dispatch_pointer(
  host : @driver.HtmlCanvasElement,
  kind : String,
  x : Double,
  y : Double,
) -> Unit =
  #| (host, kind, x, y) => {
  #|   const r = host.getBoundingClientRect()
  #|   host.dispatchEvent(new PointerEvent(kind, {
  #|     bubbles: true,
  #|     pointerId: 1,
  #|     button: 0,
  #|     buttons: kind === 'pointerup' ? 0 : 1,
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
/// (selector, local x inside its column, y). Columns are named groups, so the
/// whole left column can move with one `set_group_transform`.
let card_layout : Array[(String, Double, Double)] = [
  ("#card0", 0.0, 40.0),
  ("#card1", 0.0, 160.0),
  ("#card2", 0.0, 280.0),
  ("#card3", 0.0, 400.0),
  ("#card4", 0.0, 40.0),
  ("#card5", 0.0, 160.0),
  ("#card6", 0.0, 280.0),
  ("#card7", 0.0, 400.0),
]

///|
fn mount_failure(err : Error) -> String {
  match err {
    @stage.StageError::Context2dUnavailable => "2d context unavailable"
    _ => "HTML-in-Canvas unavailable"
  }
}

///|
fn wire(board : Board) -> Unit {
  let canvas = board.canvas
  canvas.set_onpointerdown((x, y, _button) => {
    // Empty background starts a pan; cards keep their own behaviour.
    if board.stage.hit_test({ x, y, }) is None {
      board.panning = true
      board.grab = { x, y, }
      board.camera_start = board.stage.camera()
    }
  })
  canvas.set_onpointermove((x, y) => {
    if !board.panning {
      return
    }
    let dx = x - board.grab.x
    let dy = y - board.grab.y
    board.stage.set_camera(
      @geom.Mat3::translate(dx, dy).mul(board.camera_start),
    )
  })
  canvas.set_onpointerup((_x, _y) => board.panning = false)
  canvas.set_onwheel((x, y, delta_y) => {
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
  })
}

///|
fn run_selftest(board : Board) -> Unit {
  let log = @driver.console_log
  @driver.set_timeout(300, () => {
    let id : @core.NodeId = { value: 0, }
    guard board.stage.dest_of(id) is Some(before) else {
      log("CAMERA FAIL: card0 was not drawn")
      log("SELFTEST DONE")
      return
    }
    let dpr = board.stage.viewport().dpr
    // Pan from the empty right edge.
    dispatch_pointer(board.canvas, "pointerdown", 600.0, 400.0)
    dispatch_pointer(board.canvas, "pointermove", 640.0, 425.0)
    dispatch_pointer(board.canvas, "pointerup", 640.0, 425.0)
    let after_pan = board.stage.dest_of(id).unwrap()
    let pan_dx = (after_pan.x - before.x) / dpr
    let pan_dy = (after_pan.y - before.y) / dpr
    let pan_ok = (pan_dx - 40.0).abs() <= 1.0 && (pan_dy - 25.0).abs() <= 1.0
    // Zoom 1.1x around the card's on-screen centre.
    let center : @geom.Vec2 = {
      x: (after_pan.x + after_pan.width / 2.0) / dpr,
      y: (after_pan.y + after_pan.height / 2.0) / dpr,
    }
    dispatch_wheel(board.canvas, center.x, center.y, -120.0)
    let after_zoom = board.stage.dest_of(id).unwrap()
    let ratio = after_zoom.width / after_pan.width
    let zoom_ok = (ratio - 1.1).abs() <= 0.02
    let hit_ok = board.stage.hit_test(center) is Some(hit) && hit == id
    let ok = pan_ok && zoom_ok && hit_ok
    log(
      "\{if ok { "CAMERA PASS" } else { "CAMERA FAIL" }}: pan=(\{pan_dx},\{pan_dy}) zoom_ratio=\{ratio} cursor_hit=\{hit_ok}",
    )
    log("SELFTEST DONE")
  })
}

///|
/// `?group=1`: move the named left column with one call and check that its
/// cards shift together while the right column does not.
fn run_group_selftest(board : Board) -> Unit {
  let log = @driver.console_log
  @driver.set_timeout(300, () => {
    let c0 : @core.NodeId = { value: 0, }
    let c2 : @core.NodeId = { value: 2, }
    let c4 = board.right_card
    guard board.stage.dest_of(c0) is Some(b0) else {
      log("GROUP FAIL: card0 was not drawn")
      log("SELFTEST DONE")
      return
    }
    let before2 = board.stage.dest_of(c2).unwrap()
    let before4 = board.stage.dest_of(c4).unwrap()
    let moved = board.stage.set_group_transform(
      board.col0,
      @geom.Mat3::translate(80.0, 0.0),
    )
    let a0 = board.stage.dest_of(c0).unwrap()
    let a2 = board.stage.dest_of(c2).unwrap()
    let a4 = board.stage.dest_of(c4).unwrap()
    let dpr = board.stage.viewport().dpr
    let dx0 = (a0.x - b0.x) / dpr
    let dx2 = (a2.x - before2.x) / dpr
    let dx4 = (a4.x - before4.x) / dpr
    let ok = moved &&
      (dx0 - 40.0).abs() <= 0.5 &&
      (dx2 - 40.0).abs() <= 0.5 &&
      dx4.abs() <= 0.5
    log(
      "\{if ok { "GROUP PASS" } else { "GROUP FAIL" }}: moved=\{moved} dx0=\{dx0} dx2=\{dx2} right_column_dx=\{dx4}",
    )
    log("SELFTEST DONE")
  })
}

///|
/// `?clip=1`: the left column is clipped to scene-space (0,0,160,200).
/// Checks that the clipped part is neither painted nor hit-testable.
fn run_clip_selftest(board : Board) -> Unit {
  let log = @driver.console_log
  @driver.set_timeout(300, () => {
    let id : @core.NodeId = { value: 0, }
    let inside = board.stage.hit_test({ x: 150.0, y: 50.0, }) is Some(hit) &&
      hit == id
    let outside = board.stage.hit_test({ x: 220.0, y: 50.0, }) is Some(hit) &&
      hit == id
    let dpr = board.stage.viewport().dpr
    let alpha_in = @driver.canvas_alpha_at(
      board.canvas,
      100.0 * dpr,
      50.0 * dpr,
    )
    let alpha_out = @driver.canvas_alpha_at(
      board.canvas,
      200.0 * dpr,
      50.0 * dpr,
    )
    // Native hit testing (and a11y geometry) must follow canvasClip too.
    let native_inside = board.canvas.element_id_at(100.0, 75.0) == "i0"
    let native_outside = board.canvas.element_id_at(200.0, 75.0) != "i0"
    let ok = inside &&
      !outside &&
      alpha_in > 0 &&
      alpha_out == 0 &&
      native_inside &&
      native_outside
    log(
      "\{if ok { "CLIP PASS" } else { "CLIP FAIL" }}: hit_inside=\{inside} hit_outside=\{outside} alpha_inside=\{alpha_in} alpha_outside=\{alpha_out} native_inside=\{native_inside} native_outside=\{native_outside}",
    )
    log("SELFTEST DONE")
  })
}

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("camera: missing #stage")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("camera: #stage is not a canvas")
    return
  }
  let clip_mode = @driver.js_int_param("clip") == 1
  let stage = @stage.Stage::mount(canvas) catch {
    err => {
      @driver.console_log("camera: \{mount_failure(err)}")
      return
    }
  }
  @driver.console_log("camera: HTML-in-Canvas detected")

  let builder = @core.SceneBuilder::new()
  let columns : Array[@core.SceneNode] = []
  let mut col0_id : @core.NodeId = { value: -1, }
  let mut right_card : @core.NodeId = { value: -1, }
  let mut col = 0
  while col < 2 {
    let children : Array[@core.SceneNode] = []
    let start = col * 4
    let stop = start + 4
    for i in start..<stop {
      let def = card_layout[i]
      guard doc.query_selector(def.0) is Some(el) else { continue }
      let box = el.measure_box()
      let node = builder.html(
        @core.HtmlProps::make(
          size={ width: box[0], height: box[1], },
          transform=@geom.Mat3::translate(def.1, def.2),
        ),
      )
      guard node.id() is Some(id) else { continue }
      stage.bind(id~, element=el)
      if col == 1 && i == 4 {
        right_card = id
      }
      children.push(node)
    }
    let x = if col == 0 { 40.0 } else { 300.0 }
    let group = builder.group_named(@geom.Mat3::translate(x, 0.0), children)
    if col == 0 {
      guard group.id() is Some(gid) else { continue }
      col0_id = gid
    }
    columns.push(group)
    col += 1
  }
  let root_children : Array[@core.SceneNode] = []
  if clip_mode {
    // ?clip=1: wrap the left column in a 160x200 clip in scene space, so
    // the right part of its cards is neither painted nor hit-testable.
    root_children.push(
      @core.SceneBuilder::clip(
        @geom.Mat3::identity(),
        @geom.Rect::new(x=0.0, y=0.0, width=160.0, height=200.0),
        [columns[0]],
      ),
    )
    let mut i = 1
    while i < columns.length() {
      root_children.push(columns[i])
      i += 1
    }
  } else {
    for column in columns {
      root_children.push(column)
    }
  }
  stage.set_scene(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), root_children),
  )

  let board : Board = {
    stage,
    canvas,
    col0: col0_id,
    right_card,
    zoom: 1.0,
    panning: false,
    grab: { x: 0.0, y: 0.0, },
    camera_start: @geom.Mat3::identity(),
  }
  wire(board)
  @driver.console_log("camera: READY")
  if @driver.js_int_param("selftest") == 1 {
    run_selftest(board)
  } else if @driver.js_int_param("group") == 1 {
    run_group_selftest(board)
  } else if clip_mode {
    run_clip_selftest(board)
  }
}
