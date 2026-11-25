///|
/// A rectangle in CSS pixel space, mirroring `DOMRectInit`
/// (`x`/`y` offset plus `width`/`height` extent).
#derive(Debug)
pub(all) struct Rect {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
pub fn Rect::new(
  x~ : Double,
  y~ : Double,
  width~ : Double,
  height~ : Double,
) -> Rect {
  { x, y, width, height, }
}

///|
/// The border-box rectangle of `size` with its top-left at `origin`.
pub fn Rect::border_box(origin~ : Vec2, size~ : Size) -> Rect {
  { x: origin.x, y: origin.y, width: size.width, height: size.height, }
}

///|
pub fn Rect::approx_eq(
  self : Self,
  other : Rect,
  eps~ : Double = 1.0e-9,
) -> Bool {
  (self.x - other.x).abs() <= eps &&
  (self.y - other.y).abs() <= eps &&
  (self.width - other.width).abs() <= eps &&
  (self.height - other.height).abs() <= eps
}

///|
/// Axis-aligned bounding box of `self` transformed by `m`. Used for the
/// axis-aligned fast path and for `dest_of` queries; rotated nodes are drawn
/// through `DrawElementTransformed` and hit-tested as quads.
pub fn Rect::transform_aabb(self : Self, m : Mat3) -> Rect {
  let p00 = m.apply({ x: self.x, y: self.y, })
  let p10 = m.apply({ x: self.x + self.width, y: self.y, })
  let p01 = m.apply({ x: self.x, y: self.y + self.height, })
  let p11 = m.apply({ x: self.x + self.width, y: self.y + self.height, })
  let min_x = p00.x.min(p10.x).min(p01.x).min(p11.x)
  let min_y = p00.y.min(p10.y).min(p01.y).min(p11.y)
  let max_x = p00.x.max(p10.x).max(p01.x).max(p11.x)
  let max_y = p00.y.max(p10.y).max(p01.y).max(p11.y)
  { x: min_x, y: min_y, width: max_x - min_x, height: max_y - min_y, }
}

///|
/// Scales all components by `k` — the CSS↔device conversion for dest rects
/// (a uniform positive factor commutes with AABB min/max).
pub fn Rect::scaled_by(self : Self, k : Double) -> Rect {
  {
    x: self.x * k,
    y: self.y * k,
    width: self.width * k,
    height: self.height * k,
  }
}

///|
/// `[x, y, width, height]` for FFI `DOMRectInit` boundaries (always 4
/// entries; the empty-array-means-omit convention is applied by callers).
pub fn Rect::to_fixed_array(self : Self) -> FixedArray[Double] {
  let out = FixedArray::make(4, 0.0)
  out[0] = self.x
  out[1] = self.y
  out[2] = self.width
  out[3] = self.height
  out
}

///|
/// Whether `p` lies inside `self`, edges inclusive. Shared by both stage
/// backends' hit testing and by the I6 coordinate check.
pub fn Rect::contains_point(self : Self, p : Vec2) -> Bool {
  p.x >= self.x &&
  p.x <= self.x + self.width &&
  p.y >= self.y &&
  p.y <= self.y + self.height
}

///|
/// Whether two rectangles overlap with positive area — touching edges and
/// zero-area rectangles do not count. Used by rubber-band selection.
pub fn Rect::intersects(self : Self, other : Rect) -> Bool {
  let overlap_w = (self.x + self.width).min(other.x + other.width) -
    self.x.max(other.x)
  let overlap_h = (self.y + self.height).min(other.y + other.height) -
    self.y.max(other.y)
  overlap_w > 0.0 && overlap_h > 0.0
}

///|
/// Overlap test that counts touching edges and zero-area rectangles, unlike
/// `intersects`. Viewport culling uses this: an element exactly filling the
/// viewport, or a zero-width spacer sitting on the boundary, must still be
/// painted.
pub fn Rect::intersects_inclusive(self : Self, other : Rect) -> Bool {
  let a_max_x = self.x + self.width
  let a_max_y = self.y + self.height
  let b_max_x = other.x + other.width
  let b_max_y = other.y + other.height
  !(a_max_x < other.x ||
  b_max_x < self.x ||
  a_max_y < other.y ||
  b_max_y < self.y)
}

///|
/// Optional-aware approximate equality, used when comparing plans that
/// carry optional clip rectangles.
pub fn Rect::opt_approx_eq(
  a : Rect?,
  b : Rect?,
  eps~ : Double = 1.0e-9,
) -> Bool {
  match (a, b) {
    (Some(a), Some(b)) => a.approx_eq(b, eps~)
    (None, None) => true
    (_, _) => false
  }
}
