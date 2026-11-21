///|
/// The global `document`.
pub extern "js" fn document() -> Document = "() => document"

///|
/// Note on nullable JS results: MoonBit's js backend does not auto-marshal
/// `T?` extern returns, so every nullable API follows the webapi pattern —
/// a raw extern returning the bare JS value plus a MoonBit-side wrapper
/// that null-checks via an `*_is_nullish` extern and wraps into `Some`/`None`.

///|
#borrow(self)
pub extern "js" fn Document::query_selector_raw(
  self : Self,
  selector : String,
) -> Element =
  #| (doc, sel) => doc.querySelector(sel)

///|
extern "js" fn element_is_nullish(el : Element) -> Bool =
  #| (el) => el === null || el === undefined

///|
pub fn Document::query_selector(self : Self, selector : String) -> Element? {
  let el = self.query_selector_raw(selector)
  if element_is_nullish(el) {
    None
  } else {
    Some(el)
  }
}

///|
/// Narrows an `Element` to a canvas element; `None` when the element is not
/// an `HTMLCanvasElement`.
#borrow(self)
pub extern "js" fn Element::as_html_canvas_raw(
  self : Self,
) -> HtmlCanvasElement =
  #| (el) => el instanceof HTMLCanvasElement ? el : null

///|
extern "js" fn canvas_is_nullish(c : HtmlCanvasElement) -> Bool =
  #| (c) => c === null || c === undefined

///|
pub fn Element::as_html_canvas(self : Self) -> HtmlCanvasElement? {
  let c = self.as_html_canvas_raw()
  if canvas_is_nullish(c) {
    None
  } else {
    Some(c)
  }
}

///|
/// A canvas element is itself an `Element`; adapts between the two opaque
/// handles for APIs that take `Element`.
#borrow(self)
pub extern "js" fn HtmlCanvasElement::as_element(self : Self) -> Element =
  #| (c) => c

///|
/// Border-box size of the element as `[width, height]` in viewport CSS
/// pixels, from `getBoundingClientRect()`.
#borrow(self)
pub extern "js" fn Element::measure_box(self : Self) -> FixedArray[Double] =
  #| (el) => {
  #|   const r = el.getBoundingClientRect()
  #|   return [r.width, r.height]
  #| }

///|
/// Prints a line to the browser console — mirrored into the demo page for
/// self-checks.
#borrow(message)
pub extern "js" fn console_log(message : String) -> Unit =
  #| (msg) => console.log(msg)
