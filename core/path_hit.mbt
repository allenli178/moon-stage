///|
/// One path hit by a point query (`Scene::hit_paths`).
///
/// `index` addresses the array the caller passed to `Scene::set_paths` or
/// `Scene::set_group_paths` — the scene keeps that order (and a copy) until the
/// next setter call for that owner.
/// `distance` is the distance from the query point to the stroke's centre line
/// in canvas CSS pixels, so it is comparable across camera zoom levels `z` is
/// the entry's paint order (higher paints later, i.e. on top).
#derive(Debug)
pub(all) struct PathHit {
  index : Int32
  distance : Double
  z : Double
}

///|
priv struct GroupPathContext {
  base : @geom.Mat3
  clips : Array[(@geom.Mat3, @geom.Rect)]
}

///|
fn group_path_context(
  node : SceneNode,
  target : NodeId,
  acc : @geom.Mat3,
  clips : Array[(@geom.Mat3, @geom.Rect)],
  hidden : Map[Int32, Bool],
  overrides : Map[Int32, @geom.Mat3],
) -> GroupPathContext? {
  match node {
    Html(..) => None
    Group(id~, m~, children~) => {
      match id {
        Some(gid) => if hidden.get(gid.value) == Some(true) { return None }
        None => ()
      }
      let base = acc.mul(effective_group_matrix(id, m, overrides))
      if id == Some(target) {
        return Some({ base, clips, })
      }
      for child in children {
        match
          group_path_context(child, target, base, clips, hidden, overrides) {
          Some(found) => return Some(found)
          None => ()
        }
      }
      None
    }
    Clip(id~, m~, rect~, children~) => {
      match id {
        Some(gid) => if hidden.get(gid.value) == Some(true) { return None }
        None => ()
      }
      let base = acc.mul(effective_group_matrix(id, m, overrides))
      clips.push((base, rect))
      if id == Some(target) {
        return Some({ base, clips, })
      }
      for child in children {
        match
          group_path_context(child, target, base, clips, hidden, overrides) {
          Some(found) => return Some(found)
          None => ()
        }
      }
      ignore(clips.pop())
      None
    }
  }
}

///|
fn hit_path_list(
  paths : Array[ScenePath],
  base : @geom.Mat3,
  p : @geom.Vec2,
  tolerance : Double,
) -> Array[PathHit] {
  let hits : Array[PathHit] = []
  for i, entry in paths {
    let style = match entry.style {
      PathStyle::Fill(_) => continue
      PathStyle::Stroke(style) => style
    }
    let world = base.mul(entry.m)
    guard world.inverse() is Some(inv) else { continue }
    let scale = world.determinant().abs().sqrt()
    if scale <= 0.0 {
      continue
    }
    let local_pt = inv.apply(p)
    let local_tolerance = tolerance / scale + style.line_width / 2.0
    let distance = entry.path.distance_to(local_pt)
    if distance <= local_tolerance {
      hits.push({ index: i, distance: distance * scale, z: entry.z, })
    }
  }
  let keyed : Array[(Double, Int32, PathHit)] = []
  for hit in hits {
    keyed.push((hit.z, hit.index, hit))
  }
  keyed.sort_by((a, b) => {
    let c = b.0.compare(a.0)
    if c == 0 {
      b.1.compare(a.1)
    } else {
      c
    }
  })
  let out : Array[PathHit] = []
  for entry in keyed {
    out.push(entry.2)
  }
  out
}

///|
/// Hits strokes owned by one named group or clip, front-most first. The query
/// inherits every ancestor transform and clip; hidden ancestors suppress hits,
/// while opacity and viewport culling do not. `PathHit.index` addresses the
/// list passed to `set_group_paths` for this exact owner.
pub fn Scene::hit_group_paths(
  self : Self,
  gid : NodeId,
  p : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[PathHit] {
  let hits : Array[PathHit] = []
  let ctx = match
    group_path_context(
      self.root,
      gid,
      self.camera,
      [],
      self.hidden_groups,
      self.group_override,
    ) {
    Some(ctx) => ctx
    None => return hits
  }
  for clip in ctx.clips {
    let (m, rect) = clip
    match m.inverse() {
      Some(inv) => if !rect.contains_point(inv.apply(p)) { return hits }
      None => return hits
    }
  }
  let paths = match self.group_paths.get(gid.value) {
    Some(paths) => paths
    None => return hits
  }
  hit_path_list(paths, ctx.base, p, tolerance)
}

///|
/// Hits every stroke path within `tolerance` of `p`, front-most first.
///
/// Semantics, chosen so the result can drive pointer hit testing in a node
/// editor without changing the 0.1 pinned `hit_stack` model:
///
/// - `p` is in canvas CSS pixels, like `Stage::hit_test`.
/// - `tolerance` is a **screen-space** radius in CSS pixels. It is converted
///   into each path's local space by the scale of `camera × ScenePath.m`, so a
///   handle stays the same physical size at every zoom level.
/// - Half of `PathStrokeStyle.line_width` is added in local units, because a
///   short/round cap puts ink that far from the centre line.
/// - Dashes are ignored: a dashed path is hit along its centre line, gaps
///   included. A dashed "no click" region would need the caller to model it.
/// - `PathStyle::Fill` entries are skipped: the 0.2 path model has no
///   point-in-polygon test yet, so this reports stroke hits only.
/// - Visibility matches `plan_paint`: a hidden root group/clip reports no
///   paths, and a root clip must contain `p` after inverse mapping through
///   `camera ×` the group's current transform. Opacity and nested group
///   visibility do not filter root paths.
/// - Paths never enter `hit_stack`; `hit_test` keeps answering "which element"
///   and this answers "which path". Both may hit the same point at once.
///
/// Ordering matches painting order reversed: larger `z` first, and at equal `z`
/// the later array entry (which paints on top) first. `Array::sort_by` is not
/// stable in this toolchain, so the index is part of the sort key.
///
/// Cost is one `Path::subpaths` walk per stroke path per call, O(total
/// segments); callers that query on every pointer move and keep thousands of
/// edges should cache the flattened geometry at the application level.
pub fn Scene::hit_paths(
  self : Self,
  p : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[PathHit] {
  let hits : Array[PathHit] = []
  if root_group_hidden(self.root, self.hidden_groups) {
    return hits
  }
  match self.root {
    Clip(id~, m~, rect~, ..) => {
      let clip_m = self.camera.mul(
        effective_group_matrix(id, m, self.group_override),
      )
      match clip_m.inverse() {
        Some(inv) => if !rect.contains_point(inv.apply(p)) { return hits }
        None => return hits
      }
    }
    _ => ()
  }
  hit_path_list(self.paths(), self.camera(), p, tolerance)
}
