///|
/// W1 hello demo: a real `<form>` living inside `<canvas content="drawable">`
/// is scheduled by the MoonBit scene graph and drawn into the canvas with
/// `drawElementImage`. The form stays fully interactive: typing, focus and
/// find-in-page all work because the browser keeps owning the DOM.
///
/// Flow per the HTML-in-Canvas spec:
/// 1. `ResizeObserver(device-pixel-content-box)` sizes the canvas grid to
///    device pixels and records the CSS size + device scale factor.
/// 2. `Scene::plan_paint` turns the scene + viewport into a `PaintPlan`
///    (pure MoonBit, property-tested).
/// 3. `paint` events (and resize callbacks) execute the plan: ctx.reset()
///    then one `drawElementImage` per DrawElement op. The browser auto-syncs
///    element geometry, so hit testing and a11y stay correct.

///|
/// Mutable demo runtime shared by event callbacks. `scene` gains mutation
/// (Stage::set_scene) in W2; today a repaint replans the same immutable
/// scene, which already demonstrates the pure-scheduler seam.
priv struct DemoState {
  ctx : @driver.CanvasRenderingContext2D
  elements : Map[Int32, @driver.Element]
  scene : @core.Scene
  mut viewport : @core.Viewport
}

///|
/// Executes the current `PaintPlan` against the real canvas. Drawing only —
/// never DOM mutations (those apply on the next rendering update).
fn DemoState::repaint(self : Self) -> Unit {
  let plan = self.scene.plan_paint(self.viewport)
  self.ctx.reset()
  for op in plan.ops {
    match op {
      @core.DrawElement(id~, dest~, ..) => {
        guard self.elements.get(id.value) is Some(el) else { continue }
        self.ctx.draw_element_image_sized(
          el,
          dest.x,
          dest.y,
          dest.width,
          dest.height,
        )
      }
      _ => ()
    }
  }
}

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("moon-stage hello: missing #stage canvas")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("moon-stage hello: #stage is not a canvas")
    return
  }
  guard doc.query_selector("#stage form") is Some(form) else {
    @driver.console_log("moon-stage hello: missing drawable form inside #stage")
    return
  }
  guard canvas.get_context_2d() is Some(ctx) else {
    @driver.console_log("moon-stage hello: 2d context unavailable")
    return
  }
  if !@driver.supports_html_in_canvas(canvas) {
    @driver.console_log(
      "moon-stage hello: HTML-in-Canvas unavailable. Enable chrome://flags/#canvas-draw-element (or an origin-trial token) and reload.",
    )
    return
  }
  @driver.console_log("moon-stage hello: HTML-in-Canvas detected, scheduling")

  let form_box = form.measure_box()
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: form_box[0], height: form_box[1], }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::translate(100.0, 40.0), [card]),
  )
  let elements : Map[Int32, @driver.Element] = { 0: form }
  let state : DemoState = {
    ctx,
    elements,
    scene,
    viewport: { size: { width: 480.0, height: 280.0, }, dpr: 1.0, },
  }

  canvas.set_onpaint(() => state.repaint())

  let _ = @driver.observe_device_pixels(canvas, (w_dev, h_dev) => {
    canvas.set_grid_size(w_dev.to_int(), h_dev.to_int())
    let css = canvas.as_element().measure_box()
    let dpr = if css[0] > 0.0 { w_dev / css[0] } else { 1.0 }
    state.viewport = { size: { width: css[0], height: css[1], }, dpr, }
    state.repaint()
  })

  canvas.request_paint()
}
