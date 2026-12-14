///|
/// Paint/hit order key of a node: explicit `z` for leaves, 0 for groups.
fn node_z(node : SceneNode, overrides : Map[Int32, HtmlProps]) -> Double {
  match node {
    Html(id~, props~) =>
      match overrides.get(id.value) {
        Some(overridden) => overridden.z
        None => props.z
      }
    Group(..) | Clip(..) => 0.0
  }
}

///|
/// Stable z-order: ascending `z`, ties keep document order. `Array::sort_by`
/// is unstable, so the child index is folded into the comparison key.
fn z_sorted(
  children : Array[SceneNode],
  overrides : Map[Int32, HtmlProps],
) -> Array[SceneNode] {
  let keyed : Array[(Double, Int32, SceneNode)] = []
  for i, child in children {
    keyed.push((node_z(child, overrides), i, child))
  }
  keyed.sort_by((a, b) => {
    let c = a.0.compare(b.0)
    if c == 0 {
      a.1.compare(b.1)
    } else {
      c
    }
  })
  let out : Array[SceneNode] = []
  for entry in keyed {
    out.push(entry.2)
  }
  out
}

///|
/// Model of the canvas hit-test stack after executing `ops`, given the
/// previous stack (front-most first).
///
/// Rules from the WICG explainer:
/// - `drawElementImage` without `preserveElementGeometry` runs
///   `updateElementGeometry`, placing the element on top of the stack;
/// - `drawElementImage` with `preserveElementGeometry` leaves the stack alone;
/// - `updateElementGeometry(preserveHitTestOrder: true)` places the element on
///   top only when it is not already present (otherwise it keeps its slot);
/// - `updateElementGeometry(preserveHitTestOrder: false)` places it on top;
/// - `clearElementGeometry` removes it.
///
/// Elements that are no longer drawn this frame are dropped, so the local
/// model never accumulates dead ids. The result is front-most first, matching
/// `PaintPlan.hit_stack` and `Stage::hit_test`.
///
/// A move-to-top only records when it happened, so the final order is
/// "moved ids by last move, then untouched ids in their previous order".
/// That keeps the model linear in the op count; copying the whole stack per
/// move made every frame quadratic once a scene had thousands of drawables.
pub fn hit_stack_next(
  prev : Array[NodeId],
  ops : Array[PlanOp],
) -> Array[NodeId] {
  let present : Map[Int32, Unit] = Map([])
  for id in prev {
    present[id.value] = ()
  }
  // id -> index in `moves` of its last move-to-top.
  let last_move : Map[Int32, Int32] = Map([])
  let drawn : Map[Int32, Unit] = Map([])
  let moves : Array[NodeId] = []
  for op in ops {
    match op {
      DrawElement(id~, preserve_geometry~, ..) => {
        drawn[id.value] = ()
        if !preserve_geometry {
          present[id.value] = ()
          last_move[id.value] = moves.length()
          moves.push(id)
        }
      }
      DrawElementTransformed(id~, preserve_geometry~, ..) => {
        drawn[id.value] = ()
        if !preserve_geometry {
          present[id.value] = ()
          last_move[id.value] = moves.length()
          moves.push(id)
        }
      }
      UpdateGeometry(id~, preserve_hit_order~, ..) =>
        if preserve_hit_order {
          if present.get(id.value) is None {
            present[id.value] = ()
            last_move[id.value] = moves.length()
            moves.push(id)
          }
        } else {
          present[id.value] = ()
          last_move[id.value] = moves.length()
          moves.push(id)
        }
      ClearGeometry(id~) => {
        present.remove(id.value)
        last_move.remove(id.value)
      }
      // Paths paint under the clip/opacity stack but are not elements: they
      // never occupy a hit-test slot.
      PushClip(..)
      | PopClip
      | PushOpacity(..)
      | PopOpacity
      | StrokePath(..)
      | FillPath(..) => ()
    }
  }
  // Front-most first: moved ids in reverse move order, then untouched ids in
  // their previous (front-most first) order. The reverse scan keeps only the
  // last move of each id.
  let ordered : Array[NodeId] = []
  let mut i = moves.length() - 1
  while i >= 0 {
    let id = moves[i]
    if last_move.get(id.value) == Some(i) && present.get(id.value) is Some(_) {
      ordered.push(id)
    }
    i -= 1
  }
  for id in prev {
    if present.get(id.value) is Some(_) && last_move.get(id.value) is None {
      ordered.push(id)
    }
  }
  let filtered : Array[NodeId] = []
  for id in ordered {
    if drawn.get(id.value) is Some(_) {
      filtered.push(id)
    }
  }
  filtered
}

