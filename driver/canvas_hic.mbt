///|
/// HTML-in-Canvas FFI. These bindings mirror the WICG explainer IDL
/// (https://github.com/WICG/html-in-canvas) as implemented behind the
/// `chrome://flags/#canvas-draw-element` flag / origin trial.
///
/// Semantics worth remembering:
/// - `paint` fires in reverse tree order; DOM mutations inside the callback
///   apply on the NEXT rendering update, so only canvas drawing belongs here.
/// - `drawElementImage` automatically runs `updateElementGeometry` (2D path)
///   unless `preserveElementGeometry` is set, keeping hit testing and a11y
///   geometry in sync.
/// - Destination rects are in canvas grid coordinates (device pixels when
///   the grid tracks `device-pixel-content-box`).

///|
/// Opts the canvas into HTML-in-Canvas: sets `content="drawable"` so canvas
/// descendants get layout and can carry the `drawable` attribute.
#borrow(self)
pub extern "js" fn HtmlCanvasElement::set_content_drawable(self : Self) -> Unit =
  #| (c) => {
  #|   c.setAttribute('content', 'drawable')
  #| }

///|
/// Requests a `paint` event on the next rendering update, even when no
/// canvas descendant changed (analogous to `requestAnimationFrame`).
#borrow(self)
pub extern "js" fn HtmlCanvasElement::request_paint(self : Self) -> Unit =
  #| (c) => c.requestPaint()

