///|
test "hit_group_paths: exact owner list, front-most z and local index first" {
  let builder = @core.SceneBuilder::new()
  let left = builder.group_named(@geom.Mat3::identity(), [])
  let right = builder.group_named(@geom.Mat3::identity(), [])
  guard left.id() is Some(left_id) else { fail("left group has no id") }
  guard right.id() is Some(right_id) else { fail("right group has no id") }
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), [left, right]),
  )
  assert_true(
    scene.set_group_paths(left_id, [
      horizontal_line(0.0, 100.0, 0.0, z=-1.0),
      horizontal_line(0.0, 100.0, 0.0, z=0.0),
      horizontal_line(100.0, 0.0, 0.0, z=0.0),
    ]),
  )
  assert_true(
    scene.set_group_paths(right_id, [horizontal_line(0.0, 100.0, 0.0)]),
  )
  let left_hits = scene.hit_group_paths(left_id, { x: 50.0, y: 0.0, })
  assert_eq(left_hits.length(), 3)
  assert_eq(left_hits[0].index, 2)
  assert_eq(left_hits[1].index, 1)
  assert_eq(left_hits[2].index, 0)
  let right_hits = scene.hit_group_paths(right_id, { x: 50.0, y: 0.0, })
  assert_eq(right_hits.length(), 1)
  assert_eq(right_hits[0].index, 0)
  let unknown : @core.NodeId = { value: 999, }
  assert_eq(scene.hit_group_paths(unknown, { x: 50.0, y: 0.0, }).length(), 0)
}

///|
test "hit_group_paths: camera, ancestors, owner and path transform compose" {
  let builder = @core.SceneBuilder::new()
  let owner = builder.group_named(
    @geom.Mat3::translate(10.0, 20.0).mul(@geom.Mat3::scale(2.0, 2.0)),
    [],
  )
  let root = builder.group_named(@geom.Mat3::translate(100.0, 50.0), [owner])
  guard owner.id() is Some(gid) else { fail("owner has no id") }
  let scene = @core.Scene::new(root~)
  scene.set_camera(@geom.Mat3::translate(10.0, 20.0))
  assert_true(
    scene.set_group_paths(gid, [
      @core.ScenePath::stroke(
        path=@geom.Path::new()
          .move_to({ x: 0.0, y: 0.0, })
          .line_to({ x: 20.0, y: 0.0, }),
        style=@core.PathStrokeStyle::make(color="#000000"),
        m=@geom.Mat3::translate(5.0, 6.0),
      ),
    ]),
  )
  // The line is screen y=102, x=130..170. Three screen px is 1.5 local px.
  let hits = scene.hit_group_paths(gid, { x: 150.0, y: 105.0, })
  assert_eq(hits.length(), 1)
  assert_true((hits[0].distance - 3.0).abs() < 1.0e-9)
  assert_eq(scene.hit_group_paths(gid, { x: 150.0, y: 112.0, }).length(), 0)
}

///|
test "hit_group_paths: inherited clips filter the canvas-space query" {
  let builder = @core.SceneBuilder::new()
  let owner = builder.clip_named(
    @geom.Mat3::translate(10.0, 0.0),
    @geom.Rect::new(x=0.0, y=0.0, width=50.0, height=10.0),
    [],
  )
  let root = builder.clip_named(
    @geom.Mat3::translate(100.0, 0.0),
    @geom.Rect::new(x=0.0, y=0.0, width=100.0, height=20.0),
    [owner],
  )
  guard owner.id() is Some(gid) else { fail("owner has no id") }
  guard root.id() is Some(root_id) else { fail("root has no id") }
  let scene = @core.Scene::new(root~)
  assert_true(scene.set_group_paths(gid, [horizontal_line(0.0, 50.0, 5.0)]))
  assert_eq(scene.hit_group_paths(gid, { x: 120.0, y: 5.0, }).length(), 1)
  assert_eq(scene.hit_group_paths(gid, { x: 90.0, y: 5.0, }).length(), 0)
  assert_eq(scene.hit_group_paths(gid, { x: 120.0, y: 30.0, }).length(), 0)
  assert_eq(scene.hit_group_paths(gid, { x: 170.0, y: 5.0, }).length(), 0)
  assert_true(scene.replace_group(gid, @geom.Mat3::translate(20.0, 0.0)))
  assert_eq(scene.hit_group_paths(gid, { x: 130.0, y: 5.0, }).length(), 1)
  assert_eq(scene.hit_group_paths(gid, { x: 115.0, y: 5.0, }).length(), 0)
  assert_true(scene.replace_group(root_id, @geom.Mat3::translate(200.0, 0.0)))
  assert_eq(scene.hit_group_paths(gid, { x: 230.0, y: 5.0, }).length(), 1)
  assert_eq(scene.hit_group_paths(gid, { x: 130.0, y: 5.0, }).length(), 0)
}

