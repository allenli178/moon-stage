///|
/// Path model: construction, conservative bounds, deterministic flattening and
/// polyline distance (the geometric core of stroke hit testing).

///|
test "path: empty path has no bounds and no length" {
  let p = @geom.Path::new()
  assert_true(p.is_empty())
  assert_eq(p.length(), 0)
  assert_true(p.bounds() is None)
  assert_eq(p.flatten().length(), 0)
}

///|
test "path: single line segment bounds and flatten endpoints" {
  let p = @geom.Path::new()
    .move_to({ x: 10.0, y: 20.0, })
    .line_to({ x: 40.0, y: 60.0, })
  assert_eq(p.length(), 2)
  match p.bounds() {
    Some(r) =>
      assert_true(
        r.approx_eq(@geom.Rect::new(x=10.0, y=20.0, width=30.0, height=40.0)),
      )
    None => fail("expected bounds")
  }
  let poly = p.flatten()
  assert_eq(poly.length(), 2)
  // Anchors land exactly where the renderer draws them.
  assert_true(poly[0].approx_eq({ x: 10.0, y: 20.0, }))
  assert_true(poly[1].approx_eq({ x: 40.0, y: 60.0, }))
}

///|
test "path: curve bounds are conservative (control points included)" {
  // A cubic bulging far above its endpoints: the endpoints alone span
  // y 100..100, but the control points pull the hull up to y=0.
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 100.0, })
    .cubic_to({ x: 0.0, y: 0.0, }, { x: 100.0, y: 0.0, }, {
      x: 100.0,
      y: 100.0,
    })
  match p.bounds() {
    Some(r) => {
      assert_true(r.y <= 0.0)
      assert_true(r.height >= 100.0)
      assert_true(r.x <= 0.0)
      assert_true(r.x + r.width >= 100.0)
    }
    None => fail("expected bounds")
  }
}

///|
test "path: quadratic control point widens bounds" {
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .quad_to({ x: 50.0, y: -30.0, }, { x: 100.0, y: 0.0, })
  match p.bounds() {
    Some(r) => {
      assert_true(r.y <= -30.0)
      assert_true(r.width >= 100.0)
    }
    None => fail("expected bounds")
  }
}

///|
test "path: arc bounds cover the full circle box" {
  let p = @geom.Path::new().circle({ x: 50.0, y: 50.0, }, 20.0)
  match p.bounds() {
    Some(r) =>
      assert_true(
        r.approx_eq(@geom.Rect::new(x=30.0, y=30.0, width=40.0, height=40.0)),
      )
    None => fail("expected bounds")
  }
}

///|
test "path: flatten is deterministic for the same input" {
  let build = () => {
    @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .cubic_to({ x: 10.0, y: 40.0, }, { x: 90.0, y: 40.0, }, {
      x: 100.0,
      y: 0.0,
    })
  }

  let a = build().flatten()
  let b = build().flatten()
  assert_eq(a.length(), b.length())
  for i, pt in a {
    assert_true(pt.approx_eq(b[i]))
  }
}

///|
test "path: flatten curve starts and ends on the anchors" {
  let p = @geom.Path::new()
    .move_to({ x: 5.0, y: 7.0, })
    .quad_to({ x: 30.0, y: -20.0, }, { x: 60.0, y: 7.0, })
  let poly = p.flatten()
  assert_true(poly.length() > 2)
  assert_true(poly[0].approx_eq({ x: 5.0, y: 7.0, }))
  let last = poly[poly.length() - 1]
  assert_true(last.approx_eq({ x: 60.0, y: 7.0, }))
}

///|
test "path: tolerance controls curve segment count monotonically" {
  let build = () => {
    @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .cubic_to({ x: 0.0, y: 100.0, }, { x: 100.0, y: 100.0, }, {
      x: 100.0,
      y: 0.0,
    })
  }

  let coarse = build().flatten(tolerance=8.0).length()
  let fine = build().flatten(tolerance=0.5).length()
  assert_true(fine > coarse)
}

