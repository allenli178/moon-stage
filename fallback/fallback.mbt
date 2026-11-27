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
  /// Band canvases created by the last plan, one per run of consecutive path
  /// ops. Reused across frames and trimmed when a frame needs fewer.
  priv mut bands : Array[@driver.HtmlCanvasElement]
  /// How many bands the current frame used, so leftovers can be hidden.
  priv mut bands_used : Int32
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
    bands: [],
    bands_used: 0,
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
  self.drop_bands()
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
  // Paths paint on band canvases interleaved with the cards, so a run of
  // consecutive path ops becomes one canvas whose z-index sits between the
  // cards around it. The alternative — one canvas per path — would multiply
  // compositor layers on a dense graph.
  let pending : Array[@core.ScenePath] = []
  let pending_clips : Array[Array[(@geom.Mat3, @geom.Rect)]] = []
  let pending_alphas : Array[Double] = []
  self.bands_used = 0
  for op in plan.ops {
    match op {
      @core.DrawElement(id~, dest~, src=_, preserve_geometry=_) => {
        order = self.flush_band(pending, pending_clips, pending_alphas, order)
        guard self.elements.get(id.value) is Some(el) else { continue }
        guard self.natural.get(id.value) is Some(nat) else { continue }
        el.set_style("transform", @run.translate_scale_transform(dest, nat))
        el.set_style("zIndex", order.to_string())
        el.set_style("visibility", "visible")
        el.set_style(
          "opacity",
          opacity_product(opacity_stack, opacity_depth).to_string(),
        )
        let m_elem = @run.element_matrix(dest, nat)
        self.apply_clip(el, id.value, clip_stack, clip_depth, m_elem)
        dests[id.value] = dest
        order += 1
      }
      @core.DrawElementTransformed(id~, m~, size~, preserve_geometry=_) => {
        order = self.flush_band(pending, pending_clips, pending_alphas, order)
        guard self.elements.get(id.value) is Some(el) else { continue }
        guard self.natural.get(id.value) is Some(nat) else { continue }
        // CSS matrix() uses the same a,b,c,d,e,f layout; the trailing scale
        // maps the element's natural box onto the scene size first.
        el.set_style("transform", @run.matrix_transform(m, size, nat))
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
      @core.StrokePath(m~, path~, style~) => {
        pending.push(@core.ScenePath::stroke(path~, style~, m~, z=0.0))
        pending_clips.push(clip_snapshot(clip_stack, clip_depth))
        pending_alphas.push(opacity_product(opacity_stack, opacity_depth))
      }
      @core.FillPath(m~, path~, style~) => {
        pending.push(@core.ScenePath::fill(path~, style~, m~, z=0.0))
        pending_clips.push(clip_snapshot(clip_stack, clip_depth))
        pending_alphas.push(opacity_product(opacity_stack, opacity_depth))
      }
    }
  }
  let _ = self.flush_band(pending, pending_clips, pending_alphas, order)
  self.hide_unused_bands()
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
/// Snapshot of the active clip stack (depth entries) for one path op.
fn clip_snapshot(
  stack : Map[Int32, (@geom.Mat3, @geom.Rect)],
  depth : Int32,
) -> Array[(@geom.Mat3, @geom.Rect)] {
  @run.snapshot(stack, depth)
}

///|
/// Returns the band canvas at `index`, creating and appending one when the
/// cached list is still short. Bands are ordinary (non-`drawable`) canvases
/// absolutely positioned over the overlay, so they composite with the cards
/// purely through `z-index`.
fn OverlayStage::band_at(
  self : Self,
  index : Int32,
) -> @driver.HtmlCanvasElement? {
  if index < self.bands.length() {
    return Some(self.bands[index])
  }
  guard @driver.document().create_element("canvas") is Some(el) else {
    return None
  }
  guard el.as_html_canvas() is Some(canvas) else { return None }
  el.set_attribute("data-ms-band", index.to_string())
  el.set_style("position", "absolute")
  el.set_style("left", "0px")
  el.set_style("top", "0px")
  el.set_style("width", "100%")
  el.set_style("height", "100%")
  el.set_style("pointer-events", "none")
  self.overlay.append_child(el)
  self.bands.push(canvas)
  Some(canvas)
}

///|
/// Detaches every band canvas from the overlay (unmount).
fn OverlayStage::drop_bands(self : Self) -> Unit {
  for band in self.bands {
    band.as_element().remove_from_parent()
  }
  self.bands = []
  self.bands_used = 0
}

///|
/// Hides bands the current frame did not need, so a shorter path list cannot
/// leave stale pixels above the cards. Called once per repaint.
fn OverlayStage::hide_unused_bands(self : Self) -> Unit {
  let mut i = 0
  for band in self.bands {
    if i >= self.bands_used {
      band.as_element().set_style("visibility", "hidden")
    }
    i += 1
  }
}

///|
/// Renders the collected path run into one band canvas and places it at
/// `order`, returning the next free z-index. Does nothing (and returns `order`
/// unchanged) when no path ops were collected, so card-only frames behave
/// exactly as before.
///
/// Band canvases are cached on the stage and reused across frames; a frame
/// that needs fewer bands than the previous one detaches the leftovers so
/// stale pixels cannot linger on top of the cards.
fn OverlayStage::flush_band(
  self : Self,
  paths : Array[@core.ScenePath],
  clips : Array[Array[(@geom.Mat3, @geom.Rect)]],
  alphas : Array[Double],
  order : Int32,
) -> Int32 {
  if paths.length() == 0 {
    return order
  }
  guard self.band_at(self.bands_used) is Some(band) else { return order }
  self.bands_used += 1
  guard band.get_context_2d() is Some(ctx) else { return order }
  let size = self.viewport.size
  band.set_grid_size(size.width.to_int(), size.height.to_int())
  ctx.reset()
  for i, sp in paths {
    let clip_list = clips[i]
    let alpha = alphas[i]
    if clip_list.length() > 0 {
      ctx.save()
      apply_clip_stack(ctx, clip_list, 1.0)
    }
    if (alpha - 1.0).abs() > 1.0e-9 {
      if clip_list.length() == 0 {
        ctx.save()
      }
      ctx.multiply_global_alpha(alpha)
    }
    match sp.style {
      @core.Stroke(style) =>
        @stage.stroke_path_op(ctx, sp.m, sp.path, style, 1.0)
      @core.Fill(style) => @stage.fill_path_op(ctx, sp.m, sp.path, style, 1.0)
    }
    if clip_list.length() > 0 || (alpha - 1.0).abs() > 1.0e-9 {
      ctx.restore()
    }
  }
  band.as_element().set_style("zIndex", order.to_string())
  band.as_element().set_style("visibility", "visible")
  // The caller reuses these arrays for the next run; leaving them populated
  // would repaint every earlier path into every later band.
  paths.clear()
  clips.clear()
  alphas.clear()
  order + 1
}

///|
/// Applies nested clip rectangles to the context, in CSS pixels (overlay dpr
/// is 1). Each clip is expressed in local space and mapped through its matrix.
fn apply_clip_stack(
  ctx : @driver.CanvasRenderingContext2D,
  clips : Array[(@geom.Mat3, @geom.Rect)],
  dpr : Double,
) -> Unit {
  for clip in clips {
    let (m, rect) = clip
    ctx.set_transform(
      m.a * dpr,
      m.b * dpr,
      m.c * dpr,
      m.d * dpr,
      m.e * dpr,
      m.f * dpr,
    )
    ctx.begin_path()
    ctx.rect(rect.x, rect.y, rect.width, rect.height)
    ctx.clip()
    ctx.set_transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
  }
}

///|
/// Product of the active opacity stack (1.0 when empty).
fn opacity_product(stack : Map[Int32, Double], depth : Int32) -> Double {
  @run.opacity_product(stack, depth)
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
  @run.clip_path_for(clips, m_elem)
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
/// Stroke paths within `tolerance` screen CSS pixels of `css`, front-most
/// first. Same pure query as `Stage::hit_paths`; the overlay backend has no
/// canvas geometry involved, so paths behave identically on both backends.
pub fn OverlayStage::hit_paths(
  self : Self,
  css : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[@core.PathHit] {
  self.scene.hit_paths(css, tolerance~)
}

///|
/// Strokes group paths within `tolerance` screen CSS pixels of `css`, honoring
/// the owner's inherited transform, clipping, and visibility.
pub fn OverlayStage::hit_group_paths(
  self : Self,
  id : @core.NodeId,
  css : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[@core.PathHit] {
  self.scene.hit_group_paths(id, css, tolerance~)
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

///|
/// Replaces the scene's root-level paths and repaints the overlay. Paths paint
/// on band canvases interleaved with the cards by paint order.
pub fn OverlayStage::set_paths(
  self : Self,
  paths : Array[@core.ScenePath],
) -> Unit {
  self.scene.set_paths(paths)
  self.repaint()
}

///|
/// Replaces a named group's paths and repaints. Returns false without mutation
/// for unknown ids, element ids, and structural groups without ids.
pub fn OverlayStage::set_group_paths(
  self : Self,
  id : @core.NodeId,
  paths : Array[@core.ScenePath],
) -> Bool {
  if self.scene.set_group_paths(id, paths) {
    self.repaint()
    true
  } else {
    false
  }
}

///|
/// Enables or disables viewport culling for the overlay runner.
pub fn OverlayStage::set_cull(self : Self, margin : Double?) -> Unit {
  self.scene.set_cull(margin)
  self.repaint()
}

///|
/// The overlay container element (the host that positional CSS is applied to).
pub fn OverlayStage::host(self : Self) -> @driver.Element {
  self.overlay
}
