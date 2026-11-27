///|
/// A scene with no elements and the given paths: `hit_paths` is a pure query
/// over the path list, so element nodes would only add noise here.
fn path_hit_scene(paths : Array[@core.ScenePath]) -> @core.Scene {
  let nodes : Array[@core.SceneNode] = []
  let scene = @core.Scene::new(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), nodes),
  )
  scene.set_paths(paths)
  scene
}

///|
fn horizontal_line(
  x0 : Double,
  x1 : Double,
  y : Double,
  line_width~ : Double = 1.0,
  z~ : Double = 0.0,
  dash~ : Array[Double] = [],
) -> @core.ScenePath {
  @core.ScenePath::stroke(
    path=@geom.Path::new().move_to({ x: x0, y, }).line_to({ x: x1, y, }),
    style=@core.PathStrokeStyle::make(color="#000000", line_width~, dash~),
    z~,
  )
}

///|
test "hit_paths: distance to the stroke centre line, in CSS pixels" {
  let scene = path_hit_scene([horizontal_line(0.0, 100.0, 0.0)])
  let hits = scene.hit_paths({ x: 50.0, y: 2.0, })
  assert_eq(hits.length(), 1)
  assert_eq(hits[0].index, 0)
  assert_true((hits[0].distance - 2.0).abs() < 1.0e-9)
  // Default tolerance is 4 screen px plus half the 1px line width.
  assert_eq(scene.hit_paths({ x: 50.0, y: 4.5, }).length(), 1)
  assert_eq(scene.hit_paths({ x: 50.0, y: 5.0, }).length(), 0)
  // Beyond the segment end the distance is measured to the endpoint.
  let past = scene.hit_paths({ x: 103.0, y: 0.0, })
  assert_eq(past.length(), 1)
  assert_true((past[0].distance - 3.0).abs() < 1.0e-9)
}

///|
test "hit_paths: front-most first, later entry wins a z tie" {
  let scene = path_hit_scene([
    horizontal_line(0.0, 100.0, 0.0, z=-1.0),
    horizontal_line(0.0, 100.0, 0.0, z=0.0),
    horizontal_line(100.0, 0.0, 0.0, z=0.0),
  ])
  let hits = scene.hit_paths({ x: 50.0, y: 0.0, })
  assert_eq(hits.length(), 3)
  assert_eq(hits[0].index, 2)
  assert_eq(hits[1].index, 1)
  assert_eq(hits[2].index, 0)
  assert_eq(hits[0].z, 0.0)
  assert_eq(hits[2].z, -1.0)
}

///|
test "hit_paths: tolerance is screen-space, so camera zoom changes the band" {
  let scene = path_hit_scene([horizontal_line(0.0, 100.0, 0.0)])
  scene.set_camera(@geom.Mat3::scale(2.0, 2.0))
  // 3 screen px above the line is 1.5 local px at 2x.
  assert_eq(scene.hit_paths({ x: 50.0, y: 3.0, }).length(), 1)
  // 6 screen px misses the 4px screen tolerance.
  assert_eq(scene.hit_paths({ x: 50.0, y: 6.0, }).length(), 0)
  // A camera that also pans moves the queried point with it.
  scene.set_camera(
    @geom.Mat3::translate(10.0, 0.0).mul(@geom.Mat3::scale(2.0, 2.0)),
  )
  assert_eq(scene.hit_paths({ x: 110.0, y: 2.0, }).length(), 1)
  assert_eq(scene.hit_paths({ x: 110.0, y: 6.0, }).length(), 0)
}

///|
test "hit_paths: ScenePath transform participates in the same scale" {
  let path = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 100.0, y: 0.0, })
  let scene = path_hit_scene([
    @core.ScenePath::stroke(
      path~,
      style=@core.PathStrokeStyle::make(color="#000000", line_width=1.0),
      m=@geom.Mat3::scale(2.0, 2.0),
    ),
  ])
  // Scene point (100, 3) is local (50, 1.5): inside 4 screen px at 2x.
  assert_eq(scene.hit_paths({ x: 100.0, y: 3.0, }).length(), 1)
  assert_eq(scene.hit_paths({ x: 100.0, y: 6.0, }).length(), 0)
}

