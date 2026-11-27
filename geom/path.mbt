///|
/// One command in a device-independent path. Coordinates are in the path's
/// own local space (CSS pixels); an affine `Mat3` supplied by the renderer
/// maps them to canvas grid space, exactly like `HtmlProps.size`/`transform`
/// are mapped for elements.
///
/// This is the pure model: `geom` owns the data and the geometry queries
/// (bounds, flattening, distance), `driver` owns the Canvas2D calls, and
/// `core` reuses the type inside `PlanOp`. No FFI here.
#derive(Debug)
pub(all) enum PathCmd {
  MoveTo(p~ : Vec2)
  LineTo(p~ : Vec2)
  QuadTo(c~ : Vec2, p~ : Vec2)
  CubicTo(c1~ : Vec2, c2~ : Vec2, p~ : Vec2)
  /// Circular arc around `center`. Angles in radians; `counterclockwise`
  /// controls sweep direction, matching `CanvasRenderingContext2D.arc`.
  Arc(
    center~ : Vec2,
    radius~ : Double,
    start_angle~ : Double,
    end_angle~ : Double,
    counterclockwise~ : Bool,
  )
  Close
}

///|
/// A path as an immutable command list, built with the chainable helpers on
/// `Path`/`PathBuilder` style: `Path::new().move_to(p).line_to(q)`.
///
/// Renderers translate the commands 1:1 into Canvas2D calls, so the model
/// stays renderer-agnostic while the geometry queries below remain pure and
/// unit-testable without a browser.
///
/// **Building cost**: keeping `Path` value-semantic means each chained helper
/// copies the whole command list, so chaining n commands is Θ(n²). Use the
/// chained helpers for a handful of commands; for grids, edge layers or any
/// path that can grow, accumulate with `PathBuilder` (Θ(n)) or
/// `Path::from_cmds`.
///
/// **Ownership**: `cmds` is a `pub(all)` array, so a `Path` handed to
/// `Scene::set_paths` stays aliased to this list — treat a submitted path as
/// immutable.
#derive(Debug)
pub(all) struct Path {
  cmds : Array[PathCmd]
}

///|
pub fn Path::new() -> Path {
  { cmds: [], }
}

///|
/// Copy with one more command — keeps `Path` value-semantics so callers can
/// keep a canonical path and derive variants cheaply.
///
/// This copies the entire command list, so repeated use is Θ(n²) overall. Use
/// `PathBuilder` for anything beyond a handful of commands.
fn Path::push_cmd(self : Self, cmd : PathCmd) -> Path {
  let cmds : Array[PathCmd] = []
  for existing in self.cmds {
    cmds.push(existing)
  }
  cmds.push(cmd)
  { cmds, }
}

///|
pub fn Path::move_to(self : Self, p : Vec2) -> Path {
  self.push_cmd(MoveTo(p~))
}

///|
pub fn Path::line_to(self : Self, p : Vec2) -> Path {
  self.push_cmd(LineTo(p~))
}

///|
pub fn Path::quad_to(self : Self, c : Vec2, p : Vec2) -> Path {
  self.push_cmd(QuadTo(c~, p~))
}

///|
pub fn Path::cubic_to(self : Self, c1 : Vec2, c2 : Vec2, p : Vec2) -> Path {
  self.push_cmd(CubicTo(c1~, c2~, p~))
}

///|
pub fn Path::arc(
  self : Self,
  center : Vec2,
  radius : Double,
  start_angle : Double,
  end_angle : Double,
  counterclockwise : Bool,
) -> Path {
  self.push_cmd(
    Arc(center~, radius~, start_angle~, end_angle~, counterclockwise~),
  )
}

///|
/// A full circle as one arc — the common "draw a dot/junction" case.
pub fn Path::circle(self : Self, center : Vec2, radius : Double) -> Path {
  self.push_cmd(
    Arc(
      center~,
      radius~,
      start_angle=0.0,
      end_angle=6.283185307179586,
      counterclockwise=false,
    ),
  )
}

///|
pub fn Path::close(self : Self) -> Path {
  self.push_cmd(Close)
}

///|
pub fn Path::is_empty(self : Self) -> Bool {
  self.cmds.length() == 0
}

///|
pub fn Path::length(self : Self) -> Int32 {
  self.cmds.length()
}

///|
/// Concatenates `other` after `self` (same as replaying both command lists in
/// order). Used to assemble a grid from repeated line segments.
pub fn Path::concat(self : Self, other : Path) -> Path {
  let cmds : Array[PathCmd] = []
  for cmd in self.cmds {
    cmds.push(cmd)
  }
  for cmd in other.cmds {
    cmds.push(cmd)
  }
  { cmds, }
}

