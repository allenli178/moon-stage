///|
/// Pointer and wheel event bridges. Coordinates are CSS pixels relative to
/// the canvas padding box, matching the scheduler's CSS-space dest rects
/// (hit testing divides by dpr internally).
///
/// They are derived from `clientX/clientY` minus the canvas border box, NOT
/// from `offsetX/offsetY`. Once HTML-in-Canvas hit testing pierces into the
/// drawable subtree, a pointerdown over a card targets that card's own DOM
/// (form/label/input); the event still bubbles to the canvas, but `offsetX`
/// is then measured from the INNER target, silently landing in the wrong
/// space (a click at canvas (60,60) reports (5,9)). `clientX` is viewport-
/// relative for every target, so it stays correct in both cases.

///|
/// Pointer capture is taken automatically on pointerdown so drags continue
/// outside the canvas bounds (failures with synthetic pointer ids are
/// ignored). `f` receives (x, y, pressed button) in canvas CSS pixels.
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpointerdown(
  self : Self,
  f : (Double, Double, Int32) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   const rel = (e) => {
  #|     const r = c.getBoundingClientRect()
  #|     return [e.clientX - r.left - c.clientLeft, e.clientY - r.top - c.clientTop]
  #|   }
  #|   c.addEventListener('pointerdown', (e) => {
  #|     try {
  #|       c.setPointerCapture(e.pointerId)
  #|     } catch {}
  #|     const [x, y] = rel(e)
  #|     f(x, y, e.button)
  #|   })
  #| }

///|
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpointermove(
  self : Self,
  f : (Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   const rel = (e) => {
  #|     const r = c.getBoundingClientRect()
  #|     return [e.clientX - r.left - c.clientLeft, e.clientY - r.top - c.clientTop]
  #|   }
  #|   c.addEventListener('pointermove', (e) => {
  #|     const [x, y] = rel(e)
  #|     f(x, y)
  #|   })
  #| }

///|
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpointerup(
  self : Self,
  f : (Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   const rel = (e) => {
  #|     const r = c.getBoundingClientRect()
  #|     return [e.clientX - r.left - c.clientLeft, e.clientY - r.top - c.clientTop]
  #|   }
  #|   c.addEventListener('pointerup', (e) => {
  #|     const [x, y] = rel(e)
  #|     f(x, y)
  #|   })
  #| }

///|
/// Wheel over the canvas: `f` receives (x, y, deltaY) in canvas CSS pixels;
/// `preventDefault` stops page scrolling while zooming cards.
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onwheel(
  self : Self,
  f : (Double, Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   const rel = (e) => {
  #|     const r = c.getBoundingClientRect()
  #|     return [e.clientX - r.left - c.clientLeft, e.clientY - r.top - c.clientTop]
  #|   }
  #|   c.addEventListener('wheel', (e) => {
  #|     e.preventDefault()
  #|     const [x, y] = rel(e)
  #|     f(x, y, e.deltaY)
  #|   }, { passive: false })
  #| }

///|
/// Element-level pointerdown listener (I6: with the browser hit-testing
/// canvas descendants, TRUSTED pointer events dispatched at an element's
/// drawn location must target the element (or a descendant) itself — the
/// listener receives target info for verification.
#borrow(self, f)
pub extern "js" fn Element::set_onpointerdown_log(
  self : Self,
  f : (String) -> Unit,
) -> Unit =
  #| (el, f) => {
  #|   el.addEventListener('pointerdown', (e) => {
  #|     f(e.target.tagName + '#' + (e.target.id ?? '?') + '<-' + e.currentTarget.id)
  #|   })
  #| }

///|
/// Canvas-level CAPTURE-phase pointerdown listener reporting the real target
/// id (or tag name) plus the canvas-relative CSS coordinates. The I6 check
/// uses it to prove that a trusted click on a card's inner input arrives in
/// the canvas coordinate space the scheduler expects.
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpointerdown_capture_probe(
  self : Self,
  f : (String, Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   c.addEventListener('pointerdown', (e) => {
  #|     const r = c.getBoundingClientRect()
  #|     f(
  #|       e.target.id ?? e.target.tagName,
  #|       e.clientX - r.left - c.clientLeft,
  #|       e.clientY - r.top - c.clientTop,
  #|     )
  #|   }, { capture: true })
  #| }

///|
/// Document-level capture pointerdown listener reporting the event target
/// — I6 uses it to distinguish "browser hit-testing pierced into the
/// drawable subtree" from "event stopped at the canvas".
#borrow(self, f)
pub extern "js" fn Document::set_onpointerdown_capture(
  self : Self,
  f : (String) -> Unit,
) -> Unit =
  #| (doc, f) => doc.addEventListener('pointerdown', (e) => f(e.target.tagName + '#' + (e.target.id ?? '?')), { capture: true })

///|
/// Suppresses the native context menu so right-drag can be a camera pan.
#borrow(self)
pub extern "js" fn HtmlCanvasElement::suppress_context_menu(
  self : Self,
) -> Unit =
  #| (c) => c.addEventListener('contextmenu', (e) => e.preventDefault())

///|
/// Double-click on the canvas with canvas-relative CSS coordinates.
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_ondblclick(
  self : Self,
  f : (Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   const rel = (e) => {
  #|     const r = c.getBoundingClientRect()
  #|     return [e.clientX - r.left - c.clientLeft, e.clientY - r.top - c.clientTop]
  #|   }
  #|   c.addEventListener('dblclick', (e) => {
  #|     const [x, y] = rel(e)
  #|     f(x, y)
  #|   })
  #| }
