///|
/// Feature detection for the HTML-in-Canvas API (origin trial or
/// `chrome://flags/#canvas-draw-element`). Checks both primitives the
/// scheduler relies on: `requestPaint` on the canvas and `drawElementImage`
/// on a THROWAWAY detached canvas's 2D context — never on the target
/// canvas, because `getContext('2d')` locks a canvas's context type and
/// would break the WebGPU path. Safe to call on any browser, any context
/// plan.
#borrow(canvas)
pub extern "js" fn supports_html_in_canvas(canvas : HtmlCanvasElement) -> Bool =
  #| (c) =>
  #|   typeof c.requestPaint === 'function' &&
  #|   (() => {
  #|     try {
  #|       const probe = document.createElement('canvas')
  #|       return typeof probe.getContext('2d')?.drawElementImage === 'function'
  #|     } catch {
  #|       return false
  #|     }
  #|   })()