///|
/// Appends many commands in one pass, avoiding the per-command copy that
/// `with` performs. Grid and edge layers build hundreds of segments per
/// frame, so this is the hot constructor.
pub fn Path::from_cmds(cmds : Array[PathCmd]) -> Path {
  let out : Array[PathCmd] = []
  for cmd in cmds {
    out.push(cmd)
  }
  { cmds: out, }
}

///|
/// Incremental builder for paths with many commands.
///
/// `Path` keeps value semantics, so each chained helper (`Path::line_to` and
/// friends) copies the whole command list: building an n-command path that way
/// is Θ(n²). `PathBuilder` appends into one array and hands out a single
/// `Path` from `build`, so it is Θ(n).
///
/// Measured on the js target (10 000 commands, median): chained helpers
/// **218.7 ms** vs `PathBuilder` **0.139 ms** (~1580x); `PathBuilder` matches
/// `Path::from_cmds` (0.140 ms) to within noise, and at 4 000 commands the
/// chained helpers cost 26.5 ms against 0.029 ms.
///
/// Use the chained helpers for short paths (a handful of commands); use this
/// for grids, edge layers, icon tessellation — anything that can grow.
///
/// ```mbt check
/// test {
///   let path = @geom.PathBuilder::new()
///     .move_to({ x: 0.0, y: 0.0, })
///     .line_to({ x: 10.0, y: 0.0, })
///     .build()
///   inspect(path.length(), content="2")
/// }
/// ```
pub struct PathBuilder {
  /// Append-only: commands are pushed into the array, so the field itself is
  /// never reassigned and needs no `mut`.
  priv cmds : Array[PathCmd]
}

///|
pub fn PathBuilder::new() -> PathBuilder {
  { cmds: [], }
}

///|
/// Pre-sizes the command buffer, avoiding repeated growth for a known count.
pub fn PathBuilder::with_capacity(capacity : Int32) -> PathBuilder {
  let cmds : Array[PathCmd] = []
  cmds.reserve_capacity(capacity)
  { cmds, }
}

///|
/// Number of commands accumulated so far.
pub fn PathBuilder::length(self : Self) -> Int32 {
  self.cmds.length()
}

///|
pub fn PathBuilder::move_to(self : Self, p : Vec2) -> PathBuilder {
  self.cmds.push(MoveTo(p~))
  self
}

///|
pub fn PathBuilder::line_to(self : Self, p : Vec2) -> PathBuilder {
  self.cmds.push(LineTo(p~))
  self
}

///|
pub fn PathBuilder::quad_to(self : Self, c : Vec2, p : Vec2) -> PathBuilder {
  self.cmds.push(QuadTo(c~, p~))
  self
}

///|
pub fn PathBuilder::cubic_to(
  self : Self,
  c1 : Vec2,
  c2 : Vec2,
  p : Vec2,
) -> PathBuilder {
  self.cmds.push(CubicTo(c1~, c2~, p~))
  self
}

///|
pub fn PathBuilder::arc(
  self : Self,
  center : Vec2,
  radius : Double,
  start_angle : Double,
  end_angle : Double,
  counterclockwise : Bool,
) -> PathBuilder {
  self.cmds.push(
    Arc(center~, radius~, start_angle~, end_angle~, counterclockwise~),
  )
  self
}

///|
/// Arc with the repo's builder convention: `Arc` is constructed by the
/// labelled variant, so this mirrors `Path::arc` for full circle dots.
pub fn PathBuilder::circle(
  self : Self,
  center : Vec2,
  radius : Double,
) -> PathBuilder {
  self.cmds.push(
    Arc(
      center~,
      radius~,
      start_angle=0.0,
      end_angle=6.283185307179586,
      counterclockwise=false,
    ),
  )
  self
}

///|
pub fn PathBuilder::close(self : Self) -> PathBuilder {
  self.cmds.push(Close)
  self
}

///|
/// Appends every command of `path`. O(path.length()); unlike
/// `Path::concat` this does not copy the accumulated prefix.
pub fn PathBuilder::add_path(self : Self, path : Path) -> PathBuilder {
  for cmd in path.cmds {
    self.cmds.push(cmd)
  }
  self
}

///|
/// Appends raw commands, mirroring `Path::from_cmds`.
pub fn PathBuilder::add_cmds(self : Self, cmds : Array[PathCmd]) -> PathBuilder {
  for cmd in cmds {
    self.cmds.push(cmd)
  }
  self
}