///|
/// Immutable per-frame inputs shared by the recursion.
priv struct FlattenCtx {
  dpr : Double
  all_dirty : Bool
  node_dirty : Map[Int32, Unit]
  overrides : Map[Int32, HtmlProps]
  group_overrides : Map[Int32, @geom.Mat3]
  group_paths : Map[Int32, Array[ScenePath]]
  hidden : Map[Int32, Bool]
  opacity : Map[Int32, Double]
  /// Filled with every id drawn by this plan.
  drawn : Map[Int32, Unit]
  /// Viewport rect expanded by the cull margin, in canvas CSS pixels.
  /// `None` disables culling (0.1 behaviour).
  cull : @geom.Rect?
  /// Ids culled by the previous plan: a leaf that reappears is treated as
  /// dirty so its geometry is re-emitted rather than assumed current.
  culled_before : Map[Int32, Unit]
  /// Filled with the ids culled by this plan.
  culled : Map[Int32, Unit]
}

///|
fn group_alpha(id : NodeId?, ctx : FlattenCtx) -> Double {
  match id {
    Some(gid) =>
      match ctx.opacity.get(gid.value) {
        Some(alpha) => alpha
        None => 1.0
      }
    None => 1.0
  }
}

///|
fn group_is_hidden(id : NodeId?, ctx : FlattenCtx) -> Bool {
  match id {
    Some(gid) =>
      match ctx.hidden.get(gid.value) {
        Some(hidden) => hidden
        None => false
      }
    None => false
  }
}

///|
fn owned_paths(id : NodeId?, ctx : FlattenCtx) -> Array[ScenePath] {
  match id {
    Some(gid) =>
      match ctx.group_paths.get(gid.value) {
        Some(paths) => paths
        None => []
      }
    None => []
  }
}

///|
/// Whether `m` may use the plain destination-rect (AABB) fast path.
///
/// `is_axis_aligned` only rules out rotation and shear; a mirror
/// (`scale(-1, 1)` / `scale(1, -1)`) and a 180° rotation also have
/// `b ≈ c ≈ 0` but reflect the element, and their AABB equals the
/// untransformed rect. Drawing those through `DrawElement` would silently
/// drop the flip, so the scale factors must be non-negative. Degenerate
/// (zero-scale) transforms keep the AABB path: they paint nothing either way.
fn can_draw_as_aabb(m : @geom.Mat3) -> Bool {
  m.is_axis_aligned() && m.a >= 0.0 && m.d >= 0.0
}

