///|
test "translate then scale composes in child-first order" {
  let m = @geom.Mat3::translate(3.0, 4.0).mul(@geom.Mat3::scale(2.0, 2.0))
  let p = m.apply({ x: 1.0, y: 1.0, })
  assert_true(p.approx_eq({ x: 5.0, y: 6.0, }))
}

///|
test "rotate(pi/2) maps x-axis to y-axis" {
  let m = @geom.Mat3::rotate(@math.PI * 0.5)
  let p = m.apply({ x: 1.0, y: 0.0, })
  assert_true(p.approx_eq({ x: 0.0, y: 1.0, }, eps=1.0e-12))
}

///|
test "transform_aabb of unit rect rotated by pi/4" {
  let r = @geom.Rect::new(x=0.0, y=0.0, width=1.0, height=1.0)
  let aabb = r.transform_aabb(@geom.Mat3::rotate(@math.PI * 0.25))
  // corners map to (0,0), (±√2/2, √2/2), (0, √2)
  let s = 2.0.sqrt() * 0.5
  assert_true(
    aabb.approx_eq(
      @geom.Rect::new(x=-s, y=0.0, width=s * 2.0, height=s * 2.0),
      eps=1.0e-12,
    ),
  )
}

///|
test "transform_aabb with translation only is exact" {
  let r = @geom.Rect::new(x=10.0, y=20.0, width=50.0, height=30.0)
  let out = r.transform_aabb(@geom.Mat3::translate(100.0, 200.0))
  assert_true(
    out.approx_eq(@geom.Rect::new(x=110.0, y=220.0, width=50.0, height=30.0)),
  )
}

///|
test "inverse of translate-scale is its exact algebraic inverse" {
  let m = @geom.Mat3::translate(3.0, 4.0).mul(@geom.Mat3::scale(2.0, 0.5))
  guard m.inverse() is Some(inv) else { fail("translate-scale is invertible") }
  let p = inv.apply(m.apply({ x: 7.0, y: -2.0, }))
  assert_true(p.approx_eq({ x: 7.0, y: -2.0, }, eps=1.0e-12))
}

///|
test "inverse returns None for singular matrix" {
  let m = @geom.Mat3::scale(1.0, 0.0)
  assert_true(m.inverse() is None)
}

///|
test "to_fixed_array emits DOMMatrix order" {
  let m : @geom.Mat3 = { a: 1.0, b: 2.0, c: 3.0, d: 4.0, e: 5.0, f: 6.0, }
  let arr = m.to_fixed_array()
  assert_eq(arr.length(), 6)
  assert_eq(arr[0], 1.0)
  assert_eq(arr[5], 6.0)
}

///|
test "Rect::border_box places size at origin" {
  let r = @geom.Rect::border_box(origin={ x: 4.0, y: 8.0, }, size={
    width: 50.0,
    height: 30.0,
  })
  assert_true(
    r.approx_eq(@geom.Rect::new(x=4.0, y=8.0, width=50.0, height=30.0)),
  )
}

///|
test "Rect::contains_point is edge-inclusive and excludes just-outside" {
  let r = @geom.Rect::new(x=10.0, y=20.0, width=50.0, height=30.0)
  assert_true(r.contains_point({ x: 10.0, y: 20.0, }))
  assert_true(r.contains_point({ x: 60.0, y: 50.0, }))
  assert_true(r.contains_point({ x: 35.0, y: 35.0, }))
  assert_false(r.contains_point({ x: 9.999, y: 35.0, }))
  assert_false(r.contains_point({ x: 60.001, y: 35.0, }))
  assert_false(r.contains_point({ x: 35.0, y: 50.001, }))
}

///|
test "Mat3::is_axis_aligned accepts translate/scale and rejects rotation/shear" {
  assert_true(@geom.Mat3::translate(3.0, 4.0).is_axis_aligned())
  assert_true(@geom.Mat3::scale(2.0, 0.5).is_axis_aligned())
  assert_false(@geom.Mat3::rotate(0.5).is_axis_aligned())
  assert_false(@geom.Mat3::shear(0.25).is_axis_aligned())
  assert_false(
    @geom.Mat3::translate(1.0, 2.0)
    .mul(@geom.Mat3::rotate(1.0))
    .is_axis_aligned(),
  )
}

