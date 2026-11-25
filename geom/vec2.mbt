///|
/// A 2D point/vector in CSS pixel space.
#derive(Debug)
pub(all) struct Vec2 {
  x : Double
  y : Double
}

///|
pub fn Vec2::new(x~ : Double, y~ : Double) -> Vec2 {
  { x, y, }
}

///|
pub fn Vec2::add(self : Self, other : Vec2) -> Vec2 {
  { x: self.x + other.x, y: self.y + other.y, }
}

///|
pub fn Vec2::sub(self : Self, other : Vec2) -> Vec2 {
  { x: self.x - other.x, y: self.y - other.y, }
}

///|
pub fn Vec2::scale(self : Self, k : Double) -> Vec2 {
  { x: self.x * k, y: self.y * k, }
}

///|
/// Linear interpolation between `self` and `other` at `t` in `[0, 1]`.
pub fn Vec2::lerp(self : Self, other : Vec2, t : Double) -> Vec2 {
  self.add(other.sub(self).scale(t))
}

///|
/// Euclidean length (`|v|`).
pub fn Vec2::length(self : Self) -> Double {
  (self.x * self.x + self.y * self.y).sqrt()
}

///|
pub fn Vec2::approx_eq(
  self : Self,
  other : Vec2,
  eps~ : Double = 1.0e-9,
) -> Bool {
  (self.x - other.x).abs() <= eps && (self.y - other.y).abs() <= eps
}