///|
/// Registers the canvas `paint` handler. Per the spec, do NOT mutate the
/// DOM inside the callback (mutations apply on the next rendering update);
/// execute `PaintPlan` draw ops here instead.
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpaint(
  self : Self,
  f : () -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   c.onpaint = f
  #| }

///|
/// Returns the 2D rendering context; `None` if the canvas already uses a
/// different context type or the 2D context is unavailable.
#borrow(self)
pub extern "js" fn HtmlCanvasElement::get_context_2d_raw(
  self : Self,
) -> CanvasRenderingContext2D =
  #| (c) => c.getContext('2d')

///|
extern "js" fn context_is_nullish(ctx : CanvasRenderingContext2D) -> Bool =
  #| (ctx) => ctx === null || ctx === undefined

///|
pub fn HtmlCanvasElement::get_context_2d(
  self : Self,
) -> CanvasRenderingContext2D? {
  let ctx = self.get_context_2d_raw()
  if context_is_nullish(ctx) {
    None
  } else {
    Some(ctx)
  }
}

///|
/// Clears the 2D context state and canvas bitmap (official demos call this
/// at the top of each paint).
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::reset(self : Self) -> Unit =
  #| (ctx) => ctx.reset()

///|
/// Plain-2D externs for scene-runner chrome (rubber-band selection rect,
/// backgrounds) drawn alongside element snapshots.

///|
#borrow(self, color)
pub extern "js" fn CanvasRenderingContext2D::set_fill_style(
  self : Self,
  color : String,
) -> Unit =
  #| (ctx, color) => {
  #|   ctx.fillStyle = color
  #| }

///|
#borrow(self, color)
pub extern "js" fn CanvasRenderingContext2D::set_stroke_style(
  self : Self,
  color : String,
) -> Unit =
  #| (ctx, color) => {
  #|   ctx.strokeStyle = color
  #| }

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::set_line_width(
  self : Self,
  width : Double,
) -> Unit =
  #| (ctx, width) => {
  #|   ctx.lineWidth = width
  #| }

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::fill_rect(
  self : Self,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit =
  #| (ctx, x, y, w, h) => ctx.fillRect(x, y, w, h)

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::stroke_rect(
  self : Self,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit =
  #| (ctx, x, y, w, h) => ctx.strokeRect(x, y, w, h)

///|
/// Draws the latest snapshot of a `drawable` element at `dx`/`dy` (canvas
/// grid coordinates) at its natural size. The browser automatically syncs
/// element geometry (hit testing + a11y) with the drawn location.
#borrow(self, element)
pub extern "js" fn CanvasRenderingContext2D::draw_element_image(
  self : Self,
  element : Element,
  dx : Double,
  dy : Double,
) -> Unit =
  #| (ctx, el, dx, dy) => ctx.drawElementImage(el, dx, dy)

///|
/// Like `draw_element_image`, additionally scaling the snapshot into a
/// `dw` x `dh` destination rect. This is what plan execution uses after
/// computing device-pixel dest rects from the scene transform.
#borrow(self, element)
pub extern "js" fn CanvasRenderingContext2D::draw_element_image_sized(
  self : Self,
  element : Element,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
) -> Unit =
  #| (ctx, el, dx, dy, dw, dh) => ctx.drawElementImage(el, dx, dy, dw, dh)

///|
/// Full-control variant of the sized draw: `preserve_geometry=true` passes
/// `{ preserveElementGeometry: true }`, skipping the automatic
/// `updateElementGeometry` (used for `preserve_hit_order` nodes whose
/// geometry the scheduler manages explicitly).
///
/// Per the spec, `drawElementImage` throws `InvalidStateError` when called
/// before the element has its first snapshot (no paint event yet). This is
/// a normal race at mount time, not a bug: swallow exactly that case — the
/// next paint event draws the element. Everything else rethrows.
#borrow(self, element)
pub extern "js" fn CanvasRenderingContext2D::draw_element_image_sized_opts(
  self : Self,
  element : Element,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
  preserve_geometry : Bool,
) -> Unit =
  #| (ctx, el, dx, dy, dw, dh, preserve) => {
  #|   try {
  #|     ctx.drawElementImage(el, dx, dy, dw, dh, { preserveElementGeometry: preserve })
  #|   } catch (e) {
  #|     if (e && e.name === 'InvalidStateError' && /paint record/.test(e.message)) {
  #|       return
  #|     }
  #|     throw e
  #|   }
  #| }

///|
/// Manual geometry sync — required on WebGL/WebGPU paths where the browser
/// cannot derive the transform from a 2D draw call, and used by the
/// scheduler for `preserveHitTestOrder`/clip management on the 2D path.
///
/// `m` holds the DOMMatrix 2D components `[a, b, c, d, e, f]` mapping the
/// element's border box (pre CSS transforms) to the canvas, in canvas CSS
/// pixel space; `clip` holds `[x, y, width, height]` in the same space.
/// Convention: an EMPTY array omits the corresponding option (letting the
/// browser preserve its pre-existing value), avoiding nullable-Array FFI
/// marshaling.
#borrow(self, element, m, clip)
pub extern "js" fn HtmlCanvasElement::update_element_geometry(
  self : Self,
  element : Element,
  m : FixedArray[Double],
  clip : FixedArray[Double],
  preserve_hit_order : Bool,
) -> Unit =
  #| (c, el, m, clip, preserve) => {
  #|   const opts = { preserveHitTestOrder: preserve }
  #|   if (m.length === 6) {
  #|     opts.canvasTransform = { a: m[0], b: m[1], c: m[2], d: m[3], e: m[4], f: m[5] }
  #|   }
  #|   if (clip.length === 4) {
  #|     opts.canvasClip = { x: clip[0], y: clip[1], width: clip[2], height: clip[3] }
  #|   }
  #|   c.updateElementGeometry(el, opts)
  #| }

///|
/// Clears all canvas geometry state (transform, clip, hit-test placement).
#borrow(self, element)
pub extern "js" fn HtmlCanvasElement::clear_element_geometry(
  self : Self,
  element : Element,
) -> Unit =
  #| (c, el) => c.clearElementGeometry(el)

///|
/// Reads back the current canvas element transform as
/// `[a, b, c, d, e, f]` (identity when unset). Foundation of property
/// tests I4 (auto path) and I5 (manual path).
#borrow(self, element)
pub extern "js" fn HtmlCanvasElement::get_element_transform(
  self : Self,
  element : Element,
) -> FixedArray[Double] =
  #| (c, el) => {
  #|   const t = c.getElementTransform(el)
  #|   return [t.a, t.b, t.c, t.d, t.e, t.f]
  #| }

///|
/// Captures a transferable reference to the element's latest snapshot.
/// `ElementImage`s can be posted to workers and drawn into
/// `OffscreenCanvas` (worker path is a stretch goal).
#borrow(self, element)
pub extern "js" fn HtmlCanvasElement::capture_element_image(
  self : Self,
  element : Element,
) -> ElementImage =
  #| (c, el) => c.captureElementImage(el)

///|
#borrow(self)
pub extern "js" fn ElementImage::close(self : Self) -> Unit =
  #| (img) => img.close()

///|
/// Sets the 2D context transform (canvas grid space). Used by the rotated
/// draw path: `drawElementImage` is a canvas draw operation, so it follows the
/// CTM, and the browser's automatic geometry sync then records the rotated
/// quad. Callers restore identity before drawing chrome.
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::set_transform(
  self : Self,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  f : Double,
) -> Unit =
  #| (ctx, a, b, c, d, e, f) => ctx.setTransform(a, b, c, d, e, f)

///|
/// Alpha of one canvas-grid pixel — demos use it to prove rotated nodes are
/// actually painted rotated (the AABB corner stays empty). Re-acquiring the
/// 2D context is safe: `getContext('2d')` returns the existing one.
#borrow(c)
pub extern "js" fn canvas_alpha_at(
  c : HtmlCanvasElement,
  x : Double,
  y : Double,
) -> Int32 =
  #| (c, x, y) => {
  #|   const ctx = c.getContext('2d')
  #|   return ctx ? ctx.getImageData(x, y, 1, 1).data[3] : -1
  #| }

///|
/// State-stack helpers for clip groups: `save` + `rect` + `clip` + `restore`
/// bracket a clipped subtree. The clip path is built under the clip matrix,
/// then the transform is reset so element draws stay in absolute grid space.
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::save(self : Self) -> Unit =
  #| (ctx) => ctx.save()

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::restore(self : Self) -> Unit =
  #| (ctx) => ctx.restore()

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::begin_path(self : Self) -> Unit =
  #| (ctx) => ctx.beginPath()

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::rect(
  self : Self,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit =
  #| (ctx, x, y, w, h) => ctx.rect(x, y, w, h)

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::clip(self : Self) -> Unit =
  #| (ctx) => ctx.clip()

///|
/// Id (or tag name) of the topmost element at a canvas-relative CSS point.
/// The clip acceptance check uses it to prove native hit testing follows
/// `canvasClip`, not just the painted pixels.
#borrow(c)
pub extern "js" fn HtmlCanvasElement::element_id_at(
  c : HtmlCanvasElement,
  x : Double,
  y : Double,
) -> String =
  #| (c, x, y) => {
  #|   const r = c.getBoundingClientRect()
  #|   const el = document.elementFromPoint(r.left + x, r.top + y)
  #|   return el ? (el.id || el.tagName) : ''
  #| }

///|
/// Multiplies the current drawing alpha (group opacity stacks). Balanced
/// `save`/`restore` calls by the renderer restore the previous value.
#borrow(self, alpha)
pub extern "js" fn CanvasRenderingContext2D::multiply_global_alpha(
  self : Self,
  alpha : Double,
) -> Unit =
  #| (ctx, alpha) => {
  #|   ctx.globalAlpha = ctx.globalAlpha * alpha
  #| }