///|
test "Mat3::around_point keeps the anchor fixed under scaling" {
  let p : @geom.Vec2 = { x: 5.0, y: 5.0, }
  let m = @geom.Mat3::around_point(p, @geom.Mat3::scale(2.0, 3.0))
  assert_true(m.apply({ x: 5.0, y: 5.0, }).approx_eq(p))
  assert_true(m.apply({ x: 6.0, y: 5.0, }).approx_eq({ x: 7.0, y: 5.0, }))
}

///|
test "polygon_area and Rect::to_quad agree for an axis-aligned rect" {
  let quad = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=5.0).to_quad(
    @geom.Mat3::identity(),
  )
  assert_eq(quad.length(), 4)
  assert_true((@geom.polygon_area(quad) - 50.0).abs() <= 1.0e-9)
}

///|
test "clip_polygon_by_quad intersects overlapping rects" {
  let subject = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=10.0).to_quad(
    @geom.Mat3::identity(),
  )
  let clip = @geom.Rect::new(x=5.0, y=0.0, width=10.0, height=10.0).to_quad(
    @geom.Mat3::identity(),
  )
  let out = @geom.clip_polygon_by_quad(subject, clip)
  assert_true((@geom.polygon_area(out) - 50.0).abs() <= 1.0e-9)
  for p in out {
    assert_true(p.x >= 5.0 - 1.0e-9 && p.x <= 10.0 + 1.0e-9)
  }
}

///|
test "clip_polygon_by_quad handles rotated and disjoint quads" {
  let subject = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=10.0).to_quad(
    @geom.Mat3::identity(),
  )
  // 45-degree rotated square around the centre: area stays 100, corners move.
  let rotated = @geom.Rect::new(x=-5.0, y=-5.0, width=10.0, height=10.0).to_quad(
    @geom.Mat3::translate(5.0, 5.0).mul(@geom.Mat3::rotate(0.7853981633974483)),
  )
  let out = @geom.clip_polygon_by_quad(subject, rotated)
  assert_true(@geom.polygon_area(out) > 50.0)
  assert_true(@geom.polygon_area(out) <= 100.0 + 1.0e-6)
  let far = @geom.Rect::new(x=100.0, y=100.0, width=10.0, height=10.0).to_quad(
    @geom.Mat3::identity(),
  )
  assert_eq(@geom.clip_polygon_by_quad(subject, far).length(), 0)
}

///|
test "clip_polygon_in_space maps a clip into element space" {
  let clips : Array[(@geom.Mat3, @geom.Rect)] = [
    (
      @geom.Mat3::translate(40.0, 40.0),
      @geom.Rect::new(x=0.0, y=0.0, width=120.0, height=80.0),
    ),
  ]
  let m_elem = @geom.Mat3::translate(40.0, 40.0)
  let poly = @geom.clip_polygon_in_space(clips, m_elem)
  guard @geom.polygon_bounds(poly) is Some(bounds) else {
    fail("clip polygon has bounds")
  }
  assert_true(
    bounds.approx_eq(@geom.Rect::new(x=0.0, y=0.0, width=120.0, height=80.0)),
  )
  assert_eq(@geom.clip_polygon_in_space([], m_elem).length(), 0)
}

///|
test "clip_polygon_in_space intersects nested clips" {
  let clips : Array[(@geom.Mat3, @geom.Rect)] = [
    (
      @geom.Mat3::translate(10.0, 10.0),
      @geom.Rect::new(x=0.0, y=0.0, width=100.0, height=100.0),
    ),
    (
      @geom.Mat3::translate(50.0, 10.0),
      @geom.Rect::new(x=0.0, y=0.0, width=100.0, height=100.0),
    ),
  ]
  let poly = @geom.clip_polygon_in_space(clips, @geom.Mat3::identity())
  guard @geom.polygon_bounds(poly) is Some(bounds) else {
    fail("nested clip has bounds")
  }
  assert_true(
    bounds.approx_eq(@geom.Rect::new(x=50.0, y=10.0, width=60.0, height=100.0)),
  )
}

