///|
/// Pointer and wheel event bridges. Coordinates are `offsetX`/`offsetY` —
/// CSS pixels relative to the canvas padding box, matching the scheduler's
/// CSS-space dest rects (hit testing divides by dpr internally).

///|
/// Pointer capture is taken automatically on pointerdown so drags continue
/// outside the canvas bounds (failures with synthetic pointer ids are
/// ignored). `f` receives (offsetX, offsetY, pressed button).
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpointerdown(
  self : Self,
  f : (Double, Double, Int32) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   c.addEventListener('pointerdown', (e) => {
  #|     try {
  #|       c.setPointerCapture(e.pointerId)
  #|     } catch {}
  #|     f(e.offsetX, e.offsetY, e.button)
  #|   })
  #| }

///|
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpointermove(
  self : Self,
  f : (Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   c.addEventListener('pointermove', (e) => f(e.offsetX, e.offsetY))
  #| }

///|
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onpointerup(
  self : Self,
  f : (Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   c.addEventListener('pointerup', (e) => f(e.offsetX, e.offsetY))
  #| }

///|
/// Wheel over the canvas: `f` receives (offsetX, offsetY, deltaY);
/// `preventDefault` stops page scrolling while zooming cards.
#borrow(self, f)
pub extern "js" fn HtmlCanvasElement::set_onwheel(
  self : Self,
  f : (Double, Double, Double) -> Unit,
) -> Unit =
  #| (c, f) => {
  #|   c.addEventListener('wheel', (e) => {
  #|     e.preventDefault()
  #|     f(e.offsetX, e.offsetY, e.deltaY)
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
/// Document-level capture pointerdown listener reporting the event target
/// — I6 uses it to distinguish "browser hit-testing pierced into the
/// drawable subtree" from "event stopped at the canvas".
#borrow(self, f)
pub extern "js" fn Document::set_onpointerdown_capture(
  self : Self,
  f : (String) -> Unit,
) -> Unit =
  #| (doc, f) => doc.addEventListener('pointerdown', (e) => f(e.target.tagName + '#' + (e.target.id ?? '?')), { capture: true })
