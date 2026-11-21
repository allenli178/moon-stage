///|
/// W4 demo: liquid-glass panel floating over a REAL form, rendered with
/// WebGPU. This is the 3D HTML-in-Canvas path, where the spec does not
/// auto-sync geometry (`drawElementImageToTexture` cannot know the texel-
/// to-CSS mapping), so the MoonBit scheduler derives the `canvasTransform`
/// every frame and calls `updateElementGeometry` MANUALLY — the invariant
/// verified by the ?selftest=1 check below (I5-3D).
///
/// Context-type note: this canvas hosts a WEBGPU context, so the 2D-only
/// pieces of `Stage::mount` cannot run here — the demo wires the resize
/// observation directly and relies on `supports_html_in_canvas` (prototype
/// based, context-neutral).
///
/// Division of labor: MoonBit owns the animation math, the closed-form
/// transform derivation, the manual geometry sync and the rAF scheduling;
/// the page hosts a small WGSL "jelly" renderer shell (fullscreen quad
/// sampling the element snapshot texture) until full WebGPU bindings land
/// in a dedicated package.

///|
priv struct GlassState {
  canvas : @driver.HtmlCanvasElement
  form : @driver.Element
  /// Natural border-box size (CSS px) of the drawable form.
  nat_w : Double
  nat_h : Double
  /// Animation clock (seconds) and current glass rect (CSS px).
  mut t : Double
  mut rect : @geom.Rect
}

///|
/// Derives the manual `canvasTransform` for a card drawn into a texture
/// and displayed at CSS-space rect `r`: border box (CSS px) -> drawn
/// location in canvas CSS pixels. Same closed form as the 2D path, minus
/// the browser's automatic derivation.
fn glass_canvas_transform(
  r : @geom.Rect,
  nat_w : Double,
  nat_h : Double,
) -> @geom.Mat3 {
  @geom.Mat3::translate(r.x, r.y).mul(
    @geom.Mat3::scale(
      if nat_w > 0.0 {
        r.width / nat_w
      } else {
        1.0
      },
      if nat_h > 0.0 {
        r.height / nat_h
      } else {
        1.0
      },
    ),
  )
}

///|
fn read_canvas_dpr(canvas : @driver.HtmlCanvasElement) -> Double {
  let css = canvas.as_element().measure_box()
  let grid = canvas.get_grid_size()
  if css[0] > 0.0 {
    grid[0].to_double() / css[0]
  } else {
    1.0
  }
}

///|
/// One rAF tick: animate the glass rect, push the snapshot through the GPU
/// path (when the renderer is ready), and run the MANUAL geometry sync —
/// which is GPU-independent and therefore runs even in degraded mode
/// (browsers where the element-texture path is not wired yet), keeping a11y
/// and hit geometry correct.
fn glass_tick(state : GlassState) -> Unit {
  state.t += 1.0 / 60.0
  let t = state.t
  // Jelly float: the glass panel drifts and breathes around the center.
  let cx = 230.0 + 60.0 * @math.sin(t * 0.8)
  let cy = 110.0 + 34.0 * @math.sin(t * 1.3)
  let w = state.nat_w * (1.0 + 0.06 * @math.sin(t * 2.1))
  let h = state.nat_h * (1.0 + 0.06 * @math.cos(t * 1.7))
  let r = @geom.Rect::new(x=cx, y=cy, width=w, height=h)
  state.rect = r
  if @driver.glass_ready() {
    let dpr = read_canvas_dpr(state.canvas)
    // GPU draw at the grid-space rect...
    @driver.glass_frame(
      state.form,
      r.x * dpr,
      r.y * dpr,
      r.width * dpr,
      r.height * dpr,
    )
  }
  // ...and the MANUAL geometry sync the 3D path requires (always).
  let m = glass_canvas_transform(r, state.nat_w, state.nat_h)
  state.canvas.update_element_geometry(
    state.form,
    m.to_fixed_array(),
    FixedArray::make(0, 0.0),
    false,
  )
  @driver.request_animation_frame(() => glass_tick(state))
}

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("glass: missing #stage canvas")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("glass: #stage is not a canvas")
    return
  }
  guard doc.query_selector("#glasscard") is Some(form) else {
    @driver.console_log("glass: missing #glasscard form")
    return
  }
  if !@driver.supports_webgpu() {
    @driver.console_log("glass: WebGPU unavailable in this browser")
    return
  }
  if !@driver.supports_html_in_canvas(canvas) {
    @driver.console_log(
      "glass: HTML-in-Canvas unavailable — enable chrome://flags/#canvas-draw-element",
    )
    return
  }
  @driver.console_log("glass: WebGPU + HTML-in-Canvas detected, scheduling")

  // HTML-in-Canvas opt-in + grid tracking (context-neutral: no 2D context).
  canvas.set_content_drawable()
  let _ = @driver.observe_device_pixels(canvas, (w_dev, h_dev) => {
    canvas.set_grid_size(w_dev.to_int(), h_dev.to_int())
  })
  @driver.glass_init()

  let nat = form.measure_box()
  let state : GlassState = {
    canvas,
    form,
    nat_w: nat[0],
    nat_h: nat[1],
    t: 0.0,
    rect: @geom.Rect::new(x=220.0, y=120.0, width=nat[0], height=nat[1]),
  }
  @driver.request_animation_frame(() => glass_tick(state))

  // I5-3D selftest: freeze the manual sync at the current animated rect,
  // then the browser-reported rect must match the derived transform
  // applied to the border box (+ canvas offset).
  if @driver.js_int_param("selftest") == 1 {
    @driver.set_timeout(1500, () => {
      let r = state.rect
      let m = glass_canvas_transform(r, state.nat_w, state.nat_h)
      canvas.update_element_geometry(
        form,
        m.to_fixed_array(),
        FixedArray::make(0, 0.0),
        false,
      )
      let cv = canvas.as_element().get_rect()
      let got = form.get_rect()
      let expect_x = cv[0] + m.e
      let expect_y = cv[1] + m.f
      let expect_w = state.nat_w * m.a
      let expect_h = state.nat_h * m.d
      let ok = (got[0] - expect_x).abs() <= 2.5 &&
        (got[1] - expect_y).abs() <= 2.5 &&
        (got[2] - expect_w).abs() <= 2.5 &&
        (got[3] - expect_h).abs() <= 2.5
      if ok {
        @driver.console_log(
          "I5-3D PASS: rect(\{got[0]},\{got[1]},\{got[2]},\{got[3]}) matches manual canvasTransform",
        )
      } else {
        @driver.console_log(
          "I5-3D FAIL got(\{got[0]},\{got[1]},\{got[2]},\{got[3]}) expect(\{expect_x},\{expect_y},\{expect_w},\{expect_h})",
        )
      }
      @driver.console_log("GLASS SELFTEST DONE")
    })
  }
}
