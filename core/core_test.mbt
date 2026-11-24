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

///|
test "plan_paint: rotated node emits the full matrix, not a stretched AABB" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 100.0, height: 50.0, }),
  )
  let rotate_90 = @geom.Mat3::rotate(1.5707963267948966)
  let expected = @geom.Mat3::translate(10.0, 20.0).mul(rotate_90)
  let scene = @core.Scene::new(root=@core.SceneBuilder::group(expected, [card]))
  let plan = scene.plan_paint({
    size: { width: 400.0, height: 300.0, },
    dpr: 2.0,
  })
  assert_eq(plan.ops.length(), 1)
  match plan.ops[0] {
    @core.DrawElementTransformed(m~, size~, ..) => {
      assert_true(m.approx_eq(expected))
      assert_eq(size.width, 100.0)
      assert_eq(size.height, 50.0)
    }
    _ => fail("expected DrawElementTransformed for a rotated node")
  }
  assert_eq(plan.hit_stack.length(), 1)
}

///|
test "Scene::replace_props_many applies a batch and ignores unknown ids" {
  let builder = @core.SceneBuilder::new()
  let a = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let b = builder.html(
    @core.HtmlProps::make(size={ width: 20.0, height: 10.0, }),
  )
  guard a.id() is Some(a_id) else { fail("a has an id") }
  guard b.id() is Some(b_id) else { fail("b has an id") }
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [a, b]),
  )
  let moved = @core.HtmlProps::make(
    size={ width: 10.0, height: 10.0, },
    transform=@geom.Mat3::translate(7.0, 8.0),
  )
  let applied = scene.replace_props_many([
    (a_id, moved),
    (
      b_id,
      @core.HtmlProps::make(
        size={ width: 20.0, height: 10.0, },
        transform=@geom.Mat3::translate(9.0, 0.0),
      ),
    ),
    ({ value: 99, }, moved),
  ])
  assert_eq(applied, 2)
  assert_true(scene.props(a_id).unwrap().transform.e == 7.0)
  assert_true(scene.props(b_id).unwrap().transform.e == 9.0)
  assert_true(scene.props({ value: 99, }) is None)
}

///|
test "replace_props z re-sorts paint order through the override table" {
  let builder = @core.SceneBuilder::new()
  let low = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let high = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=1.0),
  )
  guard low.id() is Some(low_id) else { fail("low has an id") }
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [low, high]),
  )
  let viewport : @core.Viewport = {
    size: { width: 100.0, height: 100.0, },
    dpr: 1.0,
  }
  let before = scene.plan_paint(viewport).draw_order()
  assert_eq(before[0].value, 0)
  // Raising `low` above `high` must reorder the next plan.
  let raised = @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=2.0)
  assert_true(scene.replace_props(low_id, raised))
  let after = scene.plan_paint(viewport).draw_order()
  assert_eq(after[0].value, 1)
  assert_eq(after[1].value, 0)
}

///|
test "camera prefixes the scene and moves dest rects" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(
      size={ width: 50.0, height: 30.0, },
      transform=@geom.Mat3::translate(10.0, 20.0),
    ),
  )
  let scene = @core.Scene::new(root=card)
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  }
  let camera = @geom.Mat3::translate(100.0, 200.0).mul(
    @geom.Mat3::scale(2.0, 2.0),
  )
  scene.set_camera(camera)
  let plan = scene.plan_paint(viewport)
  match plan.ops[0] {
    @core.DrawElement(dest~, ..) =>
      assert_true(
        dest.approx_eq(
          @geom.Rect::new(x=120.0, y=240.0, width=100.0, height=60.0),
        ),
      )
    _ => fail("expected DrawElement")
  }
  assert_true(scene.camera().approx_eq(camera))
}

///|
test "set_camera re-emits preserve_hit_order geometry after a clean frame" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(
      size={ width: 10.0, height: 10.0, },
      preserve_hit_order=true,
    ),
  )
  let scene = @core.Scene::new(root=card)
  let viewport : @core.Viewport = {
    size: { width: 100.0, height: 100.0, },
    dpr: 1.0,
  }
  assert_eq(scene.plan_paint(viewport).ops.length(), 2)
  assert_eq(scene.plan_paint(viewport).ops.length(), 1)
  scene.set_camera(@geom.Mat3::translate(5.0, 6.0))
  assert_eq(scene.plan_paint(viewport).ops.length(), 2)
}

