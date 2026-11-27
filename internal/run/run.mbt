///|
/// Pure helpers shared by the two runners (`stage` and `fallback`).
///
/// A runner is mostly side effects — Canvas2D calls, DOM writes, observers —
/// which a unit test cannot assert on without a browser. The decisions inside
/// it, however, are pure: which clips an element inherits, whether a query
/// point survives them, what alpha a subtree resolves to, which polygons a
/// nested clip produces. Those live here so they are testable on any target
/// and so the two runners cannot drift apart.
///
/// This package is `internal` on purpose: it is an implementation detail, not
/// public API.

///|
/// Clip stack entry: a clip rectangle plus the matrix mapping its local space
/// to canvas CSS pixels.
pub type Clip = (@geom.Mat3, @geom.Rect)

///|
/// Snapshot of the active clip stack, entries `1..=depth` in nesting order.
///
/// The runner stores the stack in a `Map` keyed by depth so `PushClip` /
/// `PopClip` are O(1); a snapshot copies the live entries for one element and
/// ignores depths that were popped. Missing depths are skipped rather than
/// treated as a zero-area clip, because a hole in the stack means "no clip was
/// recorded here", not "clip everything".
pub fn snapshot(stack : Map[Int32, Clip], depth : Int32) -> Array[Clip] {
  let out : Array[Clip] = []
  let mut i = 1
  while i <= depth {
    match stack.get(i) {
      Some(clip) => out.push(clip)
      None => ()
    }
    i += 1
  }
  out
}

///|
/// Whether `css` survives every inherited clip, inverse-mapping the point into
/// each clip's local rect.
///
/// A clip whose matrix cannot be inverted covers nothing: an element under a
/// degenerate transform has no addressable area, so it must not report a hit.
pub fn clips_allow(clips : Array[Clip], css : @geom.Vec2) -> Bool {
  for clip in clips {
    let (m, rect) = clip
    match m.inverse() {
      Some(inv) => if !rect.contains_point(inv.apply(css)) { return false }
      None => return false
    }
  }
  true
}

///|
/// Product of the active opacities, entries `1..=depth`.
///
/// This is the element's effective alpha: the plan pushes one `PushOpacity`
/// per faded group, and a nested fade multiplies rather than replaces.
pub fn opacity_product(stack : Map[Int32, Double], depth : Int32) -> Double {
  let mut alpha = 1.0
  let mut i = 1
  while i <= depth {
    match stack.get(i) {
      Some(value) => alpha = alpha * value
      None => ()
    }
    i += 1
  }
  alpha
}

///|
/// Whether an alpha differs from fully opaque by more than the runner's
/// epsilon, i.e. whether it is worth a `save`/`restore` pair around the draw.
pub fn is_faded(alpha : Double) -> Bool {
  (alpha - 1.0).abs() > 1.0e-9
}

///|
/// A CSS `clip-path` polygon string for one overlay card, from the clips it
/// inherits (each mapped into the card's local space by `m_elem`).
///
/// Returns a degenerate polygon when the intersection collapses, which hides
/// the card without requiring a separate `display` write.
pub fn clip_path_for(clips : Array[Clip], m_elem : @geom.Mat3) -> String {
  let poly = @geom.clip_polygon_in_space(clips, m_elem)
  if poly.length() < 3 {
    return "polygon(0px 0px, 0px 0px, 0px 0px)"
  }
  let mut out = "polygon("
  let mut i = 0
  for p in poly {
    if i > 0 {
      out += ", "
    }
    out += "\{p.x}px \{p.y}px"
    i += 1
  }
  out + ")"
}

///|
/// CSS `transform` string for the axis-aligned overlay draw: translate to the
/// destination origin, then scale the element's natural box onto it.
///
/// Zero natural dimensions fall back to a scale of 1 rather than dividing by
/// zero, so an element that has not been measured yet keeps a finite matrix.
pub fn translate_scale_transform(
  dest : @geom.Rect,
  natural : @geom.Size,
) -> String {
  let sx = if natural.width > 0.0 { dest.width / natural.width } else { 1.0 }
  let sy = if natural.height > 0.0 { dest.height / natural.height } else { 1.0 }
  "translate(\{dest.x}px, \{dest.y}px) scale(\{sx}, \{sy})"
}

///|
/// CSS `transform` string for a rotated/skewed overlay draw: the scene matrix
/// as `matrix(a, b, c, d, e, f)`, followed by the scale that maps the
/// element's natural box onto the scene size.
pub fn matrix_transform(
  m : @geom.Mat3,
  size : @geom.Size,
  natural : @geom.Size,
) -> String {
  let sx = if natural.width > 0.0 { size.width / natural.width } else { 1.0 }
  let sy = if natural.height > 0.0 { size.height / natural.height } else { 1.0 }
  "matrix(\{m.a}, \{m.b}, \{m.c}, \{m.d}, \{m.e}, \{m.f}) scale(\{sx}, \{sy})"
}

///|
/// The element transform matrix implied by an overlay axis-aligned draw, used
/// for hit geometry: destination origin plus the natural-to-dest scale.
pub fn element_matrix(dest : @geom.Rect, natural : @geom.Size) -> @geom.Mat3 {
  let sx = if natural.width > 0.0 { dest.width / natural.width } else { 1.0 }
  let sy = if natural.height > 0.0 { dest.height / natural.height } else { 1.0 }
  @geom.Mat3::translate(dest.x, dest.y).mul(@geom.Mat3::scale(sx, sy))
}
