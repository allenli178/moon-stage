///|
/// `Stage::mount` failures.
#derive(Debug)
pub(all) suberror StageError {
  /// The canvas already hosts another context type, or 2D is unavailable.
  Context2dUnavailable
  /// HTML-in-Canvas not enabled: needs an origin-trial token or
  /// chrome://flags/#canvas-draw-element.
  HtmlInCanvasUnavailable
}

///|
/// The scene runtime: owns the DOM binding (`NodeId` -> `Element`), the
/// current scene and viewport, and executes `PaintPlan`s on canvas paint
/// events and viewport resizes.
///
/// Timing contract (per the WICG explainer): DOM mutations made inside the
/// paint callback apply only on the NEXT rendering update, so this runner
/// never mutates the DOM there. Callers mutate the scene from input
/// handlers via `set_scene`/`set_props`, which repaint synchronously and
/// force `requestPaint` (the element snapshot itself is unchanged by a
/// move, so the browser would not fire `paint` on its own).
pub struct Stage {
  priv canvas : @driver.HtmlCanvasElement
  priv ctx : @driver.CanvasRenderingContext2D
  priv elements : Map[Int32, @driver.Element]
  priv mut scene : @core.Scene
  priv mut viewport : @core.Viewport
  /// Device-pixel dest rects of the last executed plan, keyed by NodeId
  /// value — the local hit-test model.
  priv mut dests : Map[Int32, @geom.Rect]
  /// Clip stack (CSS space) in effect for each drawn element, captured from
  /// the plan's PushClip/PopClip ops: inherited clips filter hit testing.
  priv mut clips : Map[Int32, Array[(@geom.Mat3, @geom.Rect)]]
  /// Full transform + local size of rotated/skewed nodes from the last plan
  /// (CSS space). Hit testing inverse-maps the point into element space, so a
  /// rotated card is hit as the quad that was actually painted.
  priv mut transforms : Map[Int32, (@geom.Mat3, @geom.Size)]
  /// Front-most first ids of the last executed plan.
  priv mut hit_stack : Array[@core.NodeId]
  /// Runner chrome drawn after elements each frame (rubber-band selection),
  /// in CSS pixels.
  priv mut overlay_rect : @geom.Rect?
  /// Canvas box observer (grid size + dpr); kept so `unmount` can disconnect.
  priv mut canvas_ro : @driver.ResizeObserverHandle?
  /// Shared border-box observer for bound elements; a reflow re-sizes the
  /// scene without the caller touching `props`.
  priv mut sizes_ro : @driver.ElementSizeObserver?
  /// Coalesces a burst of size callbacks into one repaint.
  priv mut size_repaint_pending : Bool
}

///|
/// Mounts a stage on a canvas element: checks the 2D context and the
/// HTML-in-Canvas API, installs the paint handler, and wires a
/// `device-pixel-content-box` resize observer that sizes the canvas grid
/// and tracks the device scale factor.
pub fn Stage::mount(canvas : @driver.HtmlCanvasElement) -> Stage raise {
  guard canvas.get_context_2d() is Some(ctx) else {
    raise StageError::Context2dUnavailable
  }
  if !@driver.supports_html_in_canvas(canvas) {
    raise StageError::HtmlInCanvasUnavailable
  }
  canvas.set_content_drawable()
  let box = canvas.as_element().measure_box()
  let elements : Map[Int32, @driver.Element] = Map([])
  let dests : Map[Int32, @geom.Rect] = Map([])
  let stage : Stage = {
    canvas,
    ctx,
    elements,
    scene: @core.Scene::new(
      root=@core.SceneBuilder::group(@geom.Mat3::identity(), []),
    ),
    // Initial dpr from the live window ratio: the device-pixel observer may
    // not have fired yet, and assuming 1 would draw every frame at half scale
    // on a high-DPI display until it does.
    viewport: {
      size: { width: box[0], height: box[1], },
      dpr: @driver.window_device_pixel_ratio(),
    },
    dests,
    clips: Map([]),
    transforms: Map([]),
    hit_stack: [],
    overlay_rect: None,
    canvas_ro: None,
    sizes_ro: None,
    size_repaint_pending: false,
  }
  canvas.set_onpaint(() => stage.repaint())
  let canvas_ro = @driver.observe_device_pixels(canvas, (w_dev, h_dev) => {
    canvas.set_grid_size(w_dev.to_int(), h_dev.to_int())
    stage.sync_viewport()
  })
  stage.canvas_ro = Some(canvas_ro)
  let sizes_ro = @driver.observe_element_sizes((id_value, w, h) => {
    stage.on_element_size(id_value, w, h)
  })
  stage.sizes_ro = Some(sizes_ro)
  stage
}

