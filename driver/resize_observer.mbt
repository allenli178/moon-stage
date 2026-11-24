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

///|
/// One `ResizeObserver` shared by every drawable element a stage binds.
/// `Stage::bind` stamps each element with `data-ms-node`, and this observer
/// reports border-box size changes in CSS pixels keyed by that id. Callbacks
/// fire per entry; the stage coalesces them into a single repaint.
pub type ElementSizeObserver

///|
/// Creates the shared element observer. Elements must carry
/// `data-ms-node="<id>"` before they are observed (`Stage::bind` does this).
/// `border-box` keeps padding/border in the size, matching
/// `getBoundingClientRect()` that scenes are built from.
#borrow(f)
pub extern "js" fn observe_element_sizes(
  f : (Int32, Double, Double) -> Unit,
) -> ElementSizeObserver =
  #| (f) => {
  #|   const ro = new ResizeObserver((entries) => {
  #|     for (const entry of entries) {
  #|       const el = entry.target
  #|       if (!el || !el.isConnected) continue
  #|       const raw = el.getAttribute('data-ms-node')
  #|       if (raw === null) continue
  #|       const box = entry.borderBoxSize && entry.borderBoxSize[0]
  #|       const w = box ? box.inlineSize : entry.contentRect.width
  #|       const h = box ? box.blockSize : entry.contentRect.height
  #|       f(parseInt(raw, 10), w, h)
  #|     }
  #|   })
  #|   return ro
  #| }

///|
/// Starts observing one element (idempotent per element).
#borrow(self, el)
pub extern "js" fn ElementSizeObserver::observe(
  self : Self,
  el : Element,
) -> Unit =
  #| (ro, el) => ro.observe(el, { box: 'border-box' })

///|
#borrow(self)
pub extern "js" fn ElementSizeObserver::disconnect(self : Self) -> Unit =
  #| (ro) => ro.disconnect()