///|
test "path: close appends the subpath start" {
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
    .line_to({ x: 10.0, y: 10.0, })
    .close()
  let poly = p.flatten()
  assert_eq(poly.length(), 4)
  assert_true(poly[3].approx_eq({ x: 0.0, y: 0.0, }))
}

///|
test "path: transformed applies the matrix to anchors" {
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
    .transformed(@geom.Mat3::translate(5.0, 7.0))
  let poly = p.flatten()
  assert_true(poly[0].approx_eq({ x: 5.0, y: 7.0, }))
  assert_true(poly[1].approx_eq({ x: 15.0, y: 7.0, }))
}

///|
test "segment_distance: point projects onto the segment interior" {
  let a : @geom.Vec2 = { x: 0.0, y: 0.0, }
  let b : @geom.Vec2 = { x: 10.0, y: 0.0, }
  assert_eq(@geom.segment_distance(a, b, { x: 5.0, y: 3.0, }), 3.0)
}

///|
test "segment_distance: clamped at both endpoints" {
  let a : @geom.Vec2 = { x: 0.0, y: 0.0, }
  let b : @geom.Vec2 = { x: 10.0, y: 0.0, }
  // Beyond the far end: distance to b, not to the infinite line.
  assert_eq(@geom.segment_distance(a, b, { x: 14.0, y: 3.0, }), 5.0)
  // Before the near end: distance to a.
  assert_eq(@geom.segment_distance(a, b, { x: -3.0, y: 4.0, }), 5.0)
}

///|
test "segment_distance: degenerate segment is point distance" {
  let a : @geom.Vec2 = { x: 2.0, y: 2.0, }
  assert_eq(@geom.segment_distance(a, a, { x: 2.0, y: 5.0, }), 3.0)
}

///|
test "polyline_distance: nearest segment wins" {
  let poly : Array[@geom.Vec2] = [
    { x: 0.0, y: 0.0, },
    { x: 10.0, y: 0.0, },
    { x: 10.0, y: 10.0, },
  ]
  // Closer to the second segment than the first.
  assert_eq(@geom.polyline_distance(poly, { x: 8.0, y: 5.0, }), 2.0)
}

///|
test "polyline_distance: empty and single-point inputs" {
  let empty : Array[@geom.Vec2] = []
  assert_true(@geom.polyline_distance(empty, { x: 0.0, y: 0.0, }) > 1.0e300)
  let one : Array[@geom.Vec2] = [{ x: 3.0, y: 4.0, }]
  assert_eq(@geom.polyline_distance(one, { x: 0.0, y: 0.0, }), 5.0)
}

///|
test "path: approx_eq is structural and tolerance-aware" {
  let a = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 10.0, })
  let b = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 10.0000000001, })
  // Default eps is 1e-9, so a 1e-10 wobble still compares equal…
  assert_true(a.approx_eq(b))
  // …but a stricter eps sees it.
  assert_false(a.approx_eq(b, eps=1.0e-12))

  // Different command kinds are never equal, even with matching points.
  let line = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 1.0, y: 1.0, })
  let quad = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .quad_to({ x: 1.0, y: 1.0, }, { x: 1.0, y: 1.0, })
  assert_false(line.approx_eq(quad))
}

///|
test "path: concat replays both command lists in order" {
  let a = @geom.Path::new().move_to({ x: 0.0, y: 0.0, })
  let b = @geom.Path::new().line_to({ x: 5.0, y: 5.0, })
  let joined = a.concat(b)
  assert_eq(joined.length(), 2)
  // Declared type breaks the `a.from_cmds` method-call ambiguity the checker
  // would otherwise resolve against the receiver.
  let expected : @geom.Path = @geom.Path::from_cmds([
    @geom.MoveTo(p={ x: 0.0, y: 0.0, }),
    @geom.LineTo(p={ x: 5.0, y: 5.0, }),
  ])
  assert_true(joined.approx_eq(expected))
}