///|
test "hit_paths: half the stroke width widens the band" {
  let scene = path_hit_scene([horizontal_line(0.0, 100.0, 0.0, line_width=20.0)])
  // 4px tolerance + 10px half width = 14 local px.
  assert_eq(scene.hit_paths({ x: 50.0, y: 12.0, }).length(), 1)
  assert_eq(scene.hit_paths({ x: 50.0, y: 15.0, }).length(), 0)
}

///|
test "hit_paths: dashes are ignored, gaps stay hittable" {
  let scene = path_hit_scene([
    horizontal_line(0.0, 100.0, 0.0, dash=[10.0, 10.0]),
  ])
  // x=5 is a painted dash, x=15 is a gap: both report the centre line.
  assert_eq(scene.hit_paths({ x: 5.0, y: 0.0, }).length(), 1)
  assert_eq(scene.hit_paths({ x: 15.0, y: 0.0, }).length(), 1)
}

///|
test "hit_paths: fills and empty paths report nothing" {
  let fill = @core.ScenePath::fill(
    path=@geom.Path::new().circle({ x: 0.0, y: 0.0, }, 10.0),
    style=@core.PathFillStyle::make(color="#ff0000"),
  )
  let empty = @core.ScenePath::stroke(
    path=@geom.Path::new(),
    style=@core.PathStrokeStyle::make(color="#000000"),
  )
  let scene = path_hit_scene([fill, empty])
  assert_eq(scene.hit_paths({ x: 0.0, y: 0.0, }).length(), 0)
}

///|
test "hit_paths: singular transforms are skipped, not a crash" {
  let scene = path_hit_scene([
    @core.ScenePath::stroke(
      path=@geom.Path::new()
        .move_to({ x: 0.0, y: 0.0, })
        .line_to({ x: 100.0, y: 0.0, }),
      style=@core.PathStrokeStyle::make(color="#000000"),
      m=@geom.Mat3::scale(0.0, 0.0),
    ),
  ])
  assert_eq(scene.hit_paths({ x: 0.0, y: 0.0, }).length(), 0)
}

///|
test "hit_paths: a dot path (single flattened point) is hittable" {
  let scene = path_hit_scene([
    @core.ScenePath::stroke(
      path=@geom.Path::new().move_to({ x: 40.0, y: 40.0, }),
      style=@core.PathStrokeStyle::make(color="#000000", line_width=2.0),
    ),
  ])
  let hit = scene.hit_paths({ x: 41.0, y: 41.0, })
  assert_eq(hit.length(), 1)
  assert_true((hit[0].distance - 1.4142135623730951).abs() < 1.0e-9)
  assert_eq(scene.hit_paths({ x: 45.0, y: 45.0, }).length(), 0)
}

///|
test "hit_paths: hiding the root group suppresses root path hits" {
  let builder = @core.SceneBuilder::new()
  let root = builder.group_named(@geom.Mat3::identity(), [])
  guard root.id() is Some(root_id) else { fail("root group has an id") }
  let scene = @core.Scene::new(root~)
  scene.set_paths([horizontal_line(0.0, 100.0, 0.0)])
  assert_eq(scene.hit_paths({ x: 50.0, y: 0.0, }).length(), 1)
  assert_true(scene.set_group_visible(root_id, false))
  assert_eq(scene.hit_paths({ x: 50.0, y: 0.0, }).length(), 0)
  assert_true(scene.set_group_visible(root_id, true))
  assert_eq(scene.hit_paths({ x: 50.0, y: 0.0, }).length(), 1)
}