///|
test "group_named can be moved later; structural groups cannot" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let group = builder.group_named(@geom.Mat3::translate(10.0, 10.0), [card])
  guard group.id() is Some(group_id) else { fail("named group has an id") }
  let structural = @core.SceneBuilder::group(@geom.Mat3::identity(), [
    builder.html(@core.HtmlProps::make(size={ width: 10.0, height: 10.0, })),
  ])
  assert_true(structural.id() is None)
  let scene = @core.Scene::new(root=group)
  let viewport : @core.Viewport = {
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  }
  match scene.plan_paint(viewport).ops[0] {
    @core.DrawElement(dest~, ..) =>
      assert_true(
        dest.approx_eq(@geom.Rect::new(x=10.0, y=10.0, width=10.0, height=10.0)),
      )
    _ => fail("expected DrawElement")
  }
  assert_true(scene.replace_group(group_id, @geom.Mat3::translate(30.0, 40.0)))
  match scene.plan_paint(viewport).ops[0] {
    @core.DrawElement(dest~, ..) =>
      assert_true(
        dest.approx_eq(@geom.Rect::new(x=30.0, y=40.0, width=10.0, height=10.0)),
      )
    _ => fail("expected DrawElement")
  }
  assert_false(scene.replace_group({ value: 99, }, @geom.Mat3::identity()))
}

///|
test "preserve_hit_order keeps its stack slot below a later normal node" {
  let builder = @core.SceneBuilder::new()
  let pinned = builder.html(
    @core.HtmlProps::make(
      size={ width: 10.0, height: 10.0, },
      preserve_hit_order=true,
    ),
  )
  let normal = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [pinned, normal]),
  )
  let viewport : @core.Viewport = {
    size: { width: 100.0, height: 100.0, },
    dpr: 1.0,
  }
  let first = scene.plan_paint(viewport)
  assert_eq(first.hit_stack[0].value, 1)
  assert_eq(first.hit_stack[1].value, 0)
  // A clean frame redraws both; the pinned node must not climb over `normal`.
  let second = scene.plan_paint(viewport)
  assert_eq(second.hit_stack[0].value, 1)
  assert_eq(second.hit_stack[1].value, 0)
}

///|
test "normal nodes follow paint order in the hit stack" {
  let builder = @core.SceneBuilder::new()
  let a = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let b = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [a, b]),
  )
  let plan = scene.plan_paint({
    size: { width: 100.0, height: 100.0, },
    dpr: 1.0,
  })
  assert_eq(plan.hit_stack[0].value, 1)
  assert_eq(plan.hit_stack[1].value, 0)
}

///|
test "hit_stack_next models preserve, re-push and clear" {
  let a : @core.NodeId = { value: 0, }
  let b : @core.NodeId = { value: 1, }
  let dest = @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=10.0)
  let draw_preserved = @core.DrawElement(
    id=a,
    dest~,
    src=None,
    preserve_geometry=true,
  )
  let draw_b_preserved = @core.DrawElement(
    id=b,
    dest~,
    src=None,
    preserve_geometry=true,
  )
  // A preserved draw alone never enters the stack (no geometry update).
  let cold = @core.hit_stack_next([], [draw_preserved])
  assert_eq(cold.length(), 0)
  // Preserve=true keeps the existing slot; preserve=false re-pushes to top.
  let prev : Array[@core.NodeId] = [b, a]
  let kept = @core.hit_stack_next(prev, [
    @core.UpdateGeometry(
      id=a,
      transform=None,
      clip=None,
      preserve_hit_order=true,
    ),
    draw_preserved,
    draw_b_preserved,
  ])
  assert_eq(kept[0].value, 1)
  let pushed = @core.hit_stack_next(prev, [
    @core.UpdateGeometry(
      id=a,
      transform=None,
      clip=None,
      preserve_hit_order=false,
    ),
    draw_preserved,
    draw_b_preserved,
  ])
  assert_eq(pushed[0].value, 0)
  // Clearing b drops it from the model.
  let cleared = @core.hit_stack_next(prev, [
    @core.ClearGeometry(id=b),
    draw_preserved,
  ])
  assert_eq(cleared.length(), 1)
  assert_eq(cleared[0].value, 0)
}

///|
test "clip group emits balanced push/pop with the composed matrix" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let clip = @core.SceneBuilder::clip(
    @geom.Mat3::translate(10.0, 20.0),
    @geom.Rect::new(x=0.0, y=0.0, width=50.0, height=40.0),
    [card],
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::translate(5.0, 5.0), [clip]),
  )
  let plan = scene.plan_paint({
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  })
  assert_eq(plan.ops.length(), 3)
  match plan.ops[0] {
    @core.PushClip(m~, rect~) => {
      assert_true(m.approx_eq(@geom.Mat3::translate(15.0, 25.0)))
      assert_true(
        rect.approx_eq(@geom.Rect::new(x=0.0, y=0.0, width=50.0, height=40.0)),
      )
    }
    _ => fail("expected PushClip")
  }
  assert_true(plan.ops[1] is @core.DrawElement(..))
  assert_true(plan.ops[2] is @core.PopClip)
  assert_eq(plan.hit_stack.length(), 1)
}