///|
/// Flattens `node` into paint ops under the accumulated CSS-space transform
/// `acc`. Destination rects are computed in canvas grid (device pixel)
/// coordinates by scaling the CSS-space AABB with `dpr`; `canvasTransform`
/// values stay in CSS pixel space per the spec.
///
/// Geometry-sync emission rules per the WICG explainer:
/// - plain nodes: `drawElementImage` auto-runs `updateElementGeometry`
///   (hit stack re-push + a11y sync) — a single `DrawElement` suffices;
/// - `preserve_hit_order` nodes: draw with `preserveElementGeometry: true`
///   and emit `UpdateGeometry(preserveHitTestOrder: true)` only when dirty,
///   so their hit-stack position survives redraws;
/// - clipped nodes: emit `UpdateGeometry(canvasClip)` when dirty (draws
///   never set the clip, auto-geometry only preserves it).
fn flatten(
  node : SceneNode,
  acc : @geom.Mat3,
  ctx : FlattenCtx,
  ops : Array[PlanOp],
) -> Unit {
  match node {
    Html(id~, props~) => {
      let props = match ctx.overrides.get(id.value) {
        Some(overridden) => overridden
        None => props
      }
      let m = acc.mul(props.transform)
      let border = @geom.Rect::border_box(
        origin={ x: 0.0, y: 0.0, },
        size=props.size,
      )
      let aabb = border.transform_aabb(m)
      // Culling: skip leaves whose scene AABB misses the expanded viewport.
      // Using the AABB (not the rotated quad) keeps the test conservative, so
      // culling can never drop a pixel that the full plan would have drawn.
      let visible = match ctx.cull {
        Some(view) => aabb.intersects_inclusive(view)
        None => true
      }
      if !visible {
        ctx.culled[id.value] = ()
        return
      }
      // A leaf that was culled last frame comes back with no browser geometry,
      // so force the explicit `UpdateGeometry` path that `preserve_hit_order`
      // and clip nodes rely on.
      let reappeared = ctx.culled_before.contains(id.value)
      let dirty = ctx.all_dirty ||
        reappeared ||
        ctx.node_dirty.contains(id.value)
      if dirty && (props.preserve_hit_order || props.clip is Some(_)) {
        ops.push(
          UpdateGeometry(
            id~,
            transform=if props.preserve_hit_order { Some(m) } else { None },
            clip=props.clip,
            preserve_hit_order=props.preserve_hit_order,
          ),
        )
      }
      ctx.drawn[id.value] = ()
      if can_draw_as_aabb(m) {
        ops.push(
          DrawElement(
            id~,
            dest=aabb.scaled_by(ctx.dpr),
            src=None,
            preserve_geometry=props.preserve_hit_order,
          ),
        )
      } else {
        // Rotation/shear/mirror: the AABB cannot express the orientation, so
        // hand the full matrix to the renderer and draw in the element's own
        // space.
        ops.push(
          DrawElementTransformed(
            id~,
            m~,
            size=props.size,
            preserve_geometry=props.preserve_hit_order,
          ),
        )
      }
    }
    Group(id~, m~, children~) => {
      if group_is_hidden(id, ctx) {
        return
      }
      let m = match id {
        Some(gid) =>
          match ctx.group_overrides.get(gid.value) {
            Some(overridden) => overridden
            None => m
          }
        None => m
      }
      let child_acc = acc.mul(m)
      let alpha = group_alpha(id, ctx)
      let faded = (alpha - 1.0).abs() > 1.0e-9
      if faded {
        ops.push(PushOpacity(alpha~))
      }
      let owned = owned_paths(id, ctx)
      if owned.length() == 0 {
        for child in z_sorted(children, ctx.overrides) {
          flatten(child, child_acc, ctx, ops)
        }
      } else {
        interleave(children, child_acc, owned, child_acc, ctx, ops)
      }
      if faded {
        ops.push(PopOpacity)
      }
    }
    Clip(id~, m~, rect~, children~) => {
      if group_is_hidden(id, ctx) {
        return
      }
      let m = match id {
        Some(gid) =>
          match ctx.group_overrides.get(gid.value) {
            Some(overridden) => overridden
            None => m
          }
        None => m
      }
      let child_acc = acc.mul(m)
      ops.push(PushClip(m=child_acc, rect~))
      let alpha = group_alpha(id, ctx)
      let faded = (alpha - 1.0).abs() > 1.0e-9
      if faded {
        ops.push(PushOpacity(alpha~))
      }
      let owned = owned_paths(id, ctx)
      if owned.length() == 0 {
        for child in z_sorted(children, ctx.overrides) {
          flatten(child, child_acc, ctx, ops)
        }
      } else {
        interleave(children, child_acc, owned, child_acc, ctx, ops)
      }
      if faded {
        ops.push(PopOpacity)
      }
      ops.push(PopClip)
    }
  }
}