///|
/// Stops the observers and the paint handler. Call before dropping a stage
/// (route change, hot reload) so the canvas and its observer targets are not
/// retained by live callbacks.
pub fn Stage::unmount(self : Self) -> Unit {
  self.canvas.set_onpaint(() => ())
  match self.canvas_ro {
    Some(ro) => ro.disconnect()
    None => ()
  }
  match self.sizes_ro {
    Some(ro) => ro.disconnect()
    None => ()
  }
}

///|
/// A bound element's border box changed: write the new size into the scene
/// and coalesce repaints. Ignored for ids that are not in the current scene
/// (bind can happen before `set_scene`, and observers fire once on observe).
fn Stage::on_element_size(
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
    self.schedule_size_repaint()
  }
}

///|
/// One repaint per ResizeObserver burst (a window resize can reflow every
/// card at once; repainting per entry would be quadratic).
fn Stage::schedule_size_repaint(self : Self) -> Unit {
  if self.size_repaint_pending {
    return
  }
  self.size_repaint_pending = true
  @driver.set_timeout(0, () => {
    self.size_repaint_pending = false
    self.repaint()
    self.canvas.request_paint()
  })
}

///|
/// Re-reads the CSS box and device grid, updates the viewport (size + dpr)
/// and repaints. Invoked by the resize observer installed in `mount`.
fn Stage::sync_viewport(self : Self) -> Unit {
  let css = self.canvas.as_element().measure_box()
  let grid = self.canvas.get_grid_size()
  // `dpr` must come from the device-pixel box, but the grid is sized by this
  // very callback: before the first run it still holds the default 300x150 (or
  // the CSS size), which would pin dpr at 1 and shrink every draw on a
  // high-DPI display. Prefer the live window ratio whenever the two disagree,
  // because a canvas bitmap can only match it or lag behind it.
  let ratio = if css[0] > 0.0 { grid[0].to_double() / css[0] } else { 1.0 }
  let window_ratio = @driver.window_device_pixel_ratio()
  let dpr = if (ratio - window_ratio).abs() > 0.01 {
    window_ratio
  } else {
    ratio
  }
  self.viewport = { size: { width: css[0], height: css[1], }, dpr, }
  // The grid is sized by the observer callback with the browser's exact
  // device-pixel box. Writing it again from `css * dpr` would round
  // independently and can disagree with that box on fractional ratios, which
  // re-triggers the observer for no reason.
  self.repaint()
}