///|
test "path: from_cmds copies the input array" {
  let cmds : Array[@geom.PathCmd] = [
    @geom.MoveTo(p={ x: 0.0, y: 0.0, }),
    @geom.LineTo(p={ x: 1.0, y: 0.0, }),
  ]
  let p = @geom.Path::from_cmds(cmds)
  cmds.push(@geom.Close)
  // The path was built from a copy, so later mutation must not leak in.
  assert_eq(p.length(), 2)
}

///|
test "path: circle flatten is closed and vertex count scales with radius" {
  let small = @geom.Path::new().circle({ x: 0.0, y: 0.0, }, 2.0).flatten()
  let large = @geom.Path::new().circle({ x: 0.0, y: 0.0, }, 200.0).flatten()
  assert_true(large.length() > small.length())
  // First and last samples sit at angle 0 and 2π: the same point.
  let first = large[0]
  let last = large[large.length() - 1]
  assert_true(first.approx_eq(last, eps=1.0e-9))
  assert_true(first.approx_eq({ x: 200.0, y: 0.0, }, eps=1.0e-9))
}

///|
test "path: counterclockwise arc sweeps the other way" {
  let cw = @geom.Path::new()
    .arc({ x: 0.0, y: 0.0, }, 10.0, 0.0, 1.5707963267948966, false)
    .flatten()
  let ccw = @geom.Path::new()
    .arc({ x: 0.0, y: 0.0, }, 10.0, 0.0, 1.5707963267948966, true)
    .flatten()
  // Canvas2D always terminates at `end_angle`; only the travelled path differs
  // (clockwise takes the short +π/2 hop, counterclockwise wraps the long way).
  assert_true(cw[cw.length() - 1].approx_eq({ x: 0.0, y: 10.0, }, eps=1.0e-6))
  assert_true(ccw[ccw.length() - 1].approx_eq({ x: 0.0, y: 10.0, }, eps=1.0e-6))
  // The midpoints are on opposite sides: +π/4 vs -3π/4.
  let cw_mid = cw[cw.length() / 2]
  let ccw_mid = ccw[ccw.length() / 2]
  assert_true(cw_mid.x > 0.0)
  assert_true(cw_mid.y > 0.0)
  assert_true(ccw_mid.x < 0.0)
  assert_true(ccw_mid.y < 0.0)
  // The long way round needs more samples.
  assert_true(ccw.length() > cw.length())
}

///|
test "path: transformed scales arc radius by the determinant" {
  let p = @geom.Path::new()
    .circle({ x: 0.0, y: 0.0, }, 10.0)
    .transformed(@geom.Mat3::scale(2.0, 2.0))
  match p.bounds() {
    Some(r) => {
      // radius 10 scaled by 2 -> extent 40 in each direction
      assert_eq(r.width, 40.0)
      assert_eq(r.height, 40.0)
    }
    None => fail("expected bounds")
  }
}

///|
test "path: flatten of a fan of edges keeps every curve separate" {
  // Regression guard for the demo's edge fan: curves that share a source must
  // still be independent polylines, and each must reach its own target.
  let boxes : Array[(Double, Double, Double, Double)] = [
    (40.0, 60.0, 152.0, 57.0),
    (320.0, 40.0, 152.0, 57.0),
    (320.0, 180.0, 152.0, 57.0),
    (600.0, 110.0, 152.0, 57.0),
  ]
  let ends : Array[@geom.Vec2] = []
  for pair in [(0, 1), (0, 2), (1, 3), (2, 3)] {
    let a = boxes[pair.0]
    let b = boxes[pair.1]
    let x0 = a.0 + a.2
    let y0 = a.1 + a.3 / 2.0
    let x1 = b.0
    let y1 = b.1 + b.3 / 2.0
    let dx = ((x1 - x0).abs() * 0.5).max(40.0)
    let poly = @geom.Path::new()
      .move_to({ x: x0, y: y0, })
      .cubic_to({ x: x0 + dx, y: y0, }, { x: x1 - dx, y: y1, }, {
        x: x1,
        y: y1,
      })
      .flatten()
    ends.push(poly[poly.length() - 1])
  }
  assert_eq(ends.length(), 4)
  // Each edge terminates on its target's left edge, mid-height.
  assert_true(ends[0].approx_eq({ x: 320.0, y: 68.5, }))
  assert_true(ends[1].approx_eq({ x: 320.0, y: 208.5, }))
  assert_true(ends[2].approx_eq({ x: 600.0, y: 138.5, }))
  assert_true(ends[3].approx_eq({ x: 600.0, y: 138.5, }))
}