///|
/// Builds the cull rect for `margin` over `viewport` (canvas CSS pixels).
fn cull_rect(viewport : Viewport, margin : Double) -> @geom.Rect {
  @geom.Rect::new(
    x=-margin,
    y=-margin,
    width=viewport.size.width + margin * 2.0,
    height=viewport.size.height + margin * 2.0,
  )
}

///|
/// Whether the viewport differs enough from `previous` to matter for culling.
/// Only the CSS size changes which leaves are visible; `dpr` alone changes
/// device-pixel destinations, which every draw recomputes anyway.
fn viewport_changed(previous : Viewport?, current : Viewport) -> Bool {
  match previous {
    None => true
    Some(prev) =>
      (prev.size.width - current.size.width).abs() > 0.5 ||
      (prev.size.height - current.size.height).abs() > 0.5
  }
}

///|
/// Recursively emits the root children and the root path list in `z` order.
/// Paths and element subtrees share one ordering pass so a grid drawn at
/// `z=-1` cannot end up above a card at `z=0`, which `flatten` alone cannot
/// express (paths are not children of the root group).
fn flatten_root(
  root : SceneNode,
  camera : @geom.Mat3,
  paths : Array[ScenePath],
  ctx : FlattenCtx,
  ops : Array[PlanOp],
) -> Unit {
  match root {
    Group(id~, m~, children~) => {
      if root_group_hidden(root, ctx.hidden) {
        return
      }
      let m = effective_group_matrix(id, m, ctx.group_overrides)
      let base = camera.mul(m)
      let alpha = group_alpha(id, ctx)
      let faded = (alpha - 1.0).abs() > 1.0e-9
      if faded {
        ops.push(PushOpacity(alpha~))
      }
      interleave_root(
        children,
        base,
        owned_paths(id, ctx),
        paths,
        camera,
        ctx,
        ops,
      )
      if faded {
        ops.push(PopOpacity)
      }
    }
    Clip(id~, m~, rect~, children~) => {
      if root_group_hidden(root, ctx.hidden) {
        return
      }
      let m = effective_group_matrix(id, m, ctx.group_overrides)
      let base = camera.mul(m)
      ops.push(PushClip(m=base, rect~))
      let alpha = group_alpha(id, ctx)
      let faded = (alpha - 1.0).abs() > 1.0e-9
      if faded {
        ops.push(PushOpacity(alpha~))
      }
      interleave_root(
        children,
        base,
        owned_paths(id, ctx),
        paths,
        camera,
        ctx,
        ops,
      )
      if faded {
        ops.push(PopOpacity)
      }
      ops.push(PopClip)
    }
    Html(..) => {
      flatten(root, camera, ctx, ops)
      // The root leaf has no `z` of its own to interleave against, so paths
      // follow it, still in their own z order.
      for entry in paths_sorted(paths) {
        if path_draw_visible(entry, camera, ctx) {
          push_path_op(entry, camera, ops)
        }
      }
    }
  }
}

///|
/// Stable z-order of the path list. Same shape as `z_sorted`: the insertion
/// index is folded into the key because `Array::sort_by` is not stable, so
/// two paths at equal `z` keep the order the caller supplied.
fn paths_sorted(paths : Array[ScenePath]) -> Array[ScenePath] {
  let keyed : Array[(Double, Int32, ScenePath)] = []
  for i, entry in paths {
    keyed.push((entry.z, i, entry))
  }
  keyed.sort_by((a, b) => {
    let c = a.0.compare(b.0)
    if c == 0 {
      a.1.compare(b.1)
    } else {
      c
    }
  })
  let out : Array[ScenePath] = []
  for entry in keyed {
    out.push(entry.2)
  }
  out
}

