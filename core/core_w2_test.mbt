///|
test "W2: preserve_hit_order node emits UpdateGeometry only when dirty" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(
      size={ width: 50.0, height: 30.0, },
      transform=@geom.Mat3::translate(10.0, 20.0),
      preserve_hit_order=true,
    ),
  )
  guard card.id() is Some(id) else { fail("html node has id") }
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [card]),
  )
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 2.0,
  }
  // frame 1 (all dirty): explicit geometry update + preserve draw
  let plan1 = scene.plan_paint(viewport)
  assert_eq(plan1.ops.length(), 2)
  match plan1.ops[0] {
    @core.UpdateGeometry(id~, transform~, clip~, preserve_hit_order~) => {
      assert_eq(id.value, 0)
      guard transform is Some(m) else { return }
      assert_true(m.approx_eq(@geom.Mat3::translate(10.0, 20.0)))
      assert_true(clip is None)
      assert_true(preserve_hit_order)
    }
    _ => fail("expected UpdateGeometry first")
  }
  match plan1.ops[1] {
    @core.DrawElement(dest~, preserve_geometry~, ..) => {
      assert_true(
        dest.approx_eq(
          @geom.Rect::new(x=20.0, y=40.0, width=100.0, height=60.0),
        ),
      )
      assert_true(preserve_geometry)
    }
    _ => fail("expected DrawElement second")
  }
  // frame 2 (clean): draw only, hit-stack position preserved
  let plan2 = scene.plan_paint(viewport)
  assert_eq(plan2.ops.length(), 1)
  match plan2.ops[0] {
    @core.DrawElement(preserve_geometry~, ..) => assert_true(preserve_geometry)
    _ => fail("expected DrawElement")
  }
  // replace_props re-dirties: update emitted again with the new transform
  let moved = @core.HtmlProps::make(
    size={ width: 50.0, height: 30.0, },
    transform=@geom.Mat3::translate(30.0, 40.0),
    preserve_hit_order=true,
  )
  assert_true(scene.replace_props(id, moved))
  let plan3 = scene.plan_paint(viewport)
  assert_eq(plan3.ops.length(), 2)
  match plan3.ops[0] {
    @core.UpdateGeometry(transform~, ..) => {
      guard transform is Some(m) else { return }
      assert_true(m.approx_eq(@geom.Mat3::translate(30.0, 40.0)))
    }
    _ => fail("expected UpdateGeometry after replace_props")
  }
}

///|
test "W2: clipped node gets canvasClip via UpdateGeometry, auto transform" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(
      size={ width: 50.0, height: 30.0, },
      clip=Some(@geom.Rect::new(x=0.0, y=0.0, width=25.0, height=30.0)),
    ),
  )
  let scene = @core.Scene::new(root=card)
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  }
  let plan = scene.plan_paint(viewport)
  assert_eq(plan.ops.length(), 2)
  match plan.ops[0] {
    @core.UpdateGeometry(id~, transform~, clip~, preserve_hit_order~) => {
      assert_eq(id.value, 0)
      assert_true(transform is None)
      guard clip is Some(c) else { return }
      assert_true(
        c.approx_eq(@geom.Rect::new(x=0.0, y=0.0, width=25.0, height=30.0)),
      )
      assert_false(preserve_hit_order)
    }
    _ => fail("expected UpdateGeometry")
  }
  match plan.ops[1] {
    @core.DrawElement(preserve_geometry~, ..) => assert_false(preserve_geometry)
    _ => fail("expected DrawElement")
  }
  // clean frame: draw only — the browser preserves the clip
  assert_eq(scene.plan_paint(viewport).ops.length(), 1)
}

///|
test "W2: z order sorts paint order, ties keep document order" {
  let builder = @core.SceneBuilder::new()
  let a = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=1.0),
  )
  let b = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=0.0),
  )
  let c = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=2.0),
  )
  let d = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [a, b, c, d]),
  )
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  }
  let drawn = scene.plan_paint(viewport).draw_order()
  assert_eq(drawn[0].value, 1)
  assert_eq(drawn[1].value, 3)
  assert_eq(drawn[2].value, 0)
  assert_eq(drawn[3].value, 2)
}

///|
test "W2: node-local transform composes after group transform" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(
      size={ width: 50.0, height: 30.0, },
      transform=@geom.Mat3::translate(5.0, 6.0).mul(@geom.Mat3::scale(2.0, 2.0)),
    ),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::translate(10.0, 20.0), [card]),
  )
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 2.0,
  }
  match scene.plan_paint(viewport).ops[0] {
    @core.DrawElement(dest~, ..) =>
      // m = translate(10,20)·translate(5,6)·scale(2) = translate(15,26)·scale(2)
      // css dest = (15, 26, 100, 60); device = ×2
      assert_true(
        dest.approx_eq(
          @geom.Rect::new(x=30.0, y=52.0, width=200.0, height=120.0),
        ),
      )
    _ => fail("expected DrawElement")
  }
}

///|
test "W2: props and replace_props round-trip" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 50.0, height: 30.0, }),
  )
  guard card.id() is Some(id) else { fail("html node has id") }
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [card]),
  )
  guard scene.props(id) is Some(original) else { fail("props found") }
  assert_eq(original.size.width, 50.0)
  assert_true(
    scene.replace_props(
      id,
      original.with_transform(@geom.Mat3::translate(9.0, 9.0)),
    ),
  )
  guard scene.props(id) is Some(updated) else { fail("props found") }
  assert_eq(updated.transform.e, 9.0)
  assert_false(scene.replace_props({ value: 42, }, updated))
}
