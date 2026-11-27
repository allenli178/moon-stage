///|
/// Tests for the pure decisions the two runners delegate to `internal/run`.
///
/// The runners themselves are Canvas2D/DOM side effects, so browser behaviour
/// is covered by `e2e/accept.mjs`. What is testable here is the logic that has
/// historically caused bugs: clip inheritance, alpha multiplication and the
/// CSS strings the overlay backend generates.

///|
fn clip_at(x : Double, y : Double, w : Double, h : Double) -> @run.Clip {
  (
    @geom.Mat3::identity(),
    @geom.Rect::border_box(origin={ x, y, }, size={ width: w, height: h, }),
  )
}

///|
test "snapshot: copies entries 1..=depth in nesting order" {
  let stack : Map[Int32, @run.Clip] = Map([])
  stack[1] = clip_at(0.0, 0.0, 10.0, 10.0)
  stack[2] = clip_at(2.0, 2.0, 5.0, 5.0)
  stack[3] = clip_at(3.0, 3.0, 1.0, 1.0)
  // Depth 2 means the third entry was popped; it must not leak in.
  let snapshot = @run.snapshot(stack, 2)
  assert_eq(snapshot.length(), 2)
  let (m0, r0) = snapshot[0]
  assert_true(m0.approx_eq(@geom.Mat3::identity()))
  assert_eq(r0.width, 10.0)
  let (_, r1) = snapshot[1]
  assert_eq(r1.x, 2.0)
}

///|
test "snapshot: depth 0 is empty and a gap is skipped, not treated as a clip" {
  let stack : Map[Int32, @run.Clip] = Map([])
  stack[2] = clip_at(0.0, 0.0, 10.0, 10.0)
  assert_eq(@run.snapshot(stack, 0).length(), 0)
  // Depth 1 recorded nothing (a hole). That means "no clip", not "clip all".
  assert_eq(@run.snapshot(stack, 1).length(), 0)
  assert_eq(@run.snapshot(stack, 2).length(), 1)
}

///|
test "clips_allow: a point must satisfy every nested clip" {
  let clips : Array[@run.Clip] = [
    clip_at(0.0, 0.0, 100.0, 100.0),
    clip_at(40.0, 40.0, 20.0, 20.0),
  ]
  // Inside both.
  assert_true(@run.clips_allow(clips, { x: 50.0, y: 50.0, }))
  // Inside the outer clip, outside the inner one.
  assert_false(@run.clips_allow(clips, { x: 10.0, y: 10.0, }))
  // Outside everything.
  assert_false(@run.clips_allow(clips, { x: 200.0, y: 200.0, }))
  // Edges are inclusive, matching `Rect::contains_point`.
  assert_true(@run.clips_allow(clips, { x: 40.0, y: 40.0, }))
  // No clips means nothing to filter.
  let empty : Array[@run.Clip] = []
  assert_true(@run.clips_allow(empty, { x: -1.0e9, y: 1.0e9, }))
}

///|
test "clips_allow: a point is inverse-mapped into the clip's own space" {
  // The clip rect is in local space; the matrix places it at (100, 0) and
  // scales it 2x, so the drawn clip covers canvas x in [100, 120].
  let m = @geom.Mat3::translate(100.0, 0.0).mul(@geom.Mat3::scale(2.0, 2.0))
  let clips : Array[@run.Clip] = [
    (
      m,
      @geom.Rect::border_box(origin={ x: 0.0, y: 0.0, }, size={
        width: 10.0,
        height: 10.0,
      }),
    ),
  ]
  assert_true(@run.clips_allow(clips, { x: 105.0, y: 5.0, }))
  assert_false(@run.clips_allow(clips, { x: 5.0, y: 5.0, }))
}

///|
test "clips_allow: a singular clip matrix rejects every point" {
  // Degenerate transform: the element has no addressable area, so it must not
  // report hits (rather than falling back to "unclipped").
  let singular = @geom.Mat3::scale(0.0, 1.0)
  let clips : Array[@run.Clip] = [
    (
      singular,
      @geom.Rect::border_box(origin={ x: 0.0, y: 0.0, }, size={
        width: 100.0,
        height: 100.0,
      }),
    ),
  ]
  assert_false(@run.clips_allow(clips, { x: 50.0, y: 50.0, }))
}

///|
test "opacity_product: nested fades multiply, and depth bounds the stack" {
  let stack : Map[Int32, Double] = Map([])
  stack[1] = 0.5
  stack[2] = 0.5
  stack[3] = 0.1
  assert_eq(@run.opacity_product(stack, 0), 1.0)
  assert_eq(@run.opacity_product(stack, 1), 0.5)
  assert_eq(@run.opacity_product(stack, 2), 0.25)
  // Entries above `depth` were popped and must not contribute.
  assert_eq(@run.opacity_product(stack, 2), 0.25)
  assert_true((@run.opacity_product(stack, 3) - 0.025).abs() < 1.0e-12)
}