///|
/// Executes the current plan: optional explicit geometry updates, then one
/// scaled draw per element. Canvas drawing only — no DOM mutations.
fn Stage::repaint(self : Self) -> Unit {
  let plan = self.scene.plan_paint(self.viewport)
  self.ctx.reset()
  let dests : Map[Int32, @geom.Rect] = Map([])
  let transforms : Map[Int32, (@geom.Mat3, @geom.Size)] = Map([])
  let clips : Map[Int32, Array[(@geom.Mat3, @geom.Rect)]] = Map([])
  let elem_mats : Map[Int32, @geom.Mat3] = Map([])
  let clip_stack : Map[Int32, (@geom.Mat3, @geom.Rect)] = Map([])
  let mut clip_depth = 0
  let dpr = self.viewport.dpr
  for op in plan.ops {
    match op {
      @core.DrawElement(id~, dest~, src=_, preserve_geometry~) => {
        guard self.elements.get(id.value) is Some(el) else { continue }
        self.ctx.draw_element_image_sized_opts(
          el,
          dest.x,
          dest.y,
          dest.width,
          dest.height,
          preserve_geometry,
        )
        dests[id.value] = dest
        match self.scene.props(id) {
          Some(props) =>
            if props.size.width > 0.0 && props.size.height > 0.0 {
              elem_mats[id.value] = @geom.Mat3::translate(
                dest.x / dpr,
                dest.y / dpr,
              ).mul(
                @geom.Mat3::scale(
                  dest.width / (props.size.width * dpr),
                  dest.height / (props.size.height * dpr),
                ),
              )
            }
          None => ()
        }
        if clip_depth > 0 {
          clips[id.value] = clip_snapshot(clip_stack, clip_depth)
        }
      }
      @core.DrawElementTransformed(id~, m~, size~, preserve_geometry~) => {
        guard self.elements.get(id.value) is Some(el) else { continue }
        // Draw in element space under the scene matrix (scaled to the
        // canvas grid), then restore identity for the next op / chrome.
        self.ctx.set_transform(
          m.a * dpr,
          m.b * dpr,
          m.c * dpr,
          m.d * dpr,
          m.e * dpr,
          m.f * dpr,
        )
        self.ctx.draw_element_image_sized_opts(
          el,
          0.0,
          0.0,
          size.width,
          size.height,
          preserve_geometry,
        )
        self.ctx.set_transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
        dests[id.value] = @geom.Rect::border_box(
            origin={ x: 0.0, y: 0.0, },
            size~,
          )
          .transform_aabb(m)
          .scaled_by(dpr)
        transforms[id.value] = (m, size)
        elem_mats[id.value] = m
        if clip_depth > 0 {
          clips[id.value] = clip_snapshot(clip_stack, clip_depth)
        }
      }
      @core.PushClip(m~, rect~) => {
        self.ctx.save()
        self.ctx.set_transform(
          m.a * dpr,
          m.b * dpr,
          m.c * dpr,
          m.d * dpr,
          m.e * dpr,
          m.f * dpr,
        )
        self.ctx.begin_path()
        self.ctx.rect(rect.x, rect.y, rect.width, rect.height)
        self.ctx.clip()
        self.ctx.set_transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
        clip_depth += 1
        clip_stack[clip_depth] = (m, rect)
      }
      @core.PopClip => {
        self.ctx.restore()
        if clip_depth > 0 {
          clip_depth -= 1
        }
      }
      @core.PushOpacity(alpha~) => {
        self.ctx.save()
        self.ctx.multiply_global_alpha(alpha)
      }
      @core.PopOpacity => self.ctx.restore()
      @core.StrokePath(m~, path~, style~) =>
        stroke_path_op(self.ctx, m, path, style, dpr)
      @core.FillPath(m~, path~, style~) =>
        fill_path_op(self.ctx, m, path, style, dpr)
      @core.UpdateGeometry(id~, transform~, clip~, preserve_hit_order~) => {
        guard self.elements.get(id.value) is Some(el) else { continue }
        let m = match transform {
          Some(t) => t.to_fixed_array()
          None => FixedArray::make(0, 0.0)
        }
        let clip = match clip {
          Some(r) => r.to_fixed_array()
          None => FixedArray::make(0, 0.0)
        }
        self.canvas.update_element_geometry(el, m, clip, preserve_hit_order)
      }
      @core.ClearGeometry(id~) => {
        guard self.elements.get(id.value) is Some(el) else { continue }
        self.canvas.clear_element_geometry(el)
      }
    }
  }
  // Clipped elements need their canvasClip updated too: ctx.clip() only
  // affects pixels, while native hit testing/a11y read canvasTransform +
  // canvasClip. preserveHitTestOrder=true keeps the stack slot untouched.
  for id_value, clip_list in clips {
    guard self.elements.get(id_value) is Some(el) else { continue }
    guard elem_mats.get(id_value) is Some(m_elem) else { continue }
    let poly = @geom.clip_polygon_in_space(clip_list, m_elem)
    let bounds = match @geom.polygon_bounds(poly) {
      Some(r) => r
      None => @geom.Rect::new(x=0.0, y=0.0, width=0.0, height=0.0)
    }
    self.canvas.update_element_geometry(
      el,
      FixedArray::make(0, 0.0),
      bounds.to_fixed_array(),
      true,
    )
  }
  self.dests = dests
  self.transforms = transforms
  self.clips = clips
  self.hit_stack = plan.hit_stack
  match self.overlay_rect {
    Some(r) => {
      // Runner chrome: draw after elements so the rubber band reads on top.
      let d = self.viewport.dpr
      self.ctx.set_stroke_style("#4a90d9")
      self.ctx.set_fill_style("rgba(74, 144, 217, 0.12)")
      self.ctx.set_line_width(1.0)
      self.ctx.fill_rect(r.x * d, r.y * d, r.width * d, r.height * d)
      self.ctx.stroke_rect(r.x * d, r.y * d, r.width * d, r.height * d)
    }
    None => ()
  }
}

