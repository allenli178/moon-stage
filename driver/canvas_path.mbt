///|
/// Plain Canvas2D path FFI: build a path from move/line/curve/arc commands,
/// then stroke or fill it. These are ordinary Canvas2D methods (not the
/// HTML-in-Canvas additions), so they also drive the standalone `z0` edge
/// layer (`stage::PathLayer`) and the overlay band canvases.
///
/// Coordinates are canvas grid (device pixel) space: callers set the context
/// transform first, exactly like the element draw path.

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::move_to(
  self : Self,
  x : Double,
  y : Double,
) -> Unit =
  #| (ctx, x, y) => ctx.moveTo(x, y)

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::line_to(
  self : Self,
  x : Double,
  y : Double,
) -> Unit =
  #| (ctx, x, y) => ctx.lineTo(x, y)

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::bezier_curve_to(
  self : Self,
  c1x : Double,
  c1y : Double,
  c2x : Double,
  c2y : Double,
  x : Double,
  y : Double,
) -> Unit =
  #| (ctx, c1x, c1y, c2x, c2y, x, y) => ctx.bezierCurveTo(c1x, c1y, c2x, c2y, x, y)

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::quadratic_curve_to(
  self : Self,
  cx : Double,
  cy : Double,
  x : Double,
  y : Double,
) -> Unit =
  #| (ctx, cx, cy, x, y) => ctx.quadraticCurveTo(cx, cy, x, y)

///|
/// Appends a circular arc. `counterclockwise` is passed straight through, so
/// callers control sweep direction (favicon-style full circles use
/// `0 .. 2π` with `false`).
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::arc(
  self : Self,
  x : Double,
  y : Double,
  radius : Double,
  start_angle : Double,
  end_angle : Double,
  counterclockwise : Bool,
) -> Unit =
  #| (ctx, x, y, r, a0, a1, ccw) => ctx.arc(x, y, r, a0, a1, ccw)

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::close_path(self : Self) -> Unit =
  #| (ctx) => ctx.closePath()

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::stroke(self : Self) -> Unit =
  #| (ctx) => ctx.stroke()

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::fill(self : Self) -> Unit =
  #| (ctx) => ctx.fill()

///|
/// Sets the dash pattern. An EMPTY array means a solid line, which the
/// browser expresses as `setLineDash([])` — passing an empty `FixedArray`
/// here is deliberate and does not mean "omit the call", so the JS side
/// forwards the length as-is instead of relying on a nullable convention.
#borrow(self, segments)
pub extern "js" fn CanvasRenderingContext2D::set_line_dash(
  self : Self,
  segments : FixedArray[Double],
) -> Unit =
  #| (ctx, segments) => ctx.setLineDash(segments.length === 0 ? [] : Array.from(segments))

///|
#borrow(self)
pub extern "js" fn CanvasRenderingContext2D::set_line_dash_offset(
  self : Self,
  offset : Double,
) -> Unit =
  #| (ctx, offset) => {
  #|   ctx.lineDashOffset = offset
  #| }

///|
/// `"butt" | "round" | "square"`.
#borrow(self, cap)
pub extern "js" fn CanvasRenderingContext2D::set_line_cap(
  self : Self,
  cap : String,
) -> Unit =
  #| (ctx, cap) => {
  #|   ctx.lineCap = cap
  #| }

///|
/// `"miter" | "round" | "bevel"`.
#borrow(self, join)
pub extern "js" fn CanvasRenderingContext2D::set_line_join(
  self : Self,
  join : String,
) -> Unit =
  #| (ctx, join) => {
  #|   ctx.lineJoin = join
  #| }
