///|
/// A CSS pixel size (border-box dimensions of a drawable element).
#derive(Debug)
pub(all) struct Size {
  width : Double
  height : Double
}

///|
pub fn Size::new(width~ : Double, height~ : Double) -> Size {
  { width, height, }
}

///|
pub fn Size::approx_eq(
  self : Self,
  other : Size,
  eps~ : Double = 1.0e-9,
) -> Bool {
  (self.width - other.width).abs() <= eps &&
  (self.height - other.height).abs() <= eps
}
