///|
/// Observes the canvas at `device-pixel-content-box` resolution so the
/// canvas grid can track the device scale factor exactly (per the official
/// HTML-in-Canvas examples). `f` receives grid `(width, height)` in device
/// pixels on every resize, including the initial observation.
///
/// When `devicePixelContentBoxSize` is unavailable (browsers without
/// `ResizeObserver` device-pixel support), the callback falls back to
/// `contentRect * devicePixelRatio` — good enough for the DOM-overlay
/// fallback path where exact grid alignment does not matter.
#borrow(canvas, f)
pub extern "js" fn observe_device_pixels(
  canvas : HtmlCanvasElement,
  f : (Double, Double) -> Unit,
) -> ResizeObserverHandle =
  #| (c, f) => {
  #|   const ro = new ResizeObserver((entries) => {
  #|     const entry = entries[0]
  #|     if (!entry) {
  #|       return
  #|     }
  #|     const dpx = entry.devicePixelContentBoxSize
  #|       ? entry.devicePixelContentBoxSize[0]
  #|       : null
  #|     if (dpx) {
  #|       f(dpx.inlineSize, dpx.blockSize)
  #|     } else {
  #|       const rect = entry.contentRect
  #|       f(rect.width * devicePixelRatio, rect.height * devicePixelRatio)
  #|     }
  #|   })
  #|   ro.observe(c, { box: 'device-pixel-content-box' })
  #|   return ro
  #| }

///|
#borrow(self)
pub extern "js" fn ResizeObserverHandle::disconnect(self : Self) -> Unit =
  #| (ro) => ro.disconnect()

///|
/// Sizes the canvas grid (the `width`/`height` attributes) in device pixels.
/// Call this from the `observe_device_pixels` callback so the grid tracks
/// the device scale factor exactly, per the official HTML-in-Canvas examples.
#borrow(self)
pub extern "js" fn HtmlCanvasElement::set_grid_size(
  self : Self,
  width : Int32,
  height : Int32,
) -> Unit =
  #| (c, w, h) => {
  #|   c.width = w
  #|   c.height = h
  #| }

///|
/// Current canvas grid size as `[width, height]` in device pixels — the
/// other half of the dpr computation (grid / CSS box).
#borrow(self)
pub extern "js" fn HtmlCanvasElement::get_grid_size(
  self : Self,
) -> FixedArray[Int32] =
  #| (c) => [c.width, c.height]