///|
test "path: subpaths split at MoveTo and close the previous one" {
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
    .move_to({ x: 20.0, y: 0.0, })
    .line_to({ x: 30.0, y: 0.0, })
  let subs = p.subpaths()
  assert_eq(subs.length(), 2)
  assert_eq(subs[0].length(), 2)
  assert_eq(subs[1].length(), 2)
  assert_eq(subs[1][0].x, 20.0)
}

///|
test "path: flatten equals the concatenation of subpaths" {
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .cubic_to({ x: 10.0, y: 30.0, }, { x: 40.0, y: 30.0, }, { x: 50.0, y: 0.0, })
    .move_to({ x: 60.0, y: 0.0, })
    .line_to({ x: 70.0, y: 10.0, })
  let flat = p.flatten()
  let mut joined = 0
  for sub in p.subpaths() {
    joined += sub.length()
  }
  assert_eq(flat.length(), joined)
}

///|
test "distance_to: gaps between subpaths do not count as geometry" {
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 1.0, y: 0.0, })
    .move_to({ x: 24.0, y: 0.0, })
    .line_to({ x: 25.0, y: 0.0, })
  // 12px from either dash: the midpoint is on the joined-up line but not on
  // any drawn segment.
  assert_eq(p.distance_to({ x: 12.0, y: 0.0, }), 11.0)
  assert_eq(p.distance_to({ x: 0.5, y: 0.0, }), 0.0)
  assert_eq(@geom.Path::new().distance_to({ x: 0.0, y: 0.0, }) > 1.0e300, true)
}

///|
test "PathBuilder: matches the chained helpers command for command" {
  let chained = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
    .quad_to({ x: 15.0, y: 5.0, }, { x: 20.0, y: 0.0, })
    .cubic_to({ x: 25.0, y: -5.0, }, { x: 30.0, y: 5.0, }, { x: 35.0, y: 0.0, })
    .circle({ x: 40.0, y: 0.0, }, 2.0)
    .close()
  let built = @geom.PathBuilder::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
    .quad_to({ x: 15.0, y: 5.0, }, { x: 20.0, y: 0.0, })
    .cubic_to({ x: 25.0, y: -5.0, }, { x: 30.0, y: 5.0, }, { x: 35.0, y: 0.0, })
    .circle({ x: 40.0, y: 0.0, }, 2.0)
    .close()
    .build()
  assert_eq(built.length(), chained.length())
  assert_true(built.approx_eq(chained))
}

///|
test "PathBuilder: build copies, and the builder stays independently usable" {
  let builder = @geom.PathBuilder::new().move_to({ x: 0.0, y: 0.0, })
  let first = builder.build()
  assert_eq(first.length(), 1)
  // Extending the builder must not retroactively grow a path already produced.
  let _ = builder.line_to({ x: 10.0, y: 0.0, })
  assert_eq(first.length(), 1)
  assert_eq(builder.length(), 2)
  assert_eq(builder.build().length(), 2)
}

