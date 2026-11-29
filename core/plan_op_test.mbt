///|
/// `PlanOp::approx_eq` is what every plan assertion in this package is written
/// against, so a bug here would silently make other tests pass. Each op kind is
/// compared field by field, and one op kind is never equal to another.

///|
test "PlanOp::approx_eq: DrawElement compares id, dest, src and preserve" {
  let dest = @geom.Rect::new(x=1.0, y=2.0, width=3.0, height=4.0)
  let src = @geom.Rect::new(x=0.0, y=0.0, width=100.0, height=50.0)
  let a : @core.PlanOp = @core.DrawElement(
    id={ value: 7, },
    dest~,
    src=Some(src),
    preserve_geometry=false,
  )
  assert_true(a.approx_eq(a))
  // A different id is a different op.
  let other_id : @core.PlanOp = @core.DrawElement(
    id={ value: 8, },
    dest~,
    src=Some(src),
    preserve_geometry=false,
  )
  assert_false(a.approx_eq(other_id))
  // So is a different dest, a different src, and a different preserve flag.
  let moved : @core.PlanOp = @core.DrawElement(
    id={ value: 7, },
    dest=@geom.Rect::new(x=1.5, y=2.0, width=3.0, height=4.0),
    src=Some(src),
    preserve_geometry=false,
  )
  assert_false(a.approx_eq(moved))
  assert_true(a.approx_eq(moved, eps=1.0))
  let no_src : @core.PlanOp = @core.DrawElement(
    id={ value: 7, },
    dest~,
    src=None,
    preserve_geometry=false,
  )
  assert_false(a.approx_eq(no_src))
  let preserved : @core.PlanOp = @core.DrawElement(
    id={ value: 7, },
    dest~,
    src=Some(src),
    preserve_geometry=true,
  )
  assert_false(a.approx_eq(preserved))
}

///|
test "PlanOp::approx_eq: DrawElementTransformed compares m and size" {
  let m = @geom.Mat3::rotate(0.5)
  let size = @geom.Size::new(width=50.0, height=30.0)
  let a : @core.PlanOp = @core.DrawElementTransformed(
    id={ value: 3, },
    m~,
    size~,
    preserve_geometry=false,
  )
  assert_true(a.approx_eq(a))
  // Same fields, rebuilt: still equal.
  let same : @core.PlanOp = @core.DrawElementTransformed(
    id={ value: 3, },
    m=@geom.Mat3::rotate(0.5),
    size=@geom.Size::new(width=50.0, height=30.0),
    preserve_geometry=false,
  )
  assert_true(a.approx_eq(same))
  let other_id : @core.PlanOp = @core.DrawElementTransformed(
    id={ value: 4, },
    m~,
    size~,
    preserve_geometry=false,
  )
  assert_false(a.approx_eq(other_id))
  let other_preserve : @core.PlanOp = @core.DrawElementTransformed(
    id={ value: 3, },
    m~,
    size~,
    preserve_geometry=true,
  )
  assert_false(a.approx_eq(other_preserve))
  // A rotated matrix differs from the identity.
  let unrotated : @core.PlanOp = @core.DrawElementTransformed(
    id={ value: 3, },
    m=@geom.Mat3::identity(),
    size~,
    preserve_geometry=false,
  )
  assert_false(a.approx_eq(unrotated))
  // Width and height are compared independently.
  let wider : @core.PlanOp = @core.DrawElementTransformed(
    id={ value: 3, },
    m~,
    size=@geom.Size::new(width=51.0, height=30.0),
    preserve_geometry=false,
  )
  assert_false(a.approx_eq(wider))
  let taller : @core.PlanOp = @core.DrawElementTransformed(
    id={ value: 3, },
    m~,
    size=@geom.Size::new(width=50.0, height=31.0),
    preserve_geometry=false,
  )
  assert_false(a.approx_eq(taller))
}

