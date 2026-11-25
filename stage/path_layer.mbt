///|
/// Executes one `StrokePath` / `FillPath` on a Canvas2D context.
///
/// `m` is the CSS-space matrix from the plan and `dpr` converts CSS pixels to
/// canvas grid pixels, so the caller passes the same pair it uses for element
/// draws. The context transform is set for the duration of the call and reset
/// to identity afterwards, mirroring `DrawElementTransformed`: runs inside an
/// active clip/opacity stack without disturbing it.
///
/// Kept in one place so the canvas runner, the overlay band runner and
/// `PathLayer` cannot drift apart on path semantics.
pub fn stroke_path_op(
  ctx : @driver.CanvasRenderingContext2D,
  m : @geom.Mat3,
  path : @geom.Path,
  style : @core.PathStrokeStyle,
  dpr : Double,
) -> Unit {
  // Transform first: Canvas2D bakes the CTM into each path point as it is
  // added, so building the path before `apply_matrix` would record untransformed
  // coordinates and then transform them again at `stroke()`.
  apply_matrix(ctx, m, dpr)
  build_path(ctx, path)
  ctx.set_stroke_style(style.color)
  ctx.set_line_width(style.line_width)
  ctx.set_line_cap(style.line_cap)
  ctx.set_line_join(style.line_join)
  ctx.set_line_dash(dash_to_fixed_array(style.dash))
  ctx.stroke()
  reset_matrix(ctx)
}

///|
/// Fills one path on a Canvas2D context. Same matrix/dpr contract as
/// `stroke_path_op`.
pub fn fill_path_op(
  ctx : @driver.CanvasRenderingContext2D,
  m : @geom.Mat3,
  path : @geom.Path,
  style : @core.PathFillStyle,
  dpr : Double,
) -> Unit {
  // Same ordering rule as `stroke_path_op`: the CTM must be active while the
  // path is built, because the points are transformed on the way in.
  apply_matrix(ctx, m, dpr)
  build_path(ctx, path)
  ctx.set_fill_style(style.color)
  ctx.fill()
  reset_matrix(ctx)
}

///|
/// Copies an `Array[Double]` into the `FixedArray` the FFI boundary wants
/// (dash patterns). Explicit copy so the caller keeps ownership of its style.
fn dash_to_fixed_array(dash : Array[Double]) -> FixedArray[Double] {
  let out = FixedArray::make(dash.length(), 0.0)
  for i, d in dash {
    out[i] = d
  }
  out
}

///|
/// Replays the path commands into the context's current path. Coordinates stay
/// in the path's local space: the caller owns the context transform.
fn build_path(
  ctx : @driver.CanvasRenderingContext2D,
  path : @geom.Path,
) -> Unit {
  ctx.begin_path()
  for cmd in path.cmds {
    match cmd {
      @geom.MoveTo(p~) => ctx.move_to(p.x, p.y)
      @geom.LineTo(p~) => ctx.line_to(p.x, p.y)
      @geom.QuadTo(c~, p~) => ctx.quadratic_curve_to(c.x, c.y, p.x, p.y)
      @geom.CubicTo(c1~, c2~, p~) =>
        ctx.bezier_curve_to(c1.x, c1.y, c2.x, c2.y, p.x, p.y)
      @geom.Arc(center~, radius~, start_angle~, end_angle~, counterclockwise~) =>
        ctx.arc(
          center.x,
          center.y,
          radius,
          start_angle,
          end_angle,
          counterclockwise,
        )
      @geom.Close => ctx.close_path()
    }
  }
}

///|
/// Applies the plan matrix scaled into canvas grid space (CSS pixels × dpr).
fn apply_matrix(
  ctx : @driver.CanvasRenderingContext2D,
  m : @geom.Mat3,
  dpr : Double,
) -> Unit {
  ctx.set_transform(
    m.a * dpr,
    m.b * dpr,
    m.c * dpr,
    m.d * dpr,
    m.e * dpr,
    m.f * dpr,
  )
}

///|
/// Restores the identity transform so following element draws stay in
/// absolute grid space.
fn reset_matrix(ctx : @driver.CanvasRenderingContext2D) -> Unit {
  ctx.set_transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
}