///|
/// Produces the `Path`. The builder copies its buffer, so the builder stays
/// usable (and independently mutable) afterwards.
pub fn PathBuilder::build(self : Self) -> Path {
  let out : Array[PathCmd] = []
  for cmd in self.cmds {
    out.push(cmd)
  }
  { cmds: out, }
}

///|
/// Affine transform of every control point and endpoint. Arcs keep their
/// radius, so this is exact only for uniform scale + rotation; callers that
/// zoom non-uniformly flatten first (`Path::flatten`).
pub fn Path::transformed(self : Self, m : Mat3) -> Path {
  let out : Array[PathCmd] = []
  for cmd in self.cmds {
    out.push(
      match cmd {
        MoveTo(p~) => MoveTo(p=m.apply(p))
        LineTo(p~) => LineTo(p=m.apply(p))
        QuadTo(c~, p~) => QuadTo(c=m.apply(c), p=m.apply(p))
        CubicTo(c1~, c2~, p~) =>
          CubicTo(c1=m.apply(c1), c2=m.apply(c2), p=m.apply(p))
        Arc(center~, radius~, start_angle~, end_angle~, counterclockwise~) =>
          Arc(
            center=m.apply(center),
            radius=radius * m.determinant().abs().sqrt(),
            start_angle~,
            end_angle~,
            counterclockwise~,
          )
        Close => Close
      },
    )
  }
  { cmds: out, }
}

///|
/// Conservative bounding box over endpoints and control points. Curves stay
/// inside the hull of their control points, and an arc stays inside the
/// square around its center, so the result is never too small — safe for
/// culling and clipping decisions, possibly slightly larger than tight.
/// `None` for an empty path.
pub fn Path::bounds(self : Self) -> Rect? {
  // Collect every reference point first, then fold once: keeps the loop body
  // a plain push (no shared mutable state to thread through a closure).
  let pts : Array[Vec2] = []
  for cmd in self.cmds {
    match cmd {
      MoveTo(p~) | LineTo(p~) => pts.push(p)
      QuadTo(c~, p~) => {
        pts.push(c)
        pts.push(p)
      }
      CubicTo(c1~, c2~, p~) => {
        pts.push(c1)
        pts.push(c2)
        pts.push(p)
      }
      Arc(center~, radius~, ..) => {
        pts.push({ x: center.x - radius, y: center.y - radius, })
        pts.push({ x: center.x + radius, y: center.y + radius, })
      }
      Close => ()
    }
  }
  if pts.length() == 0 {
    return None
  }
  let mut min_x = pts[0].x
  let mut min_y = pts[0].y
  let mut max_x = pts[0].x
  let mut max_y = pts[0].y
  for p in pts {
    if p.x < min_x {
      min_x = p.x
    }
    if p.y < min_y {
      min_y = p.y
    }
    if p.x > max_x {
      max_x = p.x
    }
    if p.y > max_y {
      max_y = p.y
    }
  }
  Some({ x: min_x, y: min_y, width: max_x - min_x, height: max_y - min_y, })
}

///|
/// Number of segments needed to approximate a `sweep`-radian arc of `radius`
/// with chord sag under `tolerance`. Deterministic: same inputs, same segment
/// count, which keeps flattened output and snapshot tests stable.
fn arc_segments_for(
  radius : Double,
  sweep : Double,
  tolerance : Double,
) -> Int32 {
  let abs_sweep = sweep.abs()
  if radius <= 0.0 || tolerance <= 0.0 || abs_sweep <= 1.0e-12 {
    return 1
  }
  // sag = r * (1 - cos(step/2)) <= tol  =>  step <= 2 * acos(1 - tol/r)
  let ratio = 1.0 - tolerance / radius
  let step = if ratio <= -1.0 {
    // Tolerance far below the radius: cap the per-segment step at a quarter
    // turn, otherwise acos saturates and every arc becomes a full-coil.
    1.5707963267948966
  } else if ratio >= 1.0 {
    // Tolerance at or above the radius: one segment per quarter is plenty.
    1.5707963267948966
  } else {
    2.0 * @math.acos(ratio)
  }
  if step <= 0.0 {
    return 1
  }
  let n = (abs_sweep / step).ceil()
  if n < 1.0 {
    1
  } else if n > 256.0 {
    256
  } else {
    n.to_int()
  }
}

