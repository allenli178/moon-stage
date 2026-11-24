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
  /// Rotated/skewed nodes from the last plan (CSS space), for quad hit tests.
  priv mut transforms : Map[Int32, (@geom.Mat3, @geom.Size)]
  /// Inherited clip stack per element (CSS space), for hit testing.
  priv mut clips : Map[Int32, Array[(@geom.Mat3, @geom.Rect)]]
  priv mut hit_stack : Array[@core.NodeId]
  priv mut overlay_rect : @geom.Rect?
  /// Shared border-box observer, mirroring the canvas stage.
  priv mut sizes_ro : @driver.ElementSizeObserver?
  priv mut size_repaint_pending : Bool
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
  let stage : OverlayStage = {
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
    transforms: Map([]),
    clips: Map([]),
    hit_stack: [],
    overlay_rect: None,
    sizes_ro: None,
    size_repaint_pending: false,
  }
  let ro = @driver.observe_element_sizes((id_value, w, h) => {
    stage.on_element_size(id_value, w, h)
  })
  stage.sizes_ro = Some(ro)
  stage
}

///|
/// Stops the element observer; call when the fallback stage is dropped.
pub fn OverlayStage::unmount(self : Self) -> Unit {
  match self.sizes_ro {
    Some(ro) => ro.disconnect()
    None => ()
  }
}

///|
/// Element reflow: the overlay's scale factor is dest/natural, so both the
/// scene size and the natural size must move together.
fn OverlayStage::on_element_size(
  self : Self,
  id_value : Int32,
  w : Double,
  h : Double,
) -> Unit {
  let id : @core.NodeId = { value: id_value, }
  guard self.scene.props(id) is Some(props) else { return }
  if (props.size.width - w).abs() <= 0.5 && (props.size.height - h).abs() <= 0.5 {
    return
  }
  let resized : @core.HtmlProps = {
    size: { width: w, height: h, },
    transform: props.transform,
    z: props.z,
    clip: props.clip,
    preserve_hit_order: props.preserve_hit_order,
  }
  if self.scene.replace_props(id, resized) {
    self.natural[id_value] = { width: w, height: h, }
    if !self.size_repaint_pending {
      self.size_repaint_pending = true
      @driver.set_timeout(0, () => {
        self.size_repaint_pending = false
        self.repaint()
      })
    }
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
  element.set_attribute("data-ms-node", id.value.to_string())
  match self.sizes_ro {
    Some(ro) => ro.observe(element)
    None => ()
  }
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
  let transforms : Map[Int32, (@geom.Mat3, @geom.Size)] = Map([])
  self.clips = Map([])
  // Hidden groups are implemented by visibility on the real DOM nodes; start
  // every bound element hidden and reveal the ones this plan draws.
  for _id, el in self.elements {
    el.set_style("visibility", "hidden")
  }
  let clip_stack : Map[Int32, (@geom.Mat3, @geom.Rect)] = Map([])
  let mut clip_depth = 0
  let opacity_stack : Map[Int32, Double] = Map([])
  let mut opacity_depth = 0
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
        el.set_style("visibility", "visible")
        el.set_style(
          "opacity",
          opacity_product(opacity_stack, opacity_depth).to_string(),
        )
        let m_elem = @geom.Mat3::translate(dest.x, dest.y).mul(
          @geom.Mat3::scale(sx, sy),
        )
        self.apply_clip(el, id.value, clip_stack, clip_depth, m_elem)
        dests[id.value] = dest
        order += 1
      }
      @core.DrawElementTransformed(id~, m~, size~, preserve_geometry=_) => {
        guard self.elements.get(id.value) is Some(el) else { continue }
        guard self.natural.get(id.value) is Some(nat) else { continue }
        let sx = if nat.width > 0.0 { size.width / nat.width } else { 1.0 }
        let sy = if nat.height > 0.0 { size.height / nat.height } else { 1.0 }
        // CSS matrix() uses the same a,b,c,d,e,f layout; the trailing scale
        // maps the element's natural box onto the scene size first.
        el.set_style(
          "transform",
          "matrix(\{m.a}, \{m.b}, \{m.c}, \{m.d}, \{m.e}, \{m.f}) scale(\{sx}, \{sy})",
        )
        el.set_style("zIndex", order.to_string())
        el.set_style("visibility", "visible")
        el.set_style(
          "opacity",
          opacity_product(opacity_stack, opacity_depth).to_string(),
        )
        dests[id.value] = @geom.Rect::border_box(
          origin={ x: 0.0, y: 0.0, },
          size~,
        ).transform_aabb(m)
        transforms[id.value] = (m, size)
        self.apply_clip(el, id.value, clip_stack, clip_depth, m)
        order += 1
      }
      @core.PushClip(m~, rect~) => {
        clip_depth += 1
        clip_stack[clip_depth] = (m, rect)
      }
      @core.PopClip => if clip_depth > 0 { clip_depth -= 1 }
      @core.PushOpacity(alpha~) => {
        opacity_depth += 1
        opacity_stack[opacity_depth] = alpha
      }
      @core.PopOpacity => if opacity_depth > 0 { opacity_depth -= 1 }
      @core.UpdateGeometry(..) => ()
      @core.ClearGeometry(..) => ()
    }
  }
  self.dests = dests
  self.transforms = transforms
  // Overlay z-index follows paint order, and `preserve_hit_order` is a canvas
  // hint with no effect here: hit-test in what is visually on top.
  self.hit_stack = plan.draw_order().rev()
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
/// Product of the active opacity stack (1.0 when empty).
fn opacity_product(stack : Map[Int32, Double], depth : Int32) -> Double {
  let mut alpha = 1.0
  let mut i = 1
  while i <= depth {
    match stack.get(i) {
      Some(value) => alpha = alpha * value
      None => ()
    }
    i += 1
  }
  alpha
}

