///|
/// Fallback runner for browsers without the HTML-in-Canvas API: the SAME
/// `PaintPlan` produced by the same pure scheduler is executed against a
/// DOM overlay — cards become absolutely-positioned elements moved by CSS
/// transforms instead of `drawElementImage` snapshots.
///
/// This is what makes the core scheduler provably renderer-agnostic: one
/// plan, two backends, differential-testable.

///|
/// DOM overlay scene runtime. Mirror of `@stage.Stage` for the overlay
/// backend; the canvas stays as a decorative background surface drawn with
/// plain 2D calls.
pub struct OverlayStage {
  priv canvas : @driver.HtmlCanvasElement
  priv ctx : @driver.CanvasRenderingContext2D
  priv overlay : @driver.Element
  priv elements : Map[Int32, @driver.Element]
  /// Natural CSS sizes at bind time — dest-scale denominator.
  priv natural : Map[Int32, @geom.Size]
  priv mut scene : @core.Scene
  /// dpr is fixed at 1: overlay coordinates are CSS pixels by definition.
  priv mut viewport : @core.Viewport
  priv mut dests : Map[Int32, @geom.Rect]
  priv mut hit_stack : Array[@core.NodeId]
  priv mut overlay_rect : @geom.Rect?
}

///|
/// Mounts an overlay stage. `overlay` must be a positioned element already
/// stacked over `canvas` (the page owns the stacking, e.g. a wrapper div).
/// The 2D context is optional-ish but required here for background chrome;
/// a canvas that cannot provide one still works if callers avoid chrome.
pub fn OverlayStage::mount(
  canvas~ : @driver.HtmlCanvasElement,
  overlay~ : @driver.Element,
) -> OverlayStage raise {
  guard canvas.get_context_2d() is Some(ctx) else {
    raise @stage.StageError::Context2dUnavailable
  }
  let box = canvas.as_element().measure_box()
  let elements : Map[Int32, @driver.Element] = Map([])
  let natural : Map[Int32, @geom.Size] = Map([])
  let dests : Map[Int32, @geom.Rect] = Map([])
  {
    canvas,
    ctx,
    overlay,
    elements,
    natural,
    scene: @core.Scene::new(
      root=@core.SceneBuilder::group(@geom.Mat3::identity(), []),
    ),
    viewport: { size: { width: box[0], height: box[1], }, dpr: 1.0, },
    dests,
    hit_stack: [],
    overlay_rect: None,
  }
}

///|
/// Registers a card: moves it into the overlay with absolute positioning
/// and resets transforms that the plan will own from now on.
pub fn OverlayStage::bind(
  self : Self,
  id~ : @core.NodeId,
  element~ : @driver.Element,
) -> Unit {
  self.overlay.append_child(element)
  element.set_style("position", "absolute")
  element.set_style("left", "0px")
  element.set_style("top", "0px")
  element.set_style("margin", "0")
  element.set_style("transform-origin", "0 0")
  let box = element.measure_box()
  self.elements[id.value] = element
  self.natural[id.value] = { width: box[0], height: box[1], }
}

///|
/// Track the canvas CSS box (overlay coordinates follow it).
pub fn OverlayStage::sync_viewport(self : Self) -> Unit {
  let css = self.canvas.as_element().measure_box()
  self.viewport = { size: { width: css[0], height: css[1], }, dpr: 1.0, }
  self.repaint()
}

///|
/// Executes the plan against the overlay: translate + scale per element,
/// paint order as z-index. `UpdateGeometry`/`ClearGeometry` are no-ops —
/// hit testing is the local model only.
fn OverlayStage::repaint(self : Self) -> Unit {
  let plan = self.scene.plan_paint(self.viewport)
  let dests : Map[Int32, @geom.Rect] = Map([])
  let mut order = 0
  for op in plan.ops {
    match op {
      @core.DrawElement(id~, dest~, src=_, preserve_geometry=_) => {
        guard self.elements.get(id.value) is Some(el) else { continue }
        guard self.natural.get(id.value) is Some(nat) else { continue }
        let sx = if nat.width > 0.0 { dest.width / nat.width } else { 1.0 }
        let sy = if nat.height > 0.0 { dest.height / nat.height } else { 1.0 }
        el.set_style(
          "transform",
          "translate(\{dest.x}px, \{dest.y}px) scale(\{sx}, \{sy})",
        )
        el.set_style("zIndex", order.to_string())
        dests[id.value] = dest
        order += 1
      }
      @core.UpdateGeometry(..) => ()
      @core.ClearGeometry(..) => ()
    }
  }
  self.dests = dests
  self.hit_stack = plan.hit_stack
  match self.overlay_rect {
    Some(r) => {
      self.ctx.set_stroke_style("#4a90d9")
      self.ctx.set_fill_style("rgba(74, 144, 217, 0.12)")
      self.ctx.set_line_width(1.0)
      self.ctx.fill_rect(r.x, r.y, r.width, r.height)
      self.ctx.stroke_rect(r.x, r.y, r.width, r.height)
    }
    None => ()
  }
}

///|
/// Replaces the scene tree; repaints synchronously (no browser paint event
/// exists in the fallback backend).
pub fn OverlayStage::set_scene(self : Self, root~ : @core.SceneNode) -> Unit {
  self.scene = @core.Scene::new(root~)
  self.repaint()
}

///|
/// Replaces one node's props and repaints. Returns false when `id` is
/// missing.
pub fn OverlayStage::set_props(
  self : Self,
  id~ : @core.NodeId,
  props~ : @core.HtmlProps,
) -> Bool {
  if self.scene.replace_props(id, props) {
    self.repaint()
    true
  } else {
    false
  }
}

///|
pub fn OverlayStage::props(self : Self, id : @core.NodeId) -> @core.HtmlProps? {
  self.scene.props(id)
}

///|
/// Front-most element at a CSS-pixel point (local model; dpr is 1).
pub fn OverlayStage::hit_test(self : Self, css : @geom.Vec2) -> @core.NodeId? {
  for id in self.hit_stack {
    guard self.dests.get(id.value) is Some(dest) else { continue }
    if css.x >= dest.x &&
      css.x <= dest.x + dest.width &&
      css.y >= dest.y &&
      css.y <= dest.y + dest.height {
      return Some(id)
    }
  }
  None
}

///|
/// Device(=CSS)-pixel dest rect of `id` from the last executed plan.
pub fn OverlayStage::dest_of(self : Self, id : @core.NodeId) -> @geom.Rect? {
  self.dests.get(id.value)
}

///|
/// Sets runner chrome (rubber band) drawn on the background canvas.
pub fn OverlayStage::set_overlay_rect(self : Self, rect~ : @geom.Rect?) -> Unit {
  self.overlay_rect = rect
  self.repaint()
}

///|
/// Draws a full-canvas background (plain 2D, beneath the overlay cards).
pub fn OverlayStage::draw_background(self : Self, color~ : String) -> Unit {
  let size = self.viewport.size
  self.canvas.set_grid_size(size.width.to_int(), size.height.to_int())
  self.ctx.set_fill_style(color)
  self.ctx.fill_rect(0.0, 0.0, size.width, size.height)
}