///|
test "PlanOp::approx_eq: UpdateGeometry compares the optional payload" {
  let m = @geom.Mat3::translate(5.0, 6.0)
  let clip = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=10.0)
  let a : @core.PlanOp = @core.UpdateGeometry(
    id={ value: 1, },
    transform=Some(m),
    clip=Some(clip),
    preserve_hit_order=false,
  )
  assert_true(a.approx_eq(a))
  let other_id : @core.PlanOp = @core.UpdateGeometry(
    id={ value: 2, },
    transform=Some(m),
    clip=Some(clip),
    preserve_hit_order=false,
  )
  assert_false(a.approx_eq(other_id))
  let preserve : @core.PlanOp = @core.UpdateGeometry(
    id={ value: 1, },
    transform=Some(m),
    clip=Some(clip),
    preserve_hit_order=true,
  )
  assert_false(a.approx_eq(preserve))
  // Dropping the transform (keep the browser-derived value) is a real change.
  let no_transform : @core.PlanOp = @core.UpdateGeometry(
    id={ value: 1, },
    transform=None,
    clip=Some(clip),
    preserve_hit_order=false,
  )
  assert_false(a.approx_eq(no_transform))
  let no_clip : @core.PlanOp = @core.UpdateGeometry(
    id={ value: 1, },
    transform=Some(m),
    clip=None,
    preserve_hit_order=false,
  )
  assert_false(a.approx_eq(no_clip))
}

///|
test "PlanOp::approx_eq: ClearGeometry, PushClip and PopClip" {
  let clear : @core.PlanOp = @core.ClearGeometry(id={ value: 9, })
  assert_true(clear.approx_eq(clear))
  assert_false(clear.approx_eq(@core.ClearGeometry(id={ value: 10, })))

  let m = @geom.Mat3::scale(2.0, 2.0)
  let rect = @geom.Rect::new(x=0.0, y=0.0, width=8.0, height=8.0)
  let push : @core.PlanOp = @core.PushClip(m~, rect~)
  assert_true(push.approx_eq(push))
  assert_false(push.approx_eq(@core.PushClip(m=@geom.Mat3::identity(), rect~)))
  assert_false(
    push.approx_eq(
      @core.PushClip(
        m~,
        rect=@geom.Rect::new(x=0.0, y=0.0, width=9.0, height=8.0),
      ),
    ),
  )
  assert_true(@core.PopClip.approx_eq(@core.PopClip))
}

///|
test "PlanOp::approx_eq: PushOpacity compares alpha within eps" {
  let op : @core.PlanOp = @core.PushOpacity(alpha=0.5)
  assert_true(op.approx_eq(@core.PushOpacity(alpha=0.5)))
  assert_false(op.approx_eq(@core.PushOpacity(alpha=0.25)))
  // The default eps is tight; a coarse eps merges nearby alphas.
  assert_false(op.approx_eq(@core.PushOpacity(alpha=0.50001)))
  assert_true(op.approx_eq(@core.PushOpacity(alpha=0.50001), eps=1.0e-3))
  assert_true(@core.PopOpacity.approx_eq(@core.PopOpacity))
}

///|
test "PlanOp::approx_eq: StrokePath and FillPath compare style too" {
  let path = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
  let m = @geom.Mat3::identity()
  let stroke = @core.PathStrokeStyle::make(color="#f00", line_width=2.0)
  let a : @core.PlanOp = @core.StrokePath(m~, path~, style=stroke)
  assert_true(a.approx_eq(a))
  // The matrix, the path and the style are each part of identity.
  assert_false(
    a.approx_eq(
      @core.StrokePath(m=@geom.Mat3::translate(1.0, 0.0), path~, style=stroke),
    ),
  )
  let other_path = @geom.Path::new().move_to({ x: 0.0, y: 0.0, })
  assert_false(a.approx_eq(@core.StrokePath(m~, path=other_path, style=stroke)))
  let thick = @core.PathStrokeStyle::make(color="#f00", line_width=3.0)
  assert_false(a.approx_eq(@core.StrokePath(m~, path~, style=thick)))
  // A stroke is never a fill, even for the same geometry.
  let fill = @core.PathFillStyle::make(color="#f00")
  assert_false(a.approx_eq(@core.FillPath(m~, path~, style=fill)))

  let b : @core.PlanOp = @core.FillPath(m~, path~, style=fill)
  assert_true(b.approx_eq(b))
  assert_false(
    b.approx_eq(
      @core.FillPath(m~, path~, style=@core.PathFillStyle::make(color="#0f0")),
    ),
  )
  assert_false(b.approx_eq(a))
}