///|
test "PathBuilder: with_capacity and add_path/add_cmds keep one pass" {
  let head = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 1.0, y: 0.0, })
  let builder = @geom.PathBuilder::with_capacity(8)
    .add_path(head)
    .add_cmds([@geom.LineTo(p={ x: 2.0, y: 0.0, })])
  // add_path copies the source list, so mutating it later is not observed.
  let tail = @geom.Path::new().line_to({ x: 99.0, y: 0.0, })
  let _ = builder.add_path(tail)
  assert_eq(builder.length(), 4)
  assert_eq(builder.build().length(), 4)
  assert_eq(@geom.PathBuilder::new().build().length(), 0)
}

///|
test "PathBuilder: large paths stay linear (guards the O(n^2) chained helper)" {
  // 20 000 commands: the chained helpers would copy ~2e8 entries here. This
  // asserts the builder is usable at that size at all; the benchmark in
  // `cmd/bench` reports the actual numbers.
  let builder = @geom.PathBuilder::with_capacity(20000)
  let mut i = 0
  while i < 20000 {
    let _ = builder.line_to({ x: i.to_double(), y: 0.0, })
    i = i + 1
  }
  let path = builder.build()
  assert_eq(path.length(), 20000)
  // Geometry queries still work on the result.
  match path.bounds() {
    // Commands run from x=0 to x=19999, so the bounds span 19999.
    Some(box) => assert_true((box.width - 19999.0).abs() < 1.0e-9)
    None => fail("expected bounds")
  }
}

///|
test "PathBuilder::arc and circle record the Canvas2D arc arguments" {
  let center = @geom.Vec2::new(x=10.0, y=20.0)
  let built = @geom.PathBuilder::new()
    .move_to(center)
    .arc(center, 5.0, 0.0, 1.5, true)
    .circle(center, 3.0)
    .build()
  assert_eq(built.length(), 3)
  match built.cmds[1] {
    @geom.Arc(center=c, radius~, start_angle~, end_angle~, counterclockwise~) => {
      assert_true(c.approx_eq(center))
      assert_eq(radius, 5.0)
      assert_eq(start_angle, 0.0)
      assert_eq(end_angle, 1.5)
      assert_true(counterclockwise)
    }
    _ => fail("expected Arc")
  }
  // `circle` is a full turn clockwise from 0.
  match built.cmds[2] {
    @geom.Arc(radius~, start_angle~, end_angle~, counterclockwise~, ..) => {
      assert_eq(radius, 3.0)
      assert_eq(start_angle, 0.0)
      assert_true((end_angle - 6.283185307179586).abs() < 1.0e-12)
      assert_false(counterclockwise)
    }
    _ => fail("expected Arc")
  }
  // The chained `Path` helper must agree with the builder, command for command.
  let chained = @geom.Path::new().circle(center, 3.0)
  assert_true(
    built.cmds[2] is @geom.Arc(..) && chained.cmds[0] is @geom.Arc(..),
  )
  let rebuilt = @geom.Path::from_cmds([chained.cmds[0]])
  assert_true(rebuilt.approx_eq(@geom.Path::new().circle(center, 3.0)))
}

