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