///|
/// A standalone Canvas2D path layer: a plain (non-`drawable`) canvas that
/// paints scene paths beneath or above a `Stage` — the `z0` grid/edge layer of
/// a node editor or an infinite board.
///
/// This is the phase-1 route from the roadmap: applications get browser path
/// drawing without waiting for `PaintPlan` path ops. Once `Scene::set_paths`
/// covers the same need, `PathLayer` stays useful for chrome that must not
/// participate in the scene (minimaps, guides, debug overlays).
pub struct PathLayer {
  priv canvas : @driver.HtmlCanvasElement
  priv ctx : @driver.CanvasRenderingContext2D
  /// Explicit override from `set_dpr`; `None` means "follow the window",
  /// which is the correct default for a plain canvas that is not driven by a
  /// `Stage`'s device-pixel observer.
  priv mut dpr_override : Double?
  /// Paths from the most recent `paint` call, replayed on resize.
  priv mut items : Array[@core.ScenePath]
  /// Watches the canvas at device-pixel resolution so a DPI change or a CSS
  /// resize re-sizes the backing store without the caller polling for it.
  priv mut ro : @driver.ResizeObserverHandle?
}

///|
/// Mounts a path layer on an ordinary `<canvas>`. Raises when the element
/// cannot provide a 2D context (wrong context type or missing support).
///
/// By default the layer follows `window.devicePixelRatio` on every paint. That
/// matters on a high-DPI screen: a canvas whose backing store stays at CSS
/// size while the display is 2x renders every path at half scale in the top
/// left corner. Pass `dpr~` only when the layer must match a specific value
/// (for example to mirror a `Stage`'s observed ratio).
pub fn PathLayer::mount(
  canvas : @driver.HtmlCanvasElement,
  dpr~ : Double? = None,
) -> PathLayer raise {
  guard canvas.get_context_2d() is Some(ctx) else {
    raise StageError::Context2dUnavailable
  }
  let layer : PathLayer = {
    canvas,
    ctx,
    dpr_override: dpr,
    items: [],
    ro: None,
  }
  let ro = @driver.observe_device_pixels(canvas, (_w, _h) => layer.redraw())
  layer.ro = Some(ro)
  layer
}

///|
/// Stops the device-pixel observer. Call before dropping the layer so the
/// canvas and its observer target are not retained by live callbacks.
pub fn PathLayer::unmount(self : Self) -> Unit {
  match self.ro {
    Some(ro) => ro.disconnect()
    None => ()
  }
  self.ro = None
}

///|
/// Device scale factor used for the next paint: the explicit override when
/// set, otherwise the window's current ratio.
pub fn PathLayer::dpr(self : Self) -> Double {
  match self.dpr_override {
    Some(dpr) => dpr
    None => @driver.window_device_pixel_ratio()
  }
}

///|
/// Pins the device scale factor instead of following the window, and resizes
/// the backing store. `None` goes back to following the window.
pub fn PathLayer::set_dpr(self : Self, dpr : Double?) -> Unit {
  self.dpr_override = dpr
  self.redraw()
}

///|
/// Sizes the canvas grid from the CSS box times `dpr`, and returns the scale to
/// draw with. The bitmap must be `dpr` times the CSS box or the browser
/// stretches a too-small bitmap — which is exactly what makes paths render at
/// half scale in the top-left corner on a 2x display.
///
/// A zero CSS box means layout has not run yet (module eval); the device-pixel
/// observer redraws once it has, so the caller does not have to wait.
fn PathLayer::rebind_grid(self : Self) -> Double {
  let box = self.canvas.as_element().measure_box()
  let dpr = self.dpr()
  if box[0] > 0.0 && box[1] > 0.0 {
    self.canvas.set_grid_size(
      (box[0] * dpr).round().to_int(),
      (box[1] * dpr).round().to_int(),
    )
  }
  dpr
}

///|
/// Clears the canvas and replays every path in draw order. Coordinates are CSS
/// pixels; `dpr` maps them onto the grid, so callers work in the same space as
/// the scene API.
pub fn PathLayer::paint(self : Self, items : Array[@core.ScenePath]) -> Unit {
  self.items = items
  self.redraw()
}

///|
/// Re-sizes the backing store and replays the last `paint` items. Call it
/// after the canvas CSS box changed (window resize, layout change): the
/// backing store is measured from the live box each time.
pub fn PathLayer::redraw(self : Self) -> Unit {
  // `reset()` clears the bitmap, so the grid is sized first and the context
  // scale applied after: a freshly assigned `width`/`height` resets the CTM.
  let dpr = self.rebind_grid()
  self.ctx.reset()
  for sp in self.items {
    match sp.style {
      @core.Stroke(style) => stroke_path_op(self.ctx, sp.m, sp.path, style, dpr)
      @core.Fill(style) => fill_path_op(self.ctx, sp.m, sp.path, style, dpr)
    }
  }
}

///|
/// Clears the layer without replaying anything.
pub fn PathLayer::clear(self : Self) -> Unit {
  self.items = []
  self.ctx.reset()
}

///|
/// Underlying canvas, for demos that also size or style it.
pub fn PathLayer::canvas(self : Self) -> @driver.HtmlCanvasElement {
  self.canvas
}
