///|
/// Number of `StrokePath` ops in a plan — the observable effect of path
/// culling in a pure test.
fn stroke_op_count(plan : @core.PaintPlan) -> Int32 {
  let mut n = 0
  for op in plan.ops {
    match op {
      @core.StrokePath(..) => n += 1
      _ => ()
    }
  }
  n
}

///|
/// A viewport with culling disabled first, so the un-culled plan can be
/// compared against the culled one.
fn path_cull_plan(plan : @core.PaintPlan) -> Array[String] {
  let kinds : Array[String] = []
  for op in plan.ops {
    kinds.push(
      match op {
        @core.DrawElement(..) => "draw"
        @core.StrokePath(..) => "stroke"
        _ => "other"
      },
    )
  }
  kinds
}

///|
test "path culling: off-screen stroke ops are dropped, on-screen kept" {
  let inside = horizontal_line(10.0, 50.0, 10.0)
  let outside = horizontal_line(500.0, 600.0, 500.0)
  let scene = path_hit_scene([inside, outside])
  let view = viewport_of(400.0, 300.0)
  // Off by default: every path op is emitted (0.1-style full plan).
  assert_eq(stroke_op_count(scene.plan_paint(view)), 2)
  scene.set_cull(Some(0.0))
  assert_eq(stroke_op_count(scene.plan_paint(view)), 1)
  // Culling has no hit-stack effect: paths are not elements either way.
  assert_eq(scene.plan_paint(view).hit_stack.length(), 0)
}

///|
test "path culling: a thick stroke straddling the edge still draws" {
  let view = viewport_of(400.0, 300.0)
  // Centre line at y=305, outside a 300-high viewport. A 20px stroke reaches
  // y=295..315, so its ink is visible and the op must survive.
  let thick = horizontal_line(10.0, 50.0, 305.0, line_width=20.0)
  let scene = path_hit_scene([thick])
  scene.set_cull(Some(0.0))
  assert_eq(stroke_op_count(scene.plan_paint(view)), 1)
  // A hairline at the same place really is off-screen: no ink, no op.
  let hairline = horizontal_line(10.0, 50.0, 305.0, line_width=0.5)
  let thin_scene = path_hit_scene([hairline])
  thin_scene.set_cull(Some(0.0))
  assert_eq(stroke_op_count(thin_scene.plan_paint(view)), 0)
}

///|
test "path culling: the scene camera decides membership" {
  let scene = path_hit_scene([horizontal_line(10.0, 50.0, 10.0)])
  let view = viewport_of(400.0, 300.0)
  scene.set_cull(Some(0.0))
  assert_eq(stroke_op_count(scene.plan_paint(view)), 1)
  scene.set_camera(@geom.Mat3::translate(-1000.0, 0.0))
  assert_eq(stroke_op_count(scene.plan_paint(view)), 0)
  // Coming back re-emits the op: paths carry no geometry to restore.
  scene.set_camera(@geom.Mat3::identity())
  assert_eq(stroke_op_count(scene.plan_paint(view)), 1)
}

///|
test "path culling: camera zoom can bring a far path into view" {
  let scene = path_hit_scene([horizontal_line(1000.0, 1010.0, 1000.0)])
  let view = viewport_of(400.0, 300.0)
  scene.set_cull(Some(0.0))
  assert_eq(stroke_op_count(scene.plan_paint(view)), 0)
  // Zoom out to 0.1: scene (1000,1000) maps to screen (100,100).
  scene.set_camera(@geom.Mat3::scale(0.1, 0.1))
  assert_eq(stroke_op_count(scene.plan_paint(view)), 1)
}

///|
test "path culling: surviving ops keep their z-interleaved order" {
  let builder = @core.SceneBuilder::new()
  let low = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=0.0),
  )
  let high = builder.html(
    @core.HtmlProps::make(size={ width: 10.0, height: 10.0, }, z=2.0),
  )
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [low, high]),
  )
  scene.set_paths([
    // Culled: below the cards in z, far outside the viewport.
    horizontal_line(500.0, 600.0, 500.0, z=-1.0),
    // Kept: between the two cards.
    horizontal_line(10.0, 50.0, 20.0, z=1.0),
  ])
  scene.set_cull(Some(0.0))
  let kinds = path_cull_plan(scene.plan_paint(viewport_of(400.0, 300.0)))
  // The culled path must not shift the remaining interleave.
  assert_eq(kinds.length(), 3)
  assert_eq(kinds[0], "draw")
  assert_eq(kinds[1], "stroke")
  assert_eq(kinds[2], "draw")
}

///|
test "path culling: empty root (no children) and no paths stay empty" {
  let scene = path_hit_scene([])
  scene.set_cull(Some(16.0))
  assert_eq(scene.plan_paint(viewport_of(400.0, 300.0)).ops.length(), 0)
}

///|
test "path culling: fill paths are culled by bounds without stroke outset" {
  let fill = @core.ScenePath::fill(
    path=@geom.Path::new()
      .move_to({ x: 500.0, y: 500.0, })
      .line_to({ x: 520.0, y: 520.0, }),
    style=@core.PathFillStyle::make(color="#ff0000"),
  )
  let scene = path_hit_scene([fill])
  let view = viewport_of(400.0, 300.0)
  assert_eq(scene.plan_paint(view).ops.length(), 1)
  scene.set_cull(Some(0.0))
  assert_eq(scene.plan_paint(view).ops.length(), 0)
}