///|
/// Applies the inherited clip (if any) to one overlay card as a CSS
/// `clip-path` polygon expressed in the card's local space. Nested clips are
/// intersected; a fully clipped card collapses to a degenerate polygon.
fn OverlayStage::apply_clip(
  self : OverlayStage,
  el : @driver.Element,
  id_value : Int32,
  clip_stack : Map[Int32, (@geom.Mat3, @geom.Rect)],
  depth : Int32,
  m_elem : @geom.Mat3,
) -> Unit {
  if depth == 0 {
    el.set_style("clip-path", "none")
    return
  }
  let list : Array[(@geom.Mat3, @geom.Rect)] = []
  let mut i = 1
  while i <= depth {
    match clip_stack.get(i) {
      Some(clip) => list.push(clip)
      None => ()
    }
    i += 1
  }
  self.clips[id_value] = list
  el.set_style("clip-path", clip_path_for(list, m_elem))
}

///|
fn clip_path_for(
  clips : Array[(@geom.Mat3, @geom.Rect)],
  m_elem : @geom.Mat3,
) -> String {
  let poly = @geom.clip_polygon_in_space(clips, m_elem)
  if poly.length() < 3 {
    return "polygon(0px 0px, 0px 0px, 0px 0px)"
  }
  let mut out = "polygon("
  let mut i = 0
  for p in poly {
    if i > 0 {
      out += ", "
    }
    out += "\{p.x}px \{p.y}px"
    i += 1
  }
  out + ")"
}

///|
/// Whether `css` survives every inherited clip for this element.
fn OverlayStage::clips_allow(
  self : Self,
  id_value : Int32,
  css : @geom.Vec2,
) -> Bool {
  match self.clips.get(id_value) {
    None => true
    Some(list) => {
      for clip in list {
        let (m, rect) = clip
        match m.inverse() {
          Some(inv) => if !rect.contains_point(inv.apply(css)) { return false }
          None => return false
        }
      }
      true
    }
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
/// Batched counterpart of `set_props`: one repaint for the whole group.
pub fn OverlayStage::set_props_many(
  self : Self,
  updates : Array[(@core.NodeId, @core.HtmlProps)],
) -> Int32 {
  let applied = self.scene.replace_props_many(updates)
  if applied > 0 {
    self.repaint()
  }
  applied
}

///|
/// Shows/hides a named group subtree on the overlay backend.
pub fn OverlayStage::set_group_visible(
  self : Self,
  id : @core.NodeId,
  visible : Bool,
) -> Bool {
  if self.scene.set_group_visible(id, visible) {
    self.repaint()
    true
  } else {
    false
  }
}

///|
/// Sets a named group's opacity on the overlay backend (per-element CSS).
pub fn OverlayStage::set_group_opacity(
  self : Self,
  id : @core.NodeId,
  alpha : Double,
) -> Bool {
  if self.scene.set_group_opacity(id, alpha) {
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
    if !self.clips_allow(id.value, css) {
      continue
    }
    match self.transforms.get(id.value) {
      Some((m, size)) =>
        match m.inverse() {
          Some(inv) => {
            let local_pt = inv.apply(css)
            if local_pt.x >= 0.0 &&
              local_pt.x <= size.width &&
              local_pt.y >= 0.0 &&
              local_pt.y <= size.height {
              return Some(id)
            }
          }
          None => ()
        }
      None =>
        match self.dests.get(id.value) {
          Some(dest) => if dest.contains_point(css) { return Some(id) }
          None => ()
        }
    }
  }
  None
}

///|
/// Sets the camera and repaints the overlay (no paint event exists here).
pub fn OverlayStage::set_camera(self : Self, m : @geom.Mat3) -> Unit {
  self.scene.set_camera(m)
  self.repaint()
}

///|
pub fn OverlayStage::camera(self : Self) -> @geom.Mat3 {
  self.scene.camera()
}

///|
/// Moves an id-bearing group in one call, mirroring the canvas stage.
pub fn OverlayStage::set_group_transform(
  self : Self,
  id : @core.NodeId,
  m : @geom.Mat3,
) -> Bool {
  if self.scene.replace_group(id, m) {
    self.repaint()
    true
  } else {
    false
  }
}

///|
/// Current viewport (CSS size; overlay dpr is always 1).
pub fn OverlayStage::viewport(self : Self) -> @core.Viewport {
  self.viewport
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
