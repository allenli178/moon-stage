///|
/// 2D affine transform stored in DOMMatrix layout:
///
/// ```text
/// | a c e |
/// | b d f |
/// | 0 0 1 |
/// ```
///
/// Column-vector convention: `Mat3::mul(self, other)` applies `other` first,
/// then `self`, so scene-graph composition is `parent.mul(child)`.
#derive(Debug)
pub(all) struct Mat3 {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
pub fn Mat3::identity() -> Mat3 {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0, }
}

///|
pub fn Mat3::translate(tx : Double, ty : Double) -> Mat3 {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: tx, f: ty, }
}

///|
pub fn Mat3::scale(sx : Double, sy : Double) -> Mat3 {
  { a: sx, b: 0.0, c: 0.0, d: sy, e: 0.0, f: 0.0, }
}

///|
/// Clockwise-positive rotation (CSS/DOMMatrix convention, y-axis down).
pub fn Mat3::rotate(theta : Double) -> Mat3 {
  let s = @math.sin(theta)
  let c = @math.cos(theta)
  { a: c, b: s, c: -s, d: c, e: 0.0, f: 0.0, }
}

///|
/// Shear matrix with `x' = x + k * y`, determinant 1. Useful for generating
/// invertible test matrices without trigonometric precision pitfalls.
pub fn Mat3::shear(k : Double) -> Mat3 {
  { a: 1.0, b: 0.0, c: k, d: 1.0, e: 0.0, f: 0.0, }
}

///|
/// Standard matrix product `self * other` (apply `other` first, then `self`).
pub fn Mat3::mul(self : Self, other : Mat3) -> Mat3 {
  {
    a: self.a * other.a + self.c * other.b,
    b: self.b * other.a + self.d * other.b,
    c: self.a * other.c + self.c * other.d,
    d: self.b * other.c + self.d * other.d,
    e: self.a * other.e + self.c * other.f + self.e,
    f: self.b * other.e + self.d * other.f + self.f,
  }
}

///|
/// Applies the transform to a point.
pub fn Mat3::apply(self : Self, p : Vec2) -> Vec2 {
  {
    x: self.a * p.x + self.c * p.y + self.e,
    y: self.b * p.x + self.d * p.y + self.f,
  }
}

///|
pub fn Mat3::determinant(self : Self) -> Double {
  self.a * self.d - self.b * self.c
}

///|
/// Affine inverse; `None` when the linear part is near-singular.
pub fn Mat3::inverse(self : Self) -> Mat3? {
  let det = self.determinant()
  if det.abs() < 1.0e-12 {
    None
  } else {
    Some({
      a: self.d / det,
      b: -self.b / det,
      c: -self.c / det,
      d: self.a / det,
      e: (self.c * self.f - self.d * self.e) / det,
      f: (self.b * self.e - self.a * self.f) / det,
    })
  }
}

///|
pub fn Mat3::approx_eq(
  self : Self,
  other : Mat3,
  eps~ : Double = 1.0e-9,
) -> Bool {
  (self.a - other.a).abs() <= eps &&
  (self.b - other.b).abs() <= eps &&
  (self.c - other.c).abs() <= eps &&
  (self.d - other.d).abs() <= eps &&
  (self.e - other.e).abs() <= eps &&
  (self.f - other.f).abs() <= eps
}

///|
/// DOMMatrix 2D components as `[a, b, c, d, e, f]` for FFI boundaries.
pub fn Mat3::to_fixed_array(self : Self) -> FixedArray[Double] {
  let out = FixedArray::make(6, 0.0)
  out[0] = self.a
  out[1] = self.b
  out[2] = self.c
  out[3] = self.d
  out[4] = self.e
  out[5] = self.f
  out
}

///|
/// Optional-aware approximate equality for plans that carry optional
/// `canvasTransform`s.
pub fn Mat3::opt_approx_eq(
  a : Mat3?,
  b : Mat3?,
  eps~ : Double = 1.0e-9,
) -> Bool {
  match (a, b) {
    (Some(a), Some(b)) => a.approx_eq(b, eps~)
    (None, None) => true
    (_, _) => false
  }
}

///|
/// Whether the linear part is axis-aligned (`b ≈ c ≈ 0`): translation and
/// scale only, no rotation or shear. Only these transforms let the border-box
/// AABB double as the drawn quad, which is what the 2D draw fast path needs.
pub fn Mat3::is_axis_aligned(self : Self, eps~ : Double = 1.0e-9) -> Bool {
  self.b.abs() <= eps && self.c.abs() <= eps
}

///|
/// Conjugates `inner` by a point: `translate(anchor) * inner * translate(-anchor)`.
/// For a scale this zooms around `anchor` — the building block for
/// zoom-at-cursor cameras.
pub fn Mat3::around_point(anchor : Vec2, inner : Mat3) -> Mat3 {
  Mat3::translate(anchor.x, anchor.y)
  .mul(inner)
  .mul(Mat3::translate(-anchor.x, -anchor.y))
}