///|
test "nested clip groups nest push/pop" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let inner = @core.SceneBuilder::clip(
    @geom.Mat3::translate(5.0, 5.0),
    @geom.Rect::new(x=0.0, y=0.0, width=20.0, height=20.0),
    [card],
  )
  let outer = @core.SceneBuilder::clip(
    @geom.Mat3::translate(10.0, 10.0),
    @geom.Rect::new(x=0.0, y=0.0, width=50.0, height=50.0),
    [inner],
  )
  let plan = @core.Scene::new(root=outer).plan_paint({
    size: { width: 400.0, height: 300.0, },
    dpr: 1.0,
  })
  assert_eq(plan.ops.length(), 5)
  assert_true(plan.ops[0] is @core.PushClip(..))
  assert_true(plan.ops[1] is @core.PushClip(..))
  assert_true(plan.ops[2] is @core.DrawElement(..))
  assert_true(plan.ops[3] is @core.PopClip)
  assert_true(plan.ops[4] is @core.PopClip)
}

///|
test "hiding a named group drops draws, clears old geometry, and restores" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  guard card.id() is Some(card_id) else { fail("card has an id") }
  let group = builder.group_named(@geom.Mat3::translate(10.0, 20.0), [card])
  guard group.id() is Some(group_id) else { fail("group has an id") }
  let scene = @core.Scene::new(root=group)
  let viewport : @core.Viewport = {
    size: { width: 100.0, height: 100.0, },
    dpr: 1.0,
  }
  let first = scene.plan_paint(viewport)
  assert_eq(first.ops.length(), 1)
  assert_eq(first.hit_stack.length(), 1)
  assert_true(scene.set_group_visible(group_id, false))
  let hidden = scene.plan_paint(viewport)
  assert_eq(hidden.ops.length(), 1)
  assert_true(hidden.ops[0] is @core.ClearGeometry(id~) && id == card_id)
  assert_eq(hidden.hit_stack.length(), 0)
  // The clear is emitted once, not on every idle frame.
  assert_eq(scene.plan_paint(viewport).ops.length(), 0)
  assert_true(scene.set_group_visible(group_id, true))
  let shown = scene.plan_paint(viewport)
  assert_eq(shown.ops.length(), 1)
  assert_eq(shown.hit_stack.length(), 1)
  // Unknown / structural ids are rejected.
  assert_false(scene.set_group_visible(card_id, false))
}

///|
test "group opacity emits balanced push/pop and leaves hit testing alone" {
  let builder = @core.SceneBuilder::new()
  let card = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let inner = builder.group_named(@geom.Mat3::identity(), [card])
  guard inner.id() is Some(inner_id) else { fail("inner group has an id") }
  let outer = builder.group_named(@geom.Mat3::identity(), [inner])
  guard outer.id() is Some(outer_id) else { fail("outer group has an id") }
  let scene = @core.Scene::new(root=outer)
  let viewport : @core.Viewport = {
    size: { width: 100.0, height: 100.0, },
    dpr: 1.0,
  }
  assert_true(scene.set_group_opacity(outer_id, 0.5))
  assert_true(scene.set_group_opacity(inner_id, 0.5))
  let plan = scene.plan_paint(viewport)
  assert_eq(plan.ops.length(), 5)
  assert_true(
    plan.ops[0] is @core.PushOpacity(alpha=a) && (a - 0.5).abs() <= 1.0e-9,
  )
  assert_true(plan.ops[1] is @core.PushOpacity(..))
  assert_true(plan.ops[2] is @core.DrawElement(..))
  assert_true(plan.ops[3] is @core.PopOpacity)
  assert_true(plan.ops[4] is @core.PopOpacity)
  // Opacity never removes hit targets (CSS semantics).
  assert_eq(plan.hit_stack.length(), 1)
  // Back to 1.0: no push/pop ops anymore.
  assert_true(scene.set_group_opacity(outer_id, 1.0))
  assert_true(scene.set_group_opacity(inner_id, 1.0))
  assert_eq(scene.plan_paint(viewport).ops.length(), 1)
  assert_false(scene.set_group_opacity({ value: 99, }, 0.5))
}
