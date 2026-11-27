///|
fn group_plan_kinds(plan : @core.PaintPlan) -> Array[String] {
  let kinds : Array[String] = []
  for op in plan.ops {
    kinds.push(
      match op {
        @core.DrawElement(..) | @core.DrawElementTransformed(..) => "draw"
        @core.StrokePath(..) => "stroke"
        @core.FillPath(..) => "fill"
        @core.PushClip(..) => "clip+"
        @core.PopClip => "clip-"
        @core.PushOpacity(..) => "alpha+"
        @core.PopOpacity => "alpha-"
        _ => "other"
      },
    )
  }
  kinds
}

///|
test "group paths: setter accepts named groups and clips only" {
  let builder = @core.SceneBuilder::new()
  let group = builder.group_named(@geom.Mat3::identity(), [])
  let clip = builder.clip_named(
    @geom.Mat3::identity(),
    @geom.Rect::new(x=0.0, y=0.0, width=10.0, height=10.0),
    [],
  )
  let leaf = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [group, clip, leaf]),
  )
  guard group.id() is Some(group_id) else { fail("named group has no id") }
  guard clip.id() is Some(clip_id) else { fail("named clip has no id") }
  guard leaf.id() is Some(leaf_id) else { fail("leaf has no id") }
  let unknown : @core.NodeId = { value: 999, }
  assert_true(scene.set_group_paths(group_id, []))
  assert_true(scene.set_group_paths(clip_id, []))
  assert_false(scene.set_group_paths(leaf_id, []))
  assert_false(scene.set_group_paths(unknown, []))
}

///|
test "group paths: inherit camera and group transform and copy the input list" {
  let builder = @core.SceneBuilder::new()
  let root = builder.group_named(@geom.Mat3::translate(100.0, 50.0), [])
  guard root.id() is Some(gid) else { fail("named group has no id") }
  let scene = @core.Scene::new(root~)
  scene.set_camera(@geom.Mat3::translate(10.0, 20.0))
  let original = @core.ScenePath::stroke(
    path=@geom.Path::new()
      .move_to({ x: 0.0, y: 0.0, })
      .line_to({ x: 20.0, y: 0.0, }),
    style=@core.PathStrokeStyle::make(color="#000000"),
    m=@geom.Mat3::translate(5.0, 6.0),
  )
  let caller_list = [original]
  assert_true(scene.set_group_paths(gid, caller_list))
  caller_list[0] = @core.ScenePath::stroke(
    path=@geom.Path::new()
      .move_to({ x: 500.0, y: 500.0, })
      .line_to({ x: 510.0, y: 500.0, }),
    style=@core.PathStrokeStyle::make(color="#ff0000"),
    m=@geom.Mat3::translate(500.0, 500.0),
  )
  let plan = scene.plan_paint(viewport_of(400.0, 300.0))
  assert_eq(plan.ops.length(), 1)
  match plan.ops[0] {
    @core.StrokePath(m~, path~, style~) => {
      let expected : @geom.Mat3 = {
        a: 1.0,
        b: 0.0,
        c: 0.0,
        d: 1.0,
        e: 115.0,
        f: 76.0,
      }
      assert_true(m.approx_eq(expected))
      guard path.bounds() is Some(bounds) else { fail("line has no bounds") }
      assert_true(
        bounds.approx_eq(@geom.Rect::new(x=0.0, y=0.0, width=20.0, height=0.0)),
      )
      assert_eq(style.color, "#000000")
    }
    _ => fail("expected StrokePath")
  }
}

///|
test "group paths: merge with immediate children by z, children win ties" {
  let builder = @core.SceneBuilder::new()
  let low = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=-1.0),
  )
  let tie = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=0.0),
  )
  let high = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=2.0),
  )
  let root = builder.group_named(@geom.Mat3::identity(), [high, low, tie])
  guard root.id() is Some(gid) else { fail("named group has no id") }
  let scene = @core.Scene::new(root~)
  assert_true(
    scene.set_group_paths(gid, [
      horizontal_line(0.0, 20.0, 0.0, z=0.0),
      horizontal_line(0.0, 20.0, 0.0, z=1.0),
      horizontal_line(0.0, 20.0, 0.0, z=-2.0),
    ]),
  )
  assert_eq(group_plan_kinds(scene.plan_paint(viewport_of(400.0, 300.0))), [
    "stroke", "draw", "draw", "stroke", "stroke", "draw",
  ])
}

