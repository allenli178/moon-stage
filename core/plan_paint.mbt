///|
/// Paint/hit order key of a node: explicit `z` for leaves, 0 for groups.
fn node_z(node : SceneNode, overrides : Map[Int32, HtmlProps]) -> Double {
  match node {
    Html(id~, props~) =>
      match overrides.get(id.value) {
        Some(overridden) => overridden.z
        None => props.z
      }
    Group(..) => 0.0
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
/// Immutable per-frame inputs shared by the recursion.
priv struct FlattenCtx {
  dpr : Double
  all_dirty : Bool
  node_dirty : Map[Int32, Unit]
  overrides : Map[Int32, HtmlProps]
  group_overrides : Map[Int32, @geom.Mat3]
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
  draw_order : Array[NodeId],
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
      draw_order.push(id)
    }
    Group(id~, m~, children~) => {
      let m = match id {
        Some(gid) =>
          match ctx.group_overrides.get(gid.value) {
            Some(overridden) => overridden
            None => m
          }
        None => m
      }
      let child_acc = acc.mul(m)
      for child in z_sorted(children, ctx.overrides) {
        flatten(child, child_acc, ctx, ops, draw_order)
      }
    }
  }
}

///|
/// Schedules one frame: scene + viewport -> `PaintPlan`. Pure w.r.t. the
/// outside world; the only mutation is consuming the dirty set, so the same
/// scene + dirty state always produces the same plan (property I1).
///
/// `hit_stack` is the reverse paint order: with auto geometry, each drawn
/// element is pushed onto the top of the canvas hit-test stack in draw
/// order, so the last drawn (front-most in z) is hit-tested first.
pub fn Scene::plan_paint(self : Self, viewport : Viewport) -> PaintPlan {
  let ops : Array[PlanOp] = []
  let draw_order : Array[NodeId] = []
  let ctx : FlattenCtx = {
    dpr: viewport.dpr,
    all_dirty: self.all_dirty,
    node_dirty: self.node_dirty,
    overrides: self.props_override,
    group_overrides: self.group_override,
  }
  // The camera prefixes the whole scene: scene space -> canvas CSS space.
  flatten(self.root, self.camera, ctx, ops, draw_order)
  self.all_dirty = false
  self.node_dirty = Map([])
  { ops, hit_stack: draw_order.rev(), }
}