///|
test "hit_paths: root clip filters by the query point in canvas space" {
  let builder = @core.SceneBuilder::new()
  let root = builder.clip_named(
    @geom.Mat3::translate(100.0, 0.0),
    @geom.Rect::new(x=0.0, y=0.0, width=50.0, height=20.0),
    [],
  )
  let scene = @core.Scene::new(root~)
  scene.set_camera(@geom.Mat3::translate(10.0, 0.0))
  scene.set_paths([horizontal_line(0.0, 200.0, 10.0)])
  // The clip covers screen x=110..160, y=0..20.
  assert_eq(scene.hit_paths({ x: 120.0, y: 10.0, }).length(), 1)
  assert_eq(scene.hit_paths({ x: 90.0, y: 10.0, }).length(), 0)
  assert_eq(scene.hit_paths({ x: 120.0, y: 30.0, }).length(), 0)
}

///|
test "hit_paths: root clip visibility and transform overrides match painting" {
  let builder = @core.SceneBuilder::new()
  let root = builder.clip_named(
    @geom.Mat3::identity(),
    @geom.Rect::new(x=0.0, y=0.0, width=50.0, height=20.0),
    [],
  )
  guard root.id() is Some(root_id) else { fail("root clip has an id") }
  let scene = @core.Scene::new(root~)
  scene.set_paths([horizontal_line(0.0, 200.0, 10.0)])
  assert_eq(scene.hit_paths({ x: 25.0, y: 10.0, }).length(), 1)
  assert_true(scene.set_group_visible(root_id, false))
  assert_eq(scene.hit_paths({ x: 25.0, y: 10.0, }).length(), 0)
  assert_true(scene.set_group_visible(root_id, true))
  assert_eq(scene.hit_paths({ x: 25.0, y: 10.0, }).length(), 1)
  assert_true(scene.replace_group(root_id, @geom.Mat3::translate(100.0, 0.0)))
  assert_eq(scene.hit_paths({ x: 25.0, y: 10.0, }).length(), 0)
  assert_eq(scene.hit_paths({ x: 125.0, y: 10.0, }).length(), 1)
}

///|
test "hit_paths: root opacity and nested group visibility do not filter paths" {
  let builder = @core.SceneBuilder::new()
  let nested = builder.group_named(@geom.Mat3::identity(), [])
  guard nested.id() is Some(nested_id) else { fail("nested group has an id") }
  let root = builder.group_named(@geom.Mat3::identity(), [nested])
  guard root.id() is Some(root_id) else { fail("root group has an id") }
  let scene = @core.Scene::new(root~)
  scene.set_paths([horizontal_line(0.0, 100.0, 0.0)])
  assert_true(scene.set_group_opacity(root_id, 0.0))
  assert_true(scene.set_group_visible(nested_id, false))
  assert_eq(scene.hit_paths({ x: 50.0, y: 0.0, }).length(), 1)
}

///|
test "hit_paths: singular root clip transforms suppress path hits" {
  let builder = @core.SceneBuilder::new()
  let root = builder.clip_named(
    @geom.Mat3::scale(0.0, 0.0),
    @geom.Rect::new(x=0.0, y=0.0, width=50.0, height=20.0),
    [],
  )
  let scene = @core.Scene::new(root~)
  scene.set_paths([horizontal_line(0.0, 100.0, 0.0)])
  assert_eq(scene.hit_paths({ x: 0.0, y: 0.0, }).length(), 0)
}

///|
test "hit_paths: MoveTo gaps between subpaths are not bridged" {
  // Two 1px dashes 24px apart. The midpoint lies on the straight line that
  // joins them, but on no drawn segment: a single flattened polyline would
  // report distance 0 there, which is exactly the dot-grid bug this guards.
  let two_dots = @geom.Path::new()
    .move_to({ x: 0.0, y: 0.0, })
    .line_to({ x: 1.0, y: 0.0, })
    .move_to({ x: 24.0, y: 0.0, })
    .line_to({ x: 25.0, y: 0.0, })
  let scene = path_hit_scene([
    @core.ScenePath::stroke(
      path=two_dots,
      style=@core.PathStrokeStyle::make(color="#000000"),
    ),
  ])
  assert_eq(scene.hit_paths({ x: 12.0, y: 0.0, }).length(), 0)
  assert_eq(scene.hit_paths({ x: 0.5, y: 0.2, }).length(), 1)
  assert_eq(scene.hit_paths({ x: 24.5, y: 0.2, }).length(), 1)
}