///|
/// Registers the DOM element backing `id`. The element must be a `drawable`
/// canvas descendant; drawing it before its first snapshot raises in the
/// browser, so bind before the first paint. Binds also tag the element with
/// `data-ms-node` and start observing its border box, so later reflow keeps
/// the scene size in sync.
pub fn Stage::bind(
  self : Self,
  id~ : @core.NodeId,
  element~ : @driver.Element,
) -> Unit {
  self.elements[id.value] = element
  // Tag + observe so layout changes (text wrap, responsive rules, inputs
  // that grow) keep `props.size` — and therefore the dest rect and hit box —
  // in sync without the caller rebuilding the scene.
  element.set_attribute("data-ms-node", id.value.to_string())
  match self.sizes_ro {
    Some(ro) => ro.observe(element)
    None => ()
  }
}

///|
/// Replaces the whole scene tree; marks everything dirty, repaints and
/// forces a paint event.
pub fn Stage::set_scene(self : Self, root~ : @core.SceneNode) -> Unit {
  self.scene = @core.Scene::new(root~)
  self.repaint()
  self.canvas.request_paint()
}

///|
/// Replaces one node's props (drag/scale hot path): marks the node dirty,
/// repaints and forces a paint event (a transform change does not alter the
/// element snapshot, so the browser would not fire `paint` by itself).
/// Returns false when `id` is not present in the scene.
pub fn Stage::set_props(
  self : Self,
  id~ : @core.NodeId,
  props~ : @core.HtmlProps,
) -> Bool {
  if self.scene.replace_props(id, props) {
    self.repaint()
    self.canvas.request_paint()
    true
  } else {
    false
  }
}

///|
/// Replaces several nodes' props with ONE repaint (group drag, multi-select,
/// batched layout fixes). Returns how many ids were present in the scene.
pub fn Stage::set_props_many(
  self : Self,
  updates : Array[(@core.NodeId, @core.HtmlProps)],
) -> Int32 {
  let applied = self.scene.replace_props_many(updates)
  if applied > 0 {
    self.repaint()
    self.canvas.request_paint()
  }
  applied
}

///|
/// Sets the scene -> canvas camera (pan/zoom) and repaints. Hit testing and
/// both renderers follow it because the plan is computed under the camera.
pub fn Stage::set_camera(self : Self, m : @geom.Mat3) -> Unit {
  self.scene.set_camera(m)
  self.repaint()
  self.canvas.request_paint()
}

///|
/// Current camera transform (identity until `set_camera`).
pub fn Stage::camera(self : Self) -> @geom.Mat3 {
  self.scene.camera()
}

///|
/// Moves an id-bearing group (`SceneBuilder::group_named`) in one call —
/// a whole column/panel without touching its children's props.
pub fn Stage::set_group_transform(
  self : Self,
  id : @core.NodeId,
  m : @geom.Mat3,
) -> Bool {
  if self.scene.replace_group(id, m) {
    self.repaint()
    self.canvas.request_paint()
    true
  } else {
    false
  }
}

///|
/// Shows/hides a named group subtree. Hiding clears the browser geometry of
/// its elements, so native hit testing/a11y drop them immediately.
pub fn Stage::set_group_visible(
  self : Self,
  id : @core.NodeId,
  visible : Bool,
) -> Bool {
  if self.scene.set_group_visible(id, visible) {
    self.repaint()
    self.canvas.request_paint()
    true
  } else {
    false
  }
}

///|
/// Sets a named group's opacity (clamped). Hit testing/a11y are unchanged,
/// matching CSS opacity semantics.
pub fn Stage::set_group_opacity(
  self : Self,
  id : @core.NodeId,
  alpha : Double,
) -> Bool {
  if self.scene.set_group_opacity(id, alpha) {
    self.repaint()
    self.canvas.request_paint()
    true
  } else {
    false
  }
}

///|
/// Current props of `id` — read transforms during interaction.
pub fn Stage::props(self : Self, id : @core.NodeId) -> @core.HtmlProps? {
  self.scene.props(id)
}

