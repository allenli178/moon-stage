///|
test "plan_paint: single translated card at dpr=2" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 50.0, height: 30.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::translate(10.0, 20.0), [card]),
  )
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 2.0,
  }
  let plan = scene.plan_paint(viewport)
  assert_eq(plan.ops.length(), 1)
  match plan.ops[0] {
    @core.DrawElement(id~, dest~, src~, preserve_geometry~) => {
      assert_eq(id.value, 0)
      assert_true(
        dest.approx_eq(
          @geom.Rect::new(x=20.0, y=40.0, width=100.0, height=60.0),
        ),
      )
      assert_true(src is None)
      assert_false(preserve_geometry)
    }
    _ => fail("expected DrawElement")
  }
  assert_eq(plan.hit_stack.length(), 1)
}

///|
test "plan_paint: document order paints back-to-front, hit stack reverses" {
  let builder = @core.SceneBuilder::new()
  let a = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let b = builder.html(
    @core.HtmlProps::make(size={ width: 20.0, height: 10.0, }),
  )
  let c = builder.html(
    @core.HtmlProps::make(size={ width: 30.0, height: 10.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [a, b, c]),
  )
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  }
  let plan = scene.plan_paint(viewport)
  let drawn = plan.draw_order()
  assert_eq(drawn.length(), 3)
  assert_eq(drawn[0].value, 0)
  assert_eq(drawn[1].value, 1)
  assert_eq(drawn[2].value, 2)
  // front-most first: last painted card is hit-tested first
  assert_eq(plan.hit_stack[0].value, 2)
  assert_eq(plan.hit_stack[2].value, 0)
}

///|
test "plan_paint: nested group transforms compose parent-after-child" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 50.0, height: 30.0, }),
  )
  let inner = @core.SceneBuilder::group(@geom.Mat3::translate(10.0, 20.0), [
    card,
  ])
  let outer = @core.SceneBuilder::group(@geom.Mat3::scale(2.0, 2.0), [inner])
  let scene = @core.Scene::new(root=outer)
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  }
  let plan = scene.plan_paint(viewport)
  match plan.ops[0] {
    @core.DrawElement(dest~, ..) =>
      assert_true(
        dest.approx_eq(
          @geom.Rect::new(x=20.0, y=40.0, width=100.0, height=60.0),
        ),
      )
    _ => fail("expected DrawElement")
  }
}

///|
test "plan_paint: deterministic for identical inputs" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 50.0, height: 30.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::translate(5.0, 5.0), [card]),
  )
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 2.0,
  }
  assert_true(scene.plan_paint(viewport).approx_eq(scene.plan_paint(viewport)))
}

///|
/// Random scene tree: html leaves or groups with random translate/scale.
fn gen_scene(
  rng : @fuzz.Rng,
  builder : @core.SceneBuilder,
  depth : Int32,
) -> @core.SceneNode {
  if depth <= 0 || rng.next_bool() {
    builder.html(
      @core.HtmlProps::make(size={
        width: rng.next_range(10.0, 200.0),
        height: rng.next_range(10.0, 200.0),
      }),
    )
  } else {
    let children : Array[@core.SceneNode] = []
    for _ in 0..<rng.next_int(1, 3) {
      children.push(gen_scene(rng, builder, depth - 1))
    }
    @core.SceneBuilder::group(
      @geom.Mat3::translate(
        rng.next_range(-50.0, 50.0),
        rng.next_range(-50.0, 50.0),
      ).mul(
        @geom.Mat3::scale(rng.next_range(0.5, 2.0), rng.next_range(0.5, 2.0)),
      ),
      children,
    )
  }
}

///|
test "I1/I3: random scenes keep one op per element, hit stack reversed, plan deterministic" {
  let rng = @fuzz.Rng::new(0x51CE)
  for _ in 0..<100 {
    let builder = @core.SceneBuilder::new()
    let root = gen_scene(rng, builder, 4)
    let scene = @core.Scene::new(root~)
    let viewport : @core.Viewport = {
      size: { width: 800.0, height: 600.0, },
      dpr: 2.0,
    }
    let plan = scene.plan_paint(viewport)
    // I1: exactly one DrawElement per drawable element
    let drawn = plan.draw_order()
    assert_eq(drawn.length(), scene.size())
    // I3: hit stack is the exact reverse of paint order
    for i, id in plan.hit_stack {
      assert_true(id == drawn[drawn.length() - 1 - i])
    }
    // determinism: replanning the same scene reproduces the plan
    assert_true(plan.approx_eq(scene.plan_paint(viewport)))
  }
}

///|
test "Scene::size counts drawable elements" {
  let builder = @core.SceneBuilder::new()
  let a = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let b = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let inner = @core.SceneBuilder::group(@geom.Mat3::identity(), [a, b])
  let c = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [inner, c]),
  )
  assert_eq(scene.size(), 3)
}
