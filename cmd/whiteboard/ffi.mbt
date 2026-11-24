///|
/// Thin browser bridges the whiteboard needs on top of the driver: editing,
/// keyboard, handle drags, storage. The scene API itself stays in `stage`.
extern "js" fn focus_element(el : @driver.Element) -> Unit =
  #| (el) => {
  #|   const body = el.querySelector('.body') ?? el
  #|   body.focus()
  #|   const sel = window.getSelection()
  #|   if (sel && body.childNodes.length > 0) {
  #|     const r = document.createRange()
  #|     r.selectNodeContents(body)
  #|     r.collapse(false)
  #|     sel.removeAllRanges()
  #|     sel.addRange(r)
  #|   }
  #| }

///|
extern "js" fn set_editable(el : @driver.Element, on : Bool) -> Unit =
  #| (el, on) => {
  #|   const body = el.querySelector('.body')
  #|   if (body) body.setAttribute('contenteditable', on ? 'true' : 'false')
  #| }

///|
extern "js" fn read_body_text(el : @driver.Element) -> String =
  #| (el) => {
  #|   const body = el.querySelector('.body')
  #|   return body ? body.innerText : ''
  #| }

///|
extern "js" fn set_body_text(el : @driver.Element, text : String) -> Unit =
  #| (el, text) => {
  #|   const body = el.querySelector('.body')
  #|   if (body) body.innerText = text
  #| }

///|
extern "js" fn remove_element(el : @driver.Element) -> Unit =
  #| (el) => el.remove()

///|
extern "js" fn on_input(el : @driver.Element, cb : () -> Unit) -> Unit =
  #| (el, cb) => el.addEventListener('input', () => cb())

///|
extern "js" fn on_blur(el : @driver.Element, cb : () -> Unit) -> Unit =
  #| (el, cb) => el.addEventListener('focusout', () => setTimeout(cb, 0))

///|
extern "js" fn on_keydown(
  cb : (String, Bool, Bool, Bool, Bool) -> Unit,
) -> Unit =
  #| (cb) => {
  #|   window.addEventListener('keydown', (e) => {
  #|     const t = e.target
  #|     const editing = !!t && (t.isContentEditable || t.tagName === 'INPUT' || t.tagName === 'TEXTAREA')
  #|     if (!editing && [' ', 'Backspace', 'Delete'].includes(e.key)) e.preventDefault()
  #|     cb(e.key, e.metaKey || e.ctrlKey, e.shiftKey, e.altKey, editing)
  #|   })
  #| }

///|
extern "js" fn on_keyup(cb : (String) -> Unit) -> Unit =
  #| (cb) => window.addEventListener('keyup', (e) => cb(e.key))

///|
/// Handle drags start on the small overlay dots (outside the canvas) and
/// continue on the window, so the pointer can leave the dot.
extern "js" fn bind_handle(
  el : @driver.Element,
  canvas : @driver.HtmlCanvasElement,
  on_down : (Double, Double) -> Unit,
  on_move : (Double, Double) -> Unit,
  on_up : (Double, Double) -> Unit,
) -> Unit =
  #| (el, canvas, on_down, on_move, on_up) => {
  #|   el.addEventListener('pointerdown', (e) => {
  #|     e.preventDefault()
  #|     e.stopPropagation()
  #|     const r = canvas.getBoundingClientRect()
  #|     const at = (ev) => ({ x: ev.clientX - r.left, y: ev.clientY - r.top })
  #|     const p = at(e)
  #|     on_down(p.x, p.y)
  #|     const mv = (ev) => { const q = at(ev); on_move(q.x, q.y) }
  #|     const up = (ev) => {
  #|       const q = at(ev)
  #|       window.removeEventListener('pointermove', mv)
  #|       window.removeEventListener('pointerup', up)
  #|       on_up(q.x, q.y)
  #|     }
  #|     window.addEventListener('pointermove', mv)
  #|     window.addEventListener('pointerup', up)
  #|   })
  #| }

///|
extern "js" fn storage_set(key : String, value : String) -> Unit =
  #| (key, value) => {
  #|   try { localStorage.setItem(key, value) } catch (e) {}
  #| }

///|
extern "js" fn storage_get(key : String) -> String =
  #| (key) => {
  #|   try { return localStorage.getItem(key) ?? '' } catch (e) { return '' }
  #| }

///|
extern "js" fn js_round(x : Double) -> Double =
  #| (x) => Math.round(x)

///|
extern "js" fn dispatch_pointer(
  host : @driver.HtmlCanvasElement,
  kind : String,
  x : Double,
  y : Double,
  button : Int32,
) -> Unit =
  #| (host, kind, x, y, button) => {
  #|   const r = host.getBoundingClientRect()
  #|   host.dispatchEvent(new PointerEvent(kind, {
  #|     bubbles: true,
  #|     pointerId: 1,
  #|     button,
  #|     buttons: kind === 'pointerup' ? 0 : (button === 2 ? 2 : 1),
  #|     clientX: r.left + x,
  #|     clientY: r.top + y,
  #|   }))
  #| }

///|
extern "js" fn blur_active() -> Unit =
  #| () => {
  #|   const t = document.activeElement
  #|   if (t && t.blur) t.blur()
  #| }

///|
extern "js" fn dispatch_on(
  el : @driver.Element,
  kind : String,
  x : Double,
  y : Double,
) -> Unit =
  #| (el, kind, x, y) => el.dispatchEvent(new PointerEvent(kind, {
  #|   bubbles: true,
  #|   pointerId: 1,
  #|   button: 0,
  #|   buttons: kind === 'pointerup' ? 0 : 1,
  #|   clientX: x,
  #|   clientY: y,
  #| }))

///|
extern "js" fn dispatch_window(kind : String, x : Double, y : Double) -> Unit =
  #| (kind, x, y) => window.dispatchEvent(new PointerEvent(kind, {
  #|   bubbles: true,
  #|   pointerId: 1,
  #|   button: 0,
  #|   buttons: kind === 'pointerup' ? 0 : 1,
  #|   clientX: x,
  #|   clientY: y,
  #| }))

///|
extern "js" fn dispatch_wheel(
  host : @driver.HtmlCanvasElement,
  x : Double,
  y : Double,
  delta_y : Double,
) -> Unit =
  #| (host, x, y, deltaY) => {
  #|   const r = host.getBoundingClientRect()
  #|   host.dispatchEvent(new WheelEvent('wheel', {
  #|     bubbles: true,
  #|     cancelable: true,
  #|     deltaY,
  #|     clientX: r.left + x,
  #|     clientY: r.top + y,
  #|   }))
  #| }

///|
extern "js" fn on_resize(cb : () -> Unit) -> Unit =
  #| (cb) => window.addEventListener('resize', () => setTimeout(cb, 0))