///|
/// Front-most element at a CSS-pixel canvas point, using the model built from
/// the last plan: preserve-aware hit order, quad-accurate rotation and the
/// inherited clip stack. Dest rects are compared in device pixels.
pub fn Stage::hit_test(self : Self, css : @geom.Vec2) -> @core.NodeId? {
  let dpr = self.viewport.dpr
  let x = css.x * dpr
  let y = css.y * dpr
  for id in self.hit_stack {
    if !self.clips_allow(id.value, css) {
      continue
    }
    match self.transforms.get(id.value) {
      Some((m, size)) =>
        // Rotated/skewed: test the quad, not its AABB.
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
          Some(dest) => if dest.contains_point({ x, y, }) { return Some(id) }
          None => ()
        }
    }
  }
  None
}

///|
/// Stroke paths within `tolerance` screen CSS pixels of `css`, front-most
/// first (larger `z`, then later array index). Paths never occupy a hit-stack
/// slot, so this is the path-level counterpart of `hit_test` rather than a
/// replacement: a point can hit an element and an edge at the same time.
pub fn Stage::hit_paths(
  self : Self,
  css : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[@core.PathHit] {
  self.scene.hit_paths(css, tolerance~)
}

///|
/// Strokes group paths within `tolerance` screen CSS pixels of `css`, honoring
/// the owner's inherited transform, clipping, and visibility.
pub fn Stage::hit_group_paths(
  self : Self,
  id : @core.NodeId,
  css : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[@core.PathHit] {
  self.scene.hit_group_paths(id, css, tolerance~)
}

///|
/// Snapshot of the active clip stack (depth entries) for one element.
/// The traversal itself is pure and unit-tested in `internal/run`.
fn clip_snapshot(
  stack : Map[Int32, (@geom.Mat3, @geom.Rect)],
  depth : Int32,
) -> Array[(@geom.Mat3, @geom.Rect)] {
  @run.snapshot(stack, depth)
}

///|
/// Whether `css` survives every inherited clip (inverse-mapped into each
/// clip's local rect).
fn Stage::clips_allow(self : Self, id_value : Int32, css : @geom.Vec2) -> Bool {
  match self.clips.get(id_value) {
    None => true
    Some(list) => @run.clips_allow(list, css)
  }
}

///|
/// Device-pixel dest rect of `id` from the last executed plan (`None` when
/// the element was not drawn). Callers divide by `viewport().dpr` for CSS
/// pixels — e.g. browser-vs-model geometry comparisons. For rotated/skewed
/// nodes this is the AABB of the painted quad; use `hit_test` for exactness.
pub fn Stage::dest_of(self : Self, id : @core.NodeId) -> @geom.Rect? {
  self.dests.get(id.value)
}

///|
/// Current viewport (CSS size + device scale factor).
pub fn Stage::viewport(self : Self) -> @core.Viewport {
  self.viewport
}

///|
/// Sets the runner chrome rectangle (rubber-band selection), CSS pixels.
/// Drawn after elements on every repaint until cleared with `None`. Pure
/// canvas state — no DOM mutation, no `requestPaint` needed.
pub fn Stage::set_overlay_rect(self : Self, rect~ : @geom.Rect?) -> Unit {
  self.overlay_rect = rect
  self.repaint()
}

///|
/// Replaces the scene's root-level paths (`ScenePath`) and repaints. Paths
/// paint inside the scene camera and interleave with the root children by
/// `z`, so a grid or edge layer joins the same plan as the elements.
pub fn Stage::set_paths(self : Self, paths : Array[@core.ScenePath]) -> Unit {
  self.scene.set_paths(paths)
  self.repaint()
  self.canvas.request_paint()
}

///|
/// Replaces a named group's paths and repaints. Returns false without mutation
/// for unknown ids, element ids, and structural groups without ids.
pub fn Stage::set_group_paths(
  self : Self,
  id : @core.NodeId,
  paths : Array[@core.ScenePath],
) -> Bool {
  if self.scene.set_group_paths(id, paths) {
    self.repaint()
    self.canvas.request_paint()
    true
  } else {
    false
  }
}

///|
/// Enables viewport culling with a CSS-pixel margin (`None` disables it, the
/// default). Off-screen leaves stop emitting draw ops; their browser geometry
/// is cleared and restored automatically when they come back.
pub fn Stage::set_cull(self : Self, margin : Double?) -> Unit {
  self.scene.set_cull(margin)
  self.repaint()
  self.canvas.request_paint()
}