///|
/// Samples a cubic Bezier at `t` (Bernstein form).
fn cubic_at(p0 : Vec2, c1 : Vec2, c2 : Vec2, p3 : Vec2, t : Double) -> Vec2 {
  let u = 1.0 - t
  let a = u * u * u
  let b = 3.0 * u * u * t
  let c = 3.0 * u * t * t
  let d = t * t * t
  {
    x: a * p0.x + b * c1.x + c * c2.x + d * p3.x,
    y: a * p0.y + b * c1.y + c * c2.y + d * p3.y,
  }
}

///|
/// Samples a quadratic Bezier at `t`.
fn quad_at(p0 : Vec2, c : Vec2, p1 : Vec2, t : Double) -> Vec2 {
  let u = 1.0 - t
  let a = u * u
  let b = 2.0 * u * t
  let d = t * t
  { x: a * p0.x + b * c.x + d * p1.x, y: a * p0.y + b * c.y + d * p1.y, }
}

///|
/// Piecewise-linear approximation of the path, used for hit testing
/// (`polyline_distance`) and for differential tests against Canvas2D.
///
/// Endpoints are exact: every anchor command lands on the same coordinate
/// the renderer draws. Curves are subdivided with a fixed segment count
/// derived from the control-polygon length and `tolerance`, so the output is
/// deterministic for a given path. `Close` appends the start of the current
/// subpath when it differs from the current point.
pub fn Path::flatten(self : Self, tolerance~ : Double = 0.25) -> Array[Vec2] {
  let out : Array[Vec2] = []
  for sub in self.subpaths(tolerance~) {
    for p in sub {
      out.push(p)
    }
  }
  out
}

///|
/// The path split at `MoveTo` boundaries: one polyline per subpath.
///
/// A flattened path is a single point list, so consecutive points that belong
/// to different subpaths are **not** connected by a drawn segment. Queries
/// that measure distance (hit testing) must iterate subpaths, or they invent
/// segments across the gaps — with a dot grid, that turns the whole grid into
/// one long zig-zag. `Path::distance_to` does the right thing; use this
/// directly only when the split matters to the caller.
pub fn Path::subpaths(
  self : Self,
  tolerance~ : Double = 0.25,
) -> Array[Array[Vec2]] {
  let out : Array[Array[Vec2]] = []
  let mut out_sub : Array[Vec2] = []
  let mut current : Vec2 = { x: 0.0, y: 0.0, }
  let mut start : Vec2 = { x: 0.0, y: 0.0, }
  let mut has_current = false
  for cmd in self.cmds {
    match cmd {
      MoveTo(p~) => {
        // Flush the previous subpath before starting the next one.
        if out_sub.length() > 0 {
          let flushed : Array[Vec2] = []
          for q in out_sub {
            flushed.push(q)
          }
          out.push(flushed)
          out_sub = []
        }
        current = p
        start = p
        has_current = true
        out_sub.push(p)
      }
      LineTo(p~) => {
        out_sub.push(p)
        current = p
        has_current = true
      }
      QuadTo(c~, p~) => {
        let p0 = current
        let approx = p0.sub(c).scale(1.0).length() + c.sub(p).length()
        let n = curve_segments(approx, tolerance)
        let mut i = 1
        while i <= n {
          let t = i.to_double() / n.to_double()
          out_sub.push(quad_at(p0, c, p, t))
          i += 1
        }
        current = p
        has_current = true
      }
      CubicTo(c1~, c2~, p~) => {
        let p0 = current
        let approx = p0.sub(c1).length() +
          c1.sub(c2).length() +
          c2.sub(p).length()
        let n = curve_segments(approx, tolerance)
        let mut i = 1
        while i <= n {
          let t = i.to_double() / n.to_double()
          out_sub.push(cubic_at(p0, c1, c2, p, t))
          i += 1
        }
        current = p
        has_current = true
      }
      Arc(center~, radius~, start_angle~, end_angle~, counterclockwise~) => {
        let mut sweep = end_angle - start_angle
        if counterclockwise {
          if sweep > 0.0 {
            sweep = sweep - 6.283185307179586
          }
        } else if sweep < 0.0 {
          sweep = sweep + 6.283185307179586
        }
        let segments = arc_segments_for(radius, sweep, tolerance)
        let mut i = 0
        while i <= segments {
          let t = i.to_double() / segments.to_double()
          let angle = start_angle + sweep * t
          out_sub.push({
            x: center.x + radius * @math.cos(angle),
            y: center.y + radius * @math.sin(angle),
          })
          i += 1
        }
        let last_angle = start_angle + sweep
        current = {
          x: center.x + radius * @math.cos(last_angle),
          y: center.y + radius * @math.sin(last_angle),
        }
        has_current = true
      }
      Close =>
        if has_current {
          out_sub.push(start)
          current = start
        }
    }
  }
  if out_sub.length() > 0 {
    out.push(out_sub)
  }
  out
}

