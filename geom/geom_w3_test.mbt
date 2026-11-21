///|
test "W3: Rect::intersects semantics" {
  let base = @geom.Rect::new(x=10.0, y=10.0, width=20.0, height=20.0)
  // overlapping
  assert_true(
    base.intersects(@geom.Rect::new(x=25.0, y=25.0, width=10.0, height=10.0)),
  )
  // touching edges do not count
  assert_false(
    base.intersects(@geom.Rect::new(x=30.0, y=10.0, width=5.0, height=5.0)),
  )
  assert_false(
    base.intersects(@geom.Rect::new(x=10.0, y=30.0, width=5.0, height=5.0)),
  )
  // disjoint
  assert_false(
    base.intersects(@geom.Rect::new(x=100.0, y=100.0, width=1.0, height=1.0)),
  )
  // containing
  assert_true(
    base.intersects(@geom.Rect::new(x=0.0, y=0.0, width=100.0, height=100.0)),
  )
  // degenerate (zero-area) rects never intersect
  assert_false(
    base.intersects(@geom.Rect::new(x=15.0, y=15.0, width=0.0, height=5.0)),
  )
}
