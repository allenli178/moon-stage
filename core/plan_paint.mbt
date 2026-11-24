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
      PushClip(..) | PopClip | PushOpacity(..) | PopOpacity => ()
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
  hidden : Map[Int32, Bool]
  opacity : Map[Int32, Double]
  /// Filled with every id drawn by this plan.
  drawn : Map[Int32, Unit]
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
      let dirty = ctx.all_dirty || ctx.node_dirty.contains(id.value)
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
      if m.is_axis_aligned() {
        ops.push(
          DrawElement(
            id~,
            dest=border.transform_aabb(m).scaled_by(ctx.dpr),
            src=None,
            preserve_geometry=props.preserve_hit_order,
          ),
        )
      } else {
        // Rotation/shear: the AABB would stretch the snapshot, so hand the
        // full matrix to the renderer and draw in the element's own space.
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
      for child in z_sorted(children, ctx.overrides) {
        flatten(child, child_acc, ctx, ops)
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
      for child in z_sorted(children, ctx.overrides) {
        flatten(child, child_acc, ctx, ops)
      }
      if faded {
        ops.push(PopOpacity)
      }
      ops.push(PopClip)
    }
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
pub fn Scene::plan_paint(self : Self, viewport : Viewport) -> PaintPlan {
  let ops : Array[PlanOp] = []
  let drawn : Map[Int32, Unit] = Map([])
  let ctx : FlattenCtx = {
    dpr: viewport.dpr,
    all_dirty: self.all_dirty,
    node_dirty: self.node_dirty,
    overrides: self.props_override,
    group_overrides: self.group_override,
    hidden: self.hidden_groups,
    opacity: self.group_opacity,
    drawn,
  }
  // The camera prefixes the whole scene: scene space -> canvas CSS space.
  flatten(self.root, self.camera, ctx, ops)
  // Elements that vanished (hidden subtree): drop the browser geometry the
  // previous plan left behind, so the hit stack and a11y stop seeing them.
  for id, _unit in self.drawn {
    if drawn.get(id) is None {
      ops.push(ClearGeometry(id={ value: id, }))
    }
  }
  let hit_stack = hit_stack_next(self.hit_stack, ops)
  self.hit_stack = hit_stack
  self.drawn = drawn
  self.all_dirty = false
  self.node_dirty = Map([])
  { ops, hit_stack, }
}