///|
test "intersects_inclusive counts touching edges and zero-area rects" {
  let a = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=10.0)
  // Edge-touching on the right: `intersects` says no, culling must say yes.
  let touching = @geom.Rect::new(x=10.0, y=0.0, width=10.0, height=10.0)
  assert_false(a.intersects(touching))
  assert_true(a.intersects_inclusive(touching))
  // A zero-width spacer sitting on the boundary still counts as present.
  let zero = @geom.Rect::new(x=10.0, y=5.0, width=0.0, height=0.0)
  assert_true(a.intersects_inclusive(zero))
  // Fully separated rects are excluded by both.
  let far = @geom.Rect::new(x=20.0, y=0.0, width=5.0, height=5.0)
  assert_false(a.intersects_inclusive(far))
  // Containment still counts.
  let inside = @geom.Rect::new(x=2.0, y=2.0, width=3.0, height=3.0)
  assert_true(a.intersects_inclusive(inside))
  // Touching from the other side (left/top) too.
  let before = @geom.Rect::new(x=-10.0, y=-10.0, width=10.0, height=10.0)
  assert_true(a.intersects_inclusive(before))
}

///|
test "Size::new and approx_eq honour eps" {
  let s = @geom.Size::new(width=200.0, height=80.0)
  assert_eq(s.width, 200.0)
  assert_eq(s.height, 80.0)
  assert_true(s.approx_eq(@geom.Size::new(width=200.0, height=80.0)))
  // Within the default eps (1e-9): equal, but not bit-identical.
  assert_true(s.approx_eq(@geom.Size::new(width=200.0 + 1.0e-12, height=80.0)))
  // A difference larger than eps is a different size...
  assert_false(s.approx_eq(@geom.Size::new(width=200.0, height=80.5)))
  // ...unless the caller widens eps.
  assert_true(s.approx_eq(@geom.Size::new(width=200.0, height=80.5), eps=1.0))
  // Height alone is enough to separate two sizes.
  assert_false(s.approx_eq(@geom.Size::new(width=200.0, height=80.0 + 1.0e-6)))
}

///|
test "Rect::to_fixed_array emits DOMRectInit order" {
  let arr = @geom.Rect::new(x=1.5, y=-2.0, width=30.0, height=40.0).to_fixed_array()
  assert_eq(arr.length(), 4)
  assert_eq(arr[0], 1.5)
  assert_eq(arr[1], -2.0)
  assert_eq(arr[2], 30.0)
  assert_eq(arr[3], 40.0)
}

///|
test "opt_approx_eq distinguishes None, Some and mismatched presence" {
  let r = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=20.0)
  let same = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=20.0)
  assert_true(@geom.Rect::opt_approx_eq(Some(r), Some(same)))
  assert_true(@geom.Rect::opt_approx_eq(None, None))
  // Presence must match: a rect is never equal to its absence.
  assert_false(@geom.Rect::opt_approx_eq(Some(r), None))
  assert_false(@geom.Rect::opt_approx_eq(None, Some(r)))
  // Both present but different values.
  let moved = @geom.Rect::new(x=1.0, y=0.0, width=10.0, height=20.0)
  assert_false(@geom.Rect::opt_approx_eq(Some(r), Some(moved)))
  // eps applies through the optional wrapper.
  let nudged = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=20.5)
  assert_false(@geom.Rect::opt_approx_eq(Some(r), Some(nudged)))
  assert_true(@geom.Rect::opt_approx_eq(Some(r), Some(nudged), eps=1.0))

  let m = @geom.Mat3::translate(3.0, 4.0)
  assert_true(@geom.Mat3::opt_approx_eq(Some(m), Some(m)))
  assert_true(@geom.Mat3::opt_approx_eq(None, None))
  assert_false(@geom.Mat3::opt_approx_eq(Some(m), None))
  assert_false(@geom.Mat3::opt_approx_eq(None, Some(m)))
  let other = @geom.Mat3::translate(3.0, 9.0)
  assert_false(@geom.Mat3::opt_approx_eq(Some(m), Some(other)))
}