///|
test "hit_group_paths: hidden ancestors suppress hits but opacity does not" {
  let builder = @core.SceneBuilder::new()
  let owner = builder.group_named(@geom.Mat3::identity(), [])
  let root = builder.group_named(@geom.Mat3::identity(), [owner])
  guard owner.id() is Some(gid) else { fail("owner has no id") }
  guard root.id() is Some(root_id) else { fail("root has no id") }
  let scene = @core.Scene::new(root~)
  assert_true(scene.set_group_paths(gid, [horizontal_line(0.0, 100.0, 0.0)]))
  assert_true(scene.set_group_opacity(root_id, 0.0))
  assert_eq(scene.hit_group_paths(gid, { x: 50.0, y: 0.0, }).length(), 1)
  assert_true(scene.set_group_visible(root_id, false))
  assert_eq(scene.hit_group_paths(gid, { x: 50.0, y: 0.0, }).length(), 0)
  assert_true(scene.set_group_visible(root_id, true))
  assert_true(scene.set_group_visible(gid, false))
  assert_eq(scene.hit_group_paths(gid, { x: 50.0, y: 0.0, }).length(), 0)
}

///|
test "hit_group_paths: singular inherited transforms report nothing" {
  let builder = @core.SceneBuilder::new()
  let owner = builder.group_named(@geom.Mat3::identity(), [])
  let root = builder.group_named(@geom.Mat3::scale(0.0, 0.0), [owner])
  guard owner.id() is Some(gid) else { fail("owner has no id") }
  guard root.id() is Some(root_id) else { fail("root has no id") }
  let scene = @core.Scene::new(root~)
  assert_true(scene.set_group_paths(gid, [horizontal_line(0.0, 100.0, 0.0)]))
  assert_eq(scene.hit_group_paths(gid, { x: 0.0, y: 0.0, }).length(), 0)
  assert_true(scene.replace_group(root_id, @geom.Mat3::identity()))
  assert_eq(scene.hit_group_paths(gid, { x: 50.0, y: 0.0, }).length(), 1)
}

///|
test "hit_group_paths: fills are skipped and viewport culling does not filter" {
  let builder = @core.SceneBuilder::new()
  let root = builder.group_named(@geom.Mat3::identity(), [])
  guard root.id() is Some(gid) else { fail("root has no id") }
  let scene = @core.Scene::new(root~)
  assert_true(
    scene.set_group_paths(gid, [
      @core.ScenePath::fill(
        path=@geom.Path::new().circle({ x: 0.0, y: 0.0, }, 10.0),
        style=@core.PathFillStyle::make(color="#ff0000"),
      ),
      horizontal_line(500.0, 600.0, 500.0),
    ]),
  )
  scene.set_cull(Some(0.0))
  assert_eq(scene.hit_group_paths(gid, { x: 0.0, y: 0.0, }).length(), 0)
  let hits = scene.hit_group_paths(gid, { x: 550.0, y: 500.0, })
  assert_eq(hits.length(), 1)
  assert_eq(hits[0].index, 1)
}