///|
/// Whether a root path can contribute a pixel to the frame when culling is on.
///
/// Paths have no browser geometry to maintain, so a miss just drops the op:
/// nothing to restore when the path comes back. Bounds are conservative
/// (`Path::bounds` includes control points) and are then inflated by the
/// Canvas2D miter limit (10 × half width = 5 × line width from a vertex), so a
/// wide stroke whose centre line sits just outside the viewport still draws.
/// Fill paths have no stroke outset and use the raw bounds.
fn path_draw_visible(
  entry : ScenePath,
  camera : @geom.Mat3,
  ctx : FlattenCtx,
) -> Bool {
  let view = match ctx.cull {
    Some(view) => view
    None => return true
  }
  let bounds = match entry.path.bounds() {
    Some(bounds) => bounds
    // An empty path emits no pixels; keep the op out of the culling decision
    // so the plan shape stays identical to the no-cull case.
    None => return true
  }
  let outset = match entry.style {
    Stroke(style) => style.line_width * 5.0
    Fill(_) => 0.0
  }
  let inflated = @geom.Rect::new(
    x=bounds.x - outset,
    y=bounds.y - outset,
    width=bounds.width + outset * 2.0,
    height=bounds.height + outset * 2.0,
  )
  inflated.transform_aabb(camera.mul(entry.m)).intersects_inclusive(view)
}

///|
/// Emits children and group-owned paths in `z` order. At equal `z`, children
/// keep document order and paint first; paths keep their array order.
fn interleave(
  children : Array[SceneNode],
  base : @geom.Mat3,
  paths : Array[ScenePath],
  path_base : @geom.Mat3,
  ctx : FlattenCtx,
  ops : Array[PlanOp],
) -> Unit {
  let kids = z_sorted(children, ctx.overrides)
  let sorted_paths = paths_sorted(paths)
  let mut ki = 0
  let mut pi = 0
  while ki < kids.length() || pi < sorted_paths.length() {
    let take_path = if ki >= kids.length() {
      true
    } else if pi >= sorted_paths.length() {
      false
    } else {
      let kid_z = node_z(kids[ki], ctx.overrides)
      let path_z = sorted_paths[pi].z
      path_z < kid_z
    }
    if take_path {
      let entry = sorted_paths[pi]
      if path_draw_visible(entry, path_base, ctx) {
        push_path_op(entry, path_base, ops)
      }
      pi += 1
    } else {
      flatten(kids[ki], base, ctx, ops)
      ki += 1
    }
  }
}

///|
/// Root merge for children, root-owned paths, and legacy `set_paths` entries.
/// Legacy entries keep their camera-only base; equal-z priority is children,
/// then root-owned paths, then legacy paths.
fn interleave_root(
  children : Array[SceneNode],
  base : @geom.Mat3,
  owned : Array[ScenePath],
  legacy : Array[ScenePath],
  camera : @geom.Mat3,
  ctx : FlattenCtx,
  ops : Array[PlanOp],
) -> Unit {
  if owned.length() == 0 {
    interleave(children, base, legacy, camera, ctx, ops)
    return
  }
  let kids = z_sorted(children, ctx.overrides)
  let sorted_owned = paths_sorted(owned)
  let sorted_legacy = paths_sorted(legacy)
  let mut ki = 0
  let mut oi = 0
  let mut li = 0
  while ki < kids.length() ||
        oi < sorted_owned.length() ||
        li < sorted_legacy.length() {
    let mut kind = -1
    let mut next_z = 0.0
    if ki < kids.length() {
      kind = 0
      next_z = node_z(kids[ki], ctx.overrides)
    }
    if oi < sorted_owned.length() {
      let z = sorted_owned[oi].z
      if kind < 0 || z.compare(next_z) < 0 {
        kind = 1
        next_z = z
      }
    }
    if li < sorted_legacy.length() {
      let z = sorted_legacy[li].z
      if kind < 0 || z.compare(next_z) < 0 {
        kind = 2
        next_z = z
      }
    }
    if kind == 0 {
      flatten(kids[ki], base, ctx, ops)
      ki += 1
    } else if kind == 1 {
      let entry = sorted_owned[oi]
      if path_draw_visible(entry, base, ctx) {
        push_path_op(entry, base, ops)
      }
      oi += 1
    } else {
      let entry = sorted_legacy[li]
      if path_draw_visible(entry, camera, ctx) {
        push_path_op(entry, camera, ops)
      }
      li += 1
    }
  }
}

