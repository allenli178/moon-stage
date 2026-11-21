///|
/// Animation loop and WebGPU bridge externs (the 3D HTML-in-Canvas path).

///|
/// One animation frame callback (browser rAF loop: re-register each frame).
#borrow(f)
pub extern "js" fn request_animation_frame(f : () -> Unit) -> Unit =
  #| (f) => requestAnimationFrame(f)

///|
/// Whether WebGPU is available (navigator.gpu present).
pub extern "js" fn supports_webgpu() -> Bool =
  #| () => typeof navigator !== 'undefined' && navigator.gpu !== undefined

///|
/// Triggers the page-side glass renderer bootstrap (see cmd/glass
/// index.html). The renderer sets `window.__glassReady` when done.
pub extern "js" fn glass_init() -> Unit =
  #| () => {
  #|   if (typeof window.initGlass === 'function') {
  #|     window.initGlass()
  #|   }
  #| }

///|
pub extern "js" fn glass_ready() -> Bool =
  #| () => window.__glassReady === true

///|
/// Renders one frame of the glass effect: draws the element's latest
/// snapshot into the GPU texture (queue.drawElementImageToTexture) and
/// renders the wobbling quad at the given canvas-grid rect. Per the spec
/// this does NOT sync element geometry — the caller must run
/// `updateElementGeometry` manually, which the MoonBit scheduler does.
#borrow(el)
pub extern "js" fn glass_frame(
  el : Element,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
) -> Unit =
  #| (el, dx, dy, dw, dh) => {
  #|   if (window.glass) {
  #|     window.glass.frame(el, dx, dy, dw, dh)
  #|   }
  #| }