///|
test "is_faded: ignores float noise around fully opaque" {
  assert_false(@run.is_faded(1.0))
  assert_false(@run.is_faded(1.0 + 1.0e-12))
  assert_true(@run.is_faded(0.5))
  assert_true(@run.is_faded(0.0))
}

///|
test "translate_scale_transform: maps the natural box onto the dest rect" {
  let dest = @geom.Rect::border_box(origin={ x: 30.0, y: 40.0, }, size={
    width: 200.0,
    height: 100.0,
  })
  let text = @run.translate_scale_transform(dest, {
    width: 100.0,
    height: 100.0,
  })
  assert_eq(text, "translate(30px, 40px) scale(2, 1)")
}

///|
test "translate_scale_transform: an unmeasured element keeps scale 1" {
  // Natural size 0 (not yet measured) must not divide by zero.
  let dest = @geom.Rect::border_box(origin={ x: 0.0, y: 0.0, }, size={
    width: 50.0,
    height: 50.0,
  })
  let text = @run.translate_scale_transform(dest, { width: 0.0, height: 0.0, })
  assert_eq(text, "translate(0px, 0px) scale(1, 1)")
}

///|
test "matrix_transform: emits the scene matrix then the natural-box scale" {
  // A translate keeps every matrix component a plain value (no signed zero),
  // so the exact string is stable to assert on.
  let m = @geom.Mat3::translate(5.0, 7.0)
  let text = @run.matrix_transform(m, { width: 20.0, height: 10.0, }, {
    width: 10.0,
    height: 10.0,
  })
  assert_eq(text, "matrix(1, 0, 0, 1, 5, 7) scale(2, 1)")
}

///|
test "matrix_transform: an unmeasured element keeps scale 1" {
  let m = @geom.Mat3::identity()
  let text = @run.matrix_transform(m, { width: 0.0, height: 0.0, }, {
    width: 0.0,
    height: 0.0,
  })
  assert_eq(text, "matrix(1, 0, 0, 1, 0, 0) scale(1, 1)")
}

///|
test "element_matrix: origin plus natural-to-dest scale, as used for hit geometry" {
  let dest = @geom.Rect::border_box(origin={ x: 10.0, y: 20.0, }, size={
    width: 40.0,
    height: 20.0,
  })
  let m = @run.element_matrix(dest, { width: 20.0, height: 10.0, })
  // The natural box corner (20, 10) lands on the dest far corner (50, 40).
  let corner = m.apply({ x: 20.0, y: 10.0, })
  assert_true(corner.approx_eq({ x: 50.0, y: 40.0, }))
  let origin = m.apply({ x: 0.0, y: 0.0, })
  assert_true(origin.approx_eq({ x: 10.0, y: 20.0, }))
}

///|
test "clip_path_for: empty clip list is total and collapses" {
  // `apply_clip` short-circuits `depth == 0` with `clip-path: none`, so this
  // input does not occur in practice; the function must still be total.
  let empty : Array[@run.Clip] = []
  let text = @run.clip_path_for(empty, @geom.Mat3::identity())
  assert_eq(text, "polygon(0px 0px, 0px 0px, 0px 0px)")
}

///|
test "clip_path_for: a singular element matrix collapses" {
  // `clip_polygon_in_space` cannot invert the element matrix, so there is no
  // addressable area to clip into.
  let clips : Array[@run.Clip] = [clip_at(0.0, 0.0, 100.0, 100.0)]
  let text = @run.clip_path_for(clips, @geom.Mat3::scale(0.0, 1.0))
  assert_eq(text, "polygon(0px 0px, 0px 0px, 0px 0px)")
}

///|
test "clip_path_for: a clip covering the element produces a polygon" {
  let clips : Array[@run.Clip] = [clip_at(0.0, 0.0, 100.0, 100.0)]
  let text = @run.clip_path_for(clips, @geom.Mat3::identity())
  assert_true(text.has_prefix("polygon("))
  assert_true(text.has_suffix(")"))
}

///|
test "clip_path_for: disjoint nested clips collapse to the degenerate polygon" {
  // A single clip is the raw quad (it is not intersected with the element
  // box); the collapse arises when two nested clips do not overlap. That hides
  // the card rather than painting a stray shape.
  let clips : Array[@run.Clip] = [
    clip_at(0.0, 0.0, 10.0, 10.0),
    clip_at(500.0, 500.0, 10.0, 10.0),
  ]
  let text = @run.clip_path_for(clips, @geom.Mat3::identity())
  assert_eq(text, "polygon(0px 0px, 0px 0px, 0px 0px)")
}