///|
/// Emits the plan op for one `ScenePath`, prefixing the camera so paths live
/// in the same scene space as elements.
fn push_path_op(
  entry : ScenePath,
  camera : @geom.Mat3,
  ops : Array[PlanOp],
) -> Unit {
  match entry.style {
    Stroke(style) =>
      ops.push(StrokePath(m=camera.mul(entry.m), path=entry.path, style~))
    Fill(style) =>
      ops.push(FillPath(m=camera.mul(entry.m), path=entry.path, style~))
  }
}

///|
/// Schedules one frame: scene + viewport -> `PaintPlan`. Pure w.r.t. the
/// outside world; the only mutation is consuming the dirty set, so the same
/// scene + dirty state always produces the same plan (property I1).
///
/// `hit_stack` models the canvas hit-test stack (`hit_stack_next`): auto
/// geometry pushes each drawn element to the top, `preserve_hit_order` keeps
/// an existing slot, and hidden/cleared ids drop out.
///
/// Root paths (`set_paths`) interleave with the root children by `z`. With
/// `set_cull` enabled, leaves whose AABB misses the expanded viewport emit no
/// ops and root paths whose stroked bounds miss it emit no path op; with it
/// disabled (default) the output is identical to 0.1 apart from path ops,
/// which are empty unless the caller sets paths.
pub fn Scene::plan_paint(self : Self, viewport : Viewport) -> PaintPlan {
  let ops : Array[PlanOp] = []
  let drawn : Map[Int32, Unit] = Map([])
  let culled : Map[Int32, Unit] = Map([])
  let cull = match self.cull_margin {
    Some(margin) => Some(cull_rect(viewport, margin))
    None => None
  }
  // A viewport change moves the cull window, so newly visible leaves must not
  // inherit "clean, nothing to do" state from the previous plan.
  let all_dirty = self.all_dirty ||
    (cull is Some(_) && viewport_changed(self.last_viewport, viewport))
  let ctx : FlattenCtx = {
    dpr: viewport.dpr,
    all_dirty,
    node_dirty: self.node_dirty,
    overrides: self.props_override,
    group_overrides: self.group_override,
    group_paths: self.group_paths,
    hidden: self.hidden_groups,
    opacity: self.group_opacity,
    drawn,
    cull,
    culled_before: self.culled,
    culled,
  }
  // The camera prefixes the whole scene: scene space -> canvas CSS space.
  flatten_root(self.root, self.camera, self.paths, ctx, ops)
  // Elements that vanished (hidden subtree or culled): drop the browser
  // geometry the previous plan left behind, so the hit stack and a11y stop
  // seeing them. Paths and re-shown subtrees both land here.
  for id, _unit in self.drawn {
    if drawn.get(id) is None {
      ops.push(ClearGeometry(id={ value: id, }))
    }
  }
  let hit_stack = hit_stack_next(self.hit_stack, ops)
  self.hit_stack = hit_stack
  self.drawn = drawn
  self.culled = culled
  self.last_viewport = Some(viewport)
  self.all_dirty = false
  self.node_dirty = Map([])
  { ops, hit_stack, }
}