///|
test "group paths: root-owned paths precede legacy paths only at equal z" {
  let builder = @core.SceneBuilder::new()
  let nested = builder.group_named(@geom.Mat3::translate(10.0, 0.0), [])
  let root = builder.group_named(@geom.Mat3::translate(100.0, 0.0), [nested])
  guard nested.id() is Some(nested_id) else { fail("nested group has no id") }
  guard root.id() is Some(root_id) else { fail("root group has no id") }
  let scene = @core.Scene::new(root~)
  let line = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 10.0, y: 0.0, })
  let style = @core.PathStrokeStyle::make(color="#000000")
  assert_true(
    scene.set_group_paths(nested_id, [
      @core.ScenePath::stroke(path=line, style~, z=0.0),
    ]),
  )
  assert_true(
    scene.set_group_paths(root_id, [
      @core.ScenePath::stroke(path=line, style~, z=0.0),
    ]),
  )
  scene.set_paths([@core.ScenePath::stroke(path=line, style~, z=0.0)])
  let plan = scene.plan_paint(viewport_of(400.0, 300.0))
  assert_eq(plan.ops.length(), 3)
  let expected_x = [110.0, 100.0, 0.0]
  for i, op in plan.ops {
    match op {
      @core.StrokePath(m~, ..) => assert_eq(m.e, expected_x[i])
      _ => fail("expected StrokePath")
    }
  }
}

///|
test "group paths: paint inside clip and opacity and hidden groups emit none" {
  let builder = @core.SceneBuilder::new()
  let root = builder.clip_named(
    @geom.Mat3::translate(100.0, 0.0),
    @geom.Rect::new(x=0.0, y=0.0, width=50.0, height=20.0),
    [],
  )
  guard root.id() is Some(gid) else { fail("named clip has no id") }
  let scene = @core.Scene::new(root~)
  assert_true(scene.set_group_paths(gid, [horizontal_line(0.0, 100.0, 10.0)]))
  assert_true(scene.set_group_opacity(gid, 0.5))
  assert_eq(group_plan_kinds(scene.plan_paint(viewport_of(400.0, 300.0))), [
    "clip+", "alpha+", "stroke", "alpha-", "clip-",
  ])
  assert_true(scene.set_group_visible(gid, false))
  assert_eq(scene.plan_paint(viewport_of(400.0, 300.0)).ops.length(), 0)
}

///|
test "group paths: culling uses the inherited group transform" {
  let builder = @core.SceneBuilder::new()
  let root = builder.group_named(@geom.Mat3::translate(1000.0, 0.0), [])
  guard root.id() is Some(gid) else { fail("named group has no id") }
  let scene = @core.Scene::new(root~)
  assert_true(scene.set_group_paths(gid, [horizontal_line(0.0, 20.0, 10.0)]))
  let view = viewport_of(400.0, 300.0)
  scene.set_cull(Some(0.0))
  assert_eq(scene.plan_paint(view).ops.length(), 0)
  assert_true(scene.replace_group(gid, @geom.Mat3::identity()))
  assert_eq(scene.plan_paint(view).ops.length(), 1)
}

///|
test "group paths: replacing and emptying restores the original plan" {
  let builder = @core.SceneBuilder::new()
  let leaf = builder.html(
    @core.HtmlProps::make(
      size={ width: 10.0, height: 10.0, },
      preserve_hit_order=true,
    ),
  )
  let root = builder.group_named(@geom.Mat3::identity(), [leaf])
  guard root.id() is Some(gid) else { fail("named group has no id") }
  let scene = @core.Scene::new(root~)
  let view = viewport_of(400.0, 300.0)
  scene.set_cull(Some(0.0))
  scene.set_paths([
    @core.ScenePath::stroke(
      path=@geom.Path::new()
        .move_to({ x: 0.0, y: 20.0, })
        .line_to({ x: 20.0, y: 20.0, }),
      style=@core.PathStrokeStyle::make(color="#000000"),
      z=1.0,
    ),
  ])
  let baseline = scene.plan_paint(view)
  assert_true(scene.set_group_paths(gid, [horizontal_line(0.0, 20.0, 10.0)]))
  assert_eq(stroke_op_count(scene.plan_paint(view)), 2)
  assert_true(
    scene.set_group_paths(gid, [
      @core.ScenePath::fill(
        path=@geom.Path::new().circle({ x: 20.0, y: 20.0, }, 5.0),
        style=@core.PathFillStyle::make(color="#ff0000"),
      ),
    ]),
  )
  assert_eq(group_plan_kinds(scene.plan_paint(view)), [
    "other", "draw", "fill", "stroke",
  ])
  assert_true(scene.set_group_paths(gid, []))
  assert_true(scene.plan_paint(view).approx_eq(baseline))
}
