///|
/// W2 demo: three drawable cards scheduled by the MoonBit scene graph,
/// dragged with the pointer and scaled with the wheel. Hit testing,
/// transform composition and paint scheduling are pure MoonBit (`core` +
/// `geom`); the browser keeps owning the DOM (inputs stay live).
///
/// Interaction flow per the HTML-in-Canvas timing contract: pointer
/// handlers mutate the scene via `Stage::set_props` (repaint + forced
/// `requestPaint` — a transform change does not alter the element snapshot,
/// so the browser would not fire `paint` on its own); the paint callback
/// itself only executes draw ops.

///|
priv struct DragState {
  mut id : @core.NodeId?
  mut grab : @geom.Vec2
  mut origin : @geom.Mat3
}

///|
/// Human-readable mount failure, matched against the raised error.
fn mount_failure_message(err : Error) -> String {
  match err {
    @stage.StageError::Context2dUnavailable => "2d context unavailable"
    @stage.StageError::HtmlInCanvasUnavailable =>
      "HTML-in-Canvas unavailable — enable chrome://flags/#canvas-draw-element"
    _ => "mount failed"
  }
}

///|
/// Mounts the stage, collapsing any failure into a console message + None.
fn try_mount(canvas : @driver.HtmlCanvasElement) -> @stage.Stage? {
  fn mount_or_none() -> @stage.Stage? raise {
    Some(@stage.Stage::mount(canvas))
  }

  mount_or_none() catch {
    err => {
      @driver.console_log("moon-stage drag: \{mount_failure_message(err)}")
      None
    }
  }
}

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("moon-stage drag: missing #stage canvas")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("moon-stage drag: #stage is not a canvas")
    return
  }
  guard try_mount(canvas) is Some(stage) else { return }
  @driver.console_log("moon-stage drag: HTML-in-Canvas detected, scheduling")

  // Scene: three cards at fixed positions with explicit z order.
  let builder = @core.SceneBuilder::new()
  let nodes : Array[@core.SceneNode] = []
  let defs = [
    ("#card0", 40.0, 40.0, 0.0),
    ("#card1", 280.0, 120.0, 1.0),
    ("#card2", 120.0, 250.0, 2.0),
  ]
  for def in defs {
    guard doc.query_selector(def.0) is Some(el) else {
      @driver.console_log("moon-stage drag: missing \{def.0}")
      return
    }
    let box = el.measure_box()
    let node = builder.html(
      @core.HtmlProps::make(
        size={ width: box[0], height: box[1], },
        transform=@geom.Mat3::translate(def.1, def.2),
        z=def.3,
      ),
    )
    guard node.id() is Some(id) else {
      @driver.console_log("moon-stage drag: group node in card slot")
      return
    }
    stage.bind(id~, element=el)
    nodes.push(node)
  }
  stage.set_scene(root=@core.SceneBuilder::group(@geom.Mat3::identity(), nodes))

  // Pointer drag: hit test -> track -> move.
  let drag : DragState = {
    id: None,
    grab: { x: 0.0, y: 0.0, },
    origin: @geom.Mat3::identity(),
  }
  canvas.set_onpointerdown((x, y, _button) => {
    guard stage.hit_test({ x, y, }) is Some(id) else {
      @driver.console_log("pointerdown: no card at (\{x},\{y})")
      return
    }
    guard stage.props(id) is Some(props) else { return }
    drag.id = Some(id)
    drag.grab = { x, y, }
    drag.origin = props.transform
    @driver.console_log(
      "drag start id=\{id.value} grab=(\{x},\{y}) origin=(\{props.transform.e},\{props.transform.f})",
    )
  })
  canvas.set_onpointermove((x, y) => {
    guard drag.id is Some(id) else { return }
    guard stage.props(id) is Some(props) else { return }
    let o = drag.origin
    let moved = @geom.Mat3::{
      a: o.a,
      b: o.b,
      c: o.c,
      d: o.d,
      e: o.e + (x - drag.grab.x),
      f: o.f + (y - drag.grab.y),
    }
    let _ = stage.set_props(id~, props=props.with_transform(moved))
    @driver.console_log("drag id=\{id.value} to (\{moved.e},\{moved.f})")
  })
  canvas.set_onpointerup((_x, _y) => {
    drag.id = None
    @driver.console_log("drag end")
  })

  // Wheel over a card scales it around its border-box origin.
  canvas.set_onwheel((x, y, delta_y) => {
    guard stage.hit_test({ x, y, }) is Some(id) else { return }
    guard stage.props(id) is Some(props) else { return }
    let f = if delta_y < 0.0 { 1.1 } else { 1.0 / 1.1 }
    let scaled = props.transform.mul(@geom.Mat3::scale(f, f))
    if scaled.a < 0.3 || scaled.a > 4.0 {
      return
    }
    let _ = stage.set_props(id~, props=props.with_transform(scaled))
    @driver.console_log("scale id=\{id.value} a=\{scaled.a}")
  })
}