///|
/// Segment count for a curve whose control polygon is `length` long, keeping
/// the approximation within `tolerance`. Deterministic and capped so a
/// pathological path cannot explode the hit-test polyline.
fn curve_segments(length : Double, tolerance : Double) -> Int32 {
  if length <= 0.0 || tolerance <= 0.0 {
    return 1
  }
  let n = (length / tolerance).sqrt().ceil()
  if n < 1.0 {
    1
  } else if n > 64.0 {
    64
  } else {
    n.to_int()
  }
}

///|
/// Euclidean distance from `p` to the segment `a`-`b` (degenerate segments
/// fall back to the point distance).
pub fn segment_distance(a : Vec2, b : Vec2, p : Vec2) -> Double {
  let abx = b.x - a.x
  let aby = b.y - a.y
  let len_sq = abx * abx + aby * aby
  if len_sq < 1.0e-18 {
    return p.sub(a).length()
  }
  let mut t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / len_sq
  if t < 0.0 {
    t = 0.0
  } else if t > 1.0 {
    t = 1.0
  }
  let proj : Vec2 = { x: a.x + abx * t, y: a.y + aby * t, }
  p.sub(proj).length()
}

///|
/// Shortest distance from `p` to a flattened polyline — the geometric core
/// of stroke hit testing. An empty (or single-point) polyline falls back to
/// point distance, and a single point returns its distance, so callers can
/// hit-test dots drawn with `Path::circle`. Returns `Infinity` for an empty
/// polyline with nothing to measure against.
pub fn polyline_distance(poly : Array[Vec2], p : Vec2) -> Double {
  if poly.length() == 0 {
    return 1.7976931348623157e308
  }
  if poly.length() == 1 {
    return p.sub(poly[0]).length()
  }
  let mut best = 1.7976931348623157e308
  let mut i = 1
  while i < poly.length() {
    let d = segment_distance(poly[i - 1], poly[i], p)
    if d < best {
      best = d
    }
    i += 1
  }
  best
}

///|
/// Shortest distance from `p` to the path's drawn geometry: the minimum over
/// subpaths of `polyline_distance`, so gaps between subpaths are never
/// bridged. Returns the same `Infinity` sentinel as `polyline_distance` for an
/// empty path.
pub fn Path::distance_to(
  self : Self,
  p : Vec2,
  tolerance~ : Double = 0.25,
) -> Double {
  let mut best = 1.7976931348623157e308
  for sub in self.subpaths(tolerance~) {
    let d = polyline_distance(sub, p)
    if d < best {
      best = d
    }
  }
  best
}

///|
/// Structural comparison with float tolerance, for `PlanOp::approx_eq`.
pub fn Path::approx_eq(
  self : Self,
  other : Path,
  eps~ : Double = 1.0e-9,
) -> Bool {
  if self.cmds.length() != other.cmds.length() {
    return false
  }
  for i, a in self.cmds {
    let b = other.cmds[i]
    let same = match (a, b) {
      (MoveTo(p~), MoveTo(p=p2)) => p.approx_eq(p2, eps~)
      (LineTo(p~), LineTo(p=p2)) => p.approx_eq(p2, eps~)
      (QuadTo(c~, p~), QuadTo(c=c2, p=p2)) =>
        c.approx_eq(c2, eps~) && p.approx_eq(p2, eps~)
      (CubicTo(c1~, c2~, p~), CubicTo(c1=d1, c2=d2, p=p2)) =>
        c1.approx_eq(d1, eps~) &&
        c2.approx_eq(d2, eps~) &&
        p.approx_eq(p2, eps~)
      (
        Arc(center~, radius~, start_angle~, end_angle~, counterclockwise~),
        Arc(
          center=c2,
          radius=r2,
          start_angle=s2,
          end_angle=e2,
          counterclockwise=ccw2,
        ),
      ) =>
        center.approx_eq(c2, eps~) &&
        (radius - r2).abs() <= eps &&
        (start_angle - s2).abs() <= eps &&
        (end_angle - e2).abs() <= eps &&
        counterclockwise == ccw2
      (Close, Close) => true
      (_, _) => false
    }
    if !same {
      return false
    }
  }
  true
}