///|
test "Path::approx_eq compares every command kind structurally" {
  let base = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
    .quad_to({ x: 10.0, y: 5.0, }, { x: 0.0, y: 5.0, })
  assert_true(base.approx_eq(base))
  // Length is compared first.
  assert_false(base.approx_eq(base.line_to({ x: 1.0, y: 1.0, })))
  // Same length, different command kind at the same index.
  let swapped = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .quad_to({ x: 10.0, y: 5.0, }, { x: 10.0, y: 0.0, })
    .line_to({ x: 0.0, y: 5.0, })
  assert_false(base.approx_eq(swapped))
  // Same shape, different anchor.
  let nudged = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 1.0e-3, })
    .quad_to({ x: 10.0, y: 5.0, }, { x: 0.0, y: 5.0, })
  assert_false(base.approx_eq(nudged))
  // eps is honoured.
  assert_true(base.approx_eq(nudged, eps=1.0e-2))
  // Close commands compare by kind.
  let closed = base.close()
  assert_true(closed.approx_eq(base.close()))
  assert_false(closed.approx_eq(base))
  // Arcs compare center, radius, both angles and direction.
  let arc = @geom.Path::new().circle({ x: 0.0, y: 0.0, }, 2.0)
  assert_true(arc.approx_eq(@geom.Path::new().circle({ x: 0.0, y: 0.0, }, 2.0)))
  assert_false(
    arc.approx_eq(@geom.Path::new().circle({ x: 0.0, y: 0.0, }, 2.5)),
  )
  assert_false(
    arc.approx_eq(@geom.Path::new().circle({ x: 1.0, y: 0.0, }, 2.0)),
  )
  let ccw = @geom.Path::new().arc({ x: 0.0, y: 0.0, }, 2.0, 0.0, 1.0, true)
  let cw = @geom.Path::new().arc({ x: 0.0, y: 0.0, }, 2.0, 0.0, 1.0, false)
  assert_false(ccw.approx_eq(cw))
  assert_true(ccw.approx_eq(ccw))
}

///|
test "Path::transformed carries arc radius by the matrix scale" {
  let p = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .arc({ x: 0.0, y: 0.0, }, 4.0, 0.0, 1.0, false)
    .close()
  let out = p.transformed(@geom.Mat3::scale(3.0, 3.0))
  match out.cmds[1] {
    @geom.Arc(radius~, start_angle~, end_angle~, counterclockwise~, ..) => {
      // |det| = 9, so the radius scales by sqrt(9) = 3.
      assert_true((radius - 12.0).abs() < 1.0e-9)
      // Angles and direction are unchanged: the matrix is a uniform scale.
      assert_eq(start_angle, 0.0)
      assert_eq(end_angle, 1.0)
      assert_false(counterclockwise)
    }
    _ => fail("expected Arc")
  }
  match out.cmds[2] {
    @geom.Close => ()
    _ => fail("expected Close")
  }
}

///|
test "Vec2::new builds points and feeds the arithmetic helpers" {
  let a = @geom.Vec2::new(x=3.0, y=4.0)
  assert_eq(a.x, 3.0)
  assert_eq(a.y, 4.0)
  assert_true(a.add({ x: 1.0, y: 1.0, }).approx_eq({ x: 4.0, y: 5.0, }))
  assert_true(a.sub({ x: 1.0, y: 1.0, }).approx_eq({ x: 2.0, y: 3.0, }))
  assert_eq(a.length(), 5.0)
}

///|
test "path bounds cover an arc's full circle box, and empty paths have none" {
  // An arc contributes its whole bounding box, not just its endpoints.
  let p = @geom.Path::new().circle({ x: 50.0, y: 50.0, }, 10.0)
  match p.bounds() {
    Some(r) =>
      assert_true(
        r.approx_eq(@geom.Rect::new(x=40.0, y=40.0, width=20.0, height=20.0)),
      )
    None => fail("expected bounds")
  }
  // A path holding only `Close` has no points at all.
  let only_close = @geom.Path::from_cmds([@geom.Close])
  assert_true(only_close.bounds() is None)
  // A zero-radius arc degenerates to one segment (two coincident points)
  // instead of the full sweep it would otherwise subdivide into.
  let degenerate = @geom.Path::new().arc(
    { x: 0.0, y: 0.0, },
    0.0,
    0.0,
    1.0,
    false,
  )
  let degenerate_poly = degenerate.flatten()
  assert_eq(degenerate_poly.length(), 2)
  assert_true(degenerate_poly[0].approx_eq(degenerate_poly[1]))
  // A clockwise arc given a backwards range still sweeps forward.
  let wrapped = @geom.Path::new().arc({ x: 0.0, y: 0.0, }, 10.0, 1.0, 0.0, true)
  assert_true(wrapped.flatten().length() > 1)
}
