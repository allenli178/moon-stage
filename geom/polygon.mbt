///|
/// Polygon helpers for clip groups: a clip is a rectangle in its group's local
/// space, which becomes a quad once ancestor transforms (including rotation)
/// are applied. Overlay cards need the clip expressed in element-local space,
/// so nested clips are intersected with Sutherland-Hodgman.

///|
/// Signed area (y-down: positive for the corner order produced by
/// `Rect::to_quad` and by orientation-preserving matrices).
pub fn polygon_area(poly : Array[Vec2]) -> Double {
  let n = poly.length()
  if n < 3 {
    return 0.0
  }
  let mut sum = 0.0
  let mut i = 0
  while i < n {
    let a = poly[i]
    let b = poly[(i + 1) % n]
    sum += a.x * b.y - b.x * a.y
    i += 1
  }
  sum / 2.0
}

///|
/// The four corners of `rect` transformed by `m`, in the corner order
/// `top-left, top-right, bottom-right, bottom-left`.
pub fn Rect::to_quad(self : Self, m : Mat3) -> Array[Vec2] {
  [
    m.apply({ x: self.x, y: self.y, }),
    m.apply({ x: self.x + self.width, y: self.y, }),
    m.apply({ x: self.x + self.width, y: self.y + self.height, }),
    m.apply({ x: self.x, y: self.y + self.height, }),
  ]
}

///|
fn edge_side(p : Vec2, q : Vec2, x : Vec2) -> Double {
  (q.x - p.x) * (x.y - p.y) - (q.y - p.y) * (x.x - p.x)
}

///|
fn edge_intersection(p : Vec2, q : Vec2, a : Vec2, b : Vec2) -> Vec2 {
  let sp = edge_side(a, b, p)
  let sq = edge_side(a, b, q)
  let t = if sp - sq == 0.0 { 0.0 } else { sp / (sp - sq) }
  { x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t, }
}

///|
/// Sutherland-Hodgman step: keep the part of `poly` left of `a -> b`.
fn clip_halfplane(poly : Array[Vec2], a : Vec2, b : Vec2) -> Array[Vec2] {
  let out : Array[Vec2] = []
  let n = poly.length()
  if n == 0 {
    return out
  }
  let mut i = 0
  while i < n {
    let cur = poly[i]
    let prev = poly[(i + n - 1) % n]
    let cur_in = edge_side(a, b, cur) >= 0.0
    let prev_in = edge_side(a, b, prev) >= 0.0
    if cur_in {
      if !prev_in {
        out.push(edge_intersection(prev, cur, a, b))
      }
      out.push(cur)
    } else if prev_in {
      out.push(edge_intersection(prev, cur, a, b))
    }
    i += 1
  }
  out
}

///|
/// Intersects a convex polygon with a convex quad (typically a transformed
/// clip rect). Returns an empty array when nothing overlaps.
pub fn clip_polygon_by_quad(
  poly : Array[Vec2],
  quad : Array[Vec2],
) -> Array[Vec2] {
  if poly.length() < 3 || quad.length() < 3 {
    return []
  }
  let mut clip = quad
  if polygon_area(clip) < 0.0 {
    // Mirrored transform: reverse so "left of every edge" is the inside.
    let reversed : Array[Vec2] = []
    let mut i = clip.length() - 1
    while i >= 0 {
      reversed.push(clip[i])
      i -= 1
    }
    clip = reversed
  }
  let mut current = poly
  let n = clip.length()
  let mut i = 0
  while i < n {
    current = clip_halfplane(current, clip[i], clip[(i + 1) % n])
    if current.length() == 0 {
      return current
    }
    i += 1
  }
  current
}

///|
/// The inherited clip region of `clips`, expressed in the coordinate space
/// mapped by `m_elem` (typically an element's local box). Empty when the stack
/// is empty or nothing survives.
pub fn clip_polygon_in_space(
  clips : Array[(Mat3, Rect)],
  m_elem : Mat3,
) -> Array[Vec2] {
  if clips.length() == 0 {
    return []
  }
  match m_elem.inverse() {
    None => []
    Some(inv) => {
      let mut poly : Array[Vec2] = []
      let mut first = true
      for clip in clips {
        let (m, rect) = clip
        let quad : Array[Vec2] = []
        for p in rect.to_quad(m) {
          quad.push(inv.apply(p))
        }
        if first {
          poly = quad
          first = false
        } else {
          poly = clip_polygon_by_quad(poly, quad)
        }
      }
      poly
    }
  }
}

///|
/// Axis-aligned bounds of a polygon; `None` when it has no points.
pub fn polygon_bounds(poly : Array[Vec2]) -> Rect? {
  if poly.length() == 0 {
    return None
  }
  let mut min_x = poly[0].x
  let mut min_y = poly[0].y
  let mut max_x = poly[0].x
  let mut max_y = poly[0].y
  for p in poly {
    min_x = min_x.min(p.x)
    min_y = min_y.min(p.y)
    max_x = max_x.max(p.x)
    max_y = max_y.max(p.y)
  }
  Some(Rect::new(x=min_x, y=min_y, width=max_x - min_x, height=max_y - min_y))
}
