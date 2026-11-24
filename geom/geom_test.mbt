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