///|
test "PlanOp::approx_eq: path stroke style compares every field" {
  let base = @core.PathStrokeStyle::make(
    color="#123456",
    line_width=1.5,
    dash=[2.0, 3.0],
    line_cap="round",
    line_join="bevel",
  )
  assert_true(base.approx_eq(base))
  assert_false(
    base.approx_eq(
      @core.PathStrokeStyle::make(
        color="#654321",
        line_width=1.5,
        dash=[2.0, 3.0],
        line_cap="round",
        line_join="bevel",
      ),
    ),
  )
  assert_false(
    base.approx_eq(
      @core.PathStrokeStyle::make(
        color="#123456",
        line_width=2.5,
        dash=[2.0, 3.0],
        line_cap="round",
        line_join="bevel",
      ),
    ),
  )
  assert_false(
    base.approx_eq(
      @core.PathStrokeStyle::make(
        color="#123456",
        line_width=1.5,
        dash=[2.0, 3.0],
        line_cap="butt",
        line_join="bevel",
      ),
    ),
  )
  assert_false(
    base.approx_eq(
      @core.PathStrokeStyle::make(
        color="#123456",
        line_width=1.5,
        dash=[2.0, 3.0],
        line_cap="round",
        line_join="miter",
      ),
    ),
  )
  // The dash pattern is compared element-wise, length first.
  assert_false(
    base.approx_eq(
      @core.PathStrokeStyle::make(
        color="#123456",
        line_width=1.5,
        dash=[2.0],
        line_cap="round",
        line_join="bevel",
      ),
    ),
  )
  assert_false(
    base.approx_eq(
      @core.PathStrokeStyle::make(
        color="#123456",
        line_width=1.5,
        dash=[2.0, 4.0],
        line_cap="round",
        line_join="bevel",
      ),
    ),
  )
  // A different dash pattern is a different op: it repaints the pixels.
  let solid = @core.PathStrokeStyle::make(
    color="#123456",
    line_width=1.5,
    line_cap="round",
    line_join="bevel",
  )
  assert_false(base.approx_eq(solid))
  // PathStyle is a tagged union: stroke and fill never compare equal.
  assert_false(
    @core.PathStyle::Stroke(base).approx_eq(
      @core.PathStyle::Fill(@core.PathFillStyle::make(color="#123456")),
    ),
  )
  assert_true(
    @core.PathStyle::Stroke(base).approx_eq(@core.PathStyle::Stroke(base)),
  )
}

///|
test "PaintPlan::approx_eq compares ops and hit_stack, and is not shape-only" {
  let plan = (ops, hit) => ({ ops, hit_stack: hit, } : @core.PaintPlan)
  let a = plan(
    [
      @core.DrawElement(
        id={ value: 0, },
        dest=@geom.Rect::new(x=0.0, y=0.0, width=1.0, height=1.0),
        src=None,
        preserve_geometry=false,
      ),
    ],
    [{ value: 0, }],
  )
  assert_true(a.approx_eq(plan([a.ops[0]], [{ value: 0, }])))
  // A different op count is caught before any element comparison.
  assert_false(a.approx_eq(plan([], [])))
  // Same op count, different hit_stack.
  assert_false(a.approx_eq(plan([a.ops[0]], [])))
  assert_false(a.approx_eq(plan([a.ops[0]], [{ value: 1, }])))
  // Same op count, equivalent shape.
  assert_true(plan([], []).approx_eq(plan([], [])))
}

///|
test "PaintPlan::draw_order lists element ids in paint order, not path ops" {
  let draw = @core.DrawElement(
    id={ value: 1, },
    dest=@geom.Rect::new(x=0.0, y=0.0, width=1.0, height=1.0),
    src=None,
    preserve_geometry=false,
  )
  let transformed = @core.DrawElementTransformed(
    id={ value: 2, },
    m=@geom.Mat3::rotate(0.1),
    size=@geom.Size::new(width=1.0, height=1.0),
    preserve_geometry=false,
  )
  let plan : @core.PaintPlan = {
    ops: [
      draw,
      @core.PushOpacity(alpha=0.5),
      transformed,
      @core.PopOpacity,
      @core.StrokePath(
        m=@geom.Mat3::identity(),
        path=@geom.Path::new().move_to({ x: 0.0, y: 0.0, }),
        style=@core.PathStrokeStyle::make(color="#000"),
      ),
    ],
    hit_stack: [transformed_id()],
  }
  assert_eq(plan.draw_order().length(), 2)
  assert_eq(plan.draw_order()[0].value, 1)
  assert_eq(plan.draw_order()[1].value, 2)
}

///|
fn transformed_id() -> @core.NodeId {
  { value: 2, }
}
