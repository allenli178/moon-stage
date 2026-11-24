///|
/// DOM utility externs for the fallback (DOM overlay) runner and demos.

///|
/// Viewport-space rect of the element as `[x, y, width, height]`
/// (`getBoundingClientRect()`).
#borrow(self)
pub extern "js" fn Element::get_rect(self : Self) -> FixedArray[Double] =
  #| (el) => {
  #|   const r = el.getBoundingClientRect()
  #|   return [r.x, r.y, r.width, r.height]
  #| }

///|
#borrow(self, prop, value)
pub extern "js" fn Element::set_style(
  self : Self,
  prop : String,
  value : String,
) -> Unit =
  #| (el, prop, value) => {
  #|   el.style.setProperty(prop, value)
  #| }

///|
/// Toggles a CSS class; `on=true` adds, `on=false` removes.
#borrow(self, name)
pub extern "js" fn Element::toggle_class(
  self : Self,
  name : String,
  on : Bool,
) -> Unit =
  #| (el, name, on) => {
  #|   el.classList.toggle(name, on)
  #| }

///|
/// Creates an element (raw extern + nullish wrapper, see document.mbt).
#borrow(self, tag)
pub extern "js" fn Document::create_element_raw(
  self : Self,
  tag : String,
) -> Element =
  #| (doc, tag) => doc.createElement(tag)

///|
pub fn Document::create_element(self : Self, tag : String) -> Element? {
  let el = self.create_element_raw(tag)
  if element_is_nullish(el) {
    None
  } else {
    Some(el)
  }
}

///|
#borrow(parent, child)
pub extern "js" fn Element::append_child(
  parent : Element,
  child : Element,
) -> Unit =
  #| (parent, child) => parent.appendChild(child)

///|
#borrow(self, name, value)
pub extern "js" fn Element::set_attribute(
  self : Self,
  name : String,
  value : String,
) -> Unit =
  #| (el, name, value) => el.setAttribute(name, value)

///|
#borrow(self, text)
pub extern "js" fn Element::set_text_content(
  self : Self,
  text : String,
) -> Unit =
  #| (el, text) => {
  #|   el.textContent = text
  #| }

///|
/// The canvas element itself is an `Element` container for programmatic
/// card creation (bench).
#borrow(self, child)
pub extern "js" fn HtmlCanvasElement::append_child(
  self : Self,
  child : Element,
) -> Unit =
  #| (c, child) => c.appendChild(child)

///|
/// `performance.now()` in milliseconds — benchmark timing.
pub extern "js" fn perf_now() -> Double = "() => performance.now()"

///|
/// Runs `f` after `ms` milliseconds (browser timer) — selftest scheduling.
#borrow(f)
pub extern "js" fn set_timeout(ms : Int32, f : () -> Unit) -> Unit =
  #| (ms, f) => setTimeout(f, ms)

///|
/// Integer query parameter `?name=...` from the page URL (0 when absent) —
/// lets benchmark pages take configuration without extra FFI.
#borrow(name)
pub extern "js" fn js_int_param(name : String) -> Int32 =
  #| (name) => {
  #|   const v = parseInt(new URLSearchParams(location.search).get(name) ?? '0')
  #|   return Number.isFinite(v) ? v : 0
  #| }

///|
/// A string query parameter (`""` when absent) — demos use it for
/// `?backend=overlay`-style switches.
pub extern "js" fn js_string_param(name : String) -> String =
  #| (name) => new URLSearchParams(location.search).get(name) ?? ''

///|
/// Pointer tracking on an arbitrary host element (the DOM-overlay host):
/// `pointerdown` comes from the host, while move/up listen on the document so
/// a drag survives leaving the box. Coordinates are CSS pixels relative to the
/// host border box — the same space the overlay runs in.
#borrow(self, on_down, on_move, on_up)
pub extern "js" fn Element::track_pointer(
  self : Self,
  on_down : (Double, Double, Int32) -> Unit,
  on_move : (Double, Double) -> Unit,
  on_up : (Double, Double) -> Unit,
) -> Unit =
  #| (host, on_down, on_move, on_up) => {
  #|   const rel = (e) => {
  #|     const r = host.getBoundingClientRect()
  #|     return [e.clientX - r.left, e.clientY - r.top]
  #|   }
  #|   host.addEventListener('pointerdown', (e) => {
  #|     const [x, y] = rel(e)
  #|     on_down(x, y, e.button)
  #|   })
  #|   document.addEventListener('pointermove', (e) => {
  #|     const [x, y] = rel(e)
  #|     on_move(x, y)
  #|   })
  #|   document.addEventListener('pointerup', (e) => {
  #|     const [x, y] = rel(e)
  #|     on_up(x, y)
  #|   })
  #| }

///|
/// Computed style value for a property (`""` when absent) — acceptance checks
/// use it to confirm the overlay applied a `clip-path`.
#borrow(self, prop)
pub extern "js" fn Element::computed_style(
  self : Self,
  prop : String,
) -> String =
  #| (el, prop) => getComputedStyle(el).getPropertyValue(prop) ?? ''

///|
/// Click handler on any element (toolbar buttons in the demos).
#borrow(self, f)
pub extern "js" fn Element::set_onclick(self : Self, f : () -> Unit) -> Unit =
  #| (el, f) => el.addEventListener('click', () => f())
