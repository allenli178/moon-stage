///|
/// One unit of per-frame work emitted by `Scene::plan_paint`. Pure data:
/// runners (real canvas / DOM overlay fallback) execute plans without
/// inspecting the scene, which is what makes the scheduler property-testable.
#derive(Debug)
pub(all) enum PlanOp {
  /// Draws the element's latest snapshot into the 2D context at `dest`
  /// (canvas grid / device pixels). With `preserve_geometry=false` the
  /// browser also runs `updateElementGeometry` so hit testing and a11y
  /// geometry stay in sync.
  DrawElement(
    id~ : NodeId,
    dest~ : @geom.Rect,
    src~ : @geom.Rect?,
    preserve_geometry~ : Bool,
  )
  /// Draws an element whose transform rotates or skews it. `m` maps the
  /// element's border box (local origin, CSS pixels) to canvas CSS pixels;
  /// renderers apply `m` as the context transform and draw at
  /// `(0, 0, size.width, size.height)`. The browser's automatic geometry
  /// sync then records the rotated quad for hit testing and a11y.
  DrawElementTransformed(
    id~ : NodeId,
    m~ : @geom.Mat3,
    size~ : @geom.Size,
    preserve_geometry~ : Bool,
  )
  /// Manual geometry sync: sets `canvasTransform` (canvas CSS pixel space,
  /// `None` = keep the browser-derived value) and optionally `canvasClip`.
  /// Mandatory on WebGL/WebGPU paths and for `preserveHitTestOrder`/clip
  /// management on the 2D path.
  UpdateGeometry(
    id~ : NodeId,
    transform~ : @geom.Mat3?,
    clip~ : @geom.Rect?,
    preserve_hit_order~ : Bool,
  )
  /// Clears all canvas geometry state for the element.
  ClearGeometry(id~ : NodeId)
  /// Pushes a rendering clip for the ops that follow: `m` maps the clip's
  /// local space to canvas CSS pixels and `rect` is in that local space.
  PushClip(m~ : @geom.Mat3, rect~ : @geom.Rect)
  /// Pops the most recent clip (balanced with `PushClip`).
  PopClip
  /// Multiplies the drawing alpha for the ops that follow (0..1). Renderers
  /// stack these; hit testing is unaffected (like CSS opacity).
  PushOpacity(alpha~ : Double)
  /// Pops the most recent opacity (balanced with `PushOpacity`).
  PopOpacity
}

///|
/// The per-frame work plan. `hit_stack` lists element ids front-most first,
/// following the canvas hit-test stack semantics: auto geometry pushes an
/// element to the top, `preserveHitTestOrder` keeps an existing slot, and
/// `clearElementGeometry` removes it (`hit_stack_next` is the pure model).
#derive(Debug)
pub(all) struct PaintPlan {
  ops : Array[PlanOp]
  hit_stack : Array[NodeId]
}

///|
pub fn PlanOp::approx_eq(
  self : Self,
  other : PlanOp,
  eps~ : Double = 1.0e-9,
) -> Bool {
  match (self, other) {
    (
      DrawElement(id~, dest~, src~, preserve_geometry~),
      DrawElement(id=id2, dest=dest2, src=src2, preserve_geometry=pg2),
    ) =>
      id == id2 &&
      preserve_geometry == pg2 &&
      dest.approx_eq(dest2, eps~) &&
      @geom.Rect::opt_approx_eq(src, src2, eps~)
    (
      DrawElementTransformed(id~, m~, size~, preserve_geometry~),
      DrawElementTransformed(id=id2, m=m2, size=size2, preserve_geometry=pg2),
    ) =>
      id == id2 &&
      preserve_geometry == pg2 &&
      m.approx_eq(m2, eps~) &&
      (size.width - size2.width).abs() <= eps &&
      (size.height - size2.height).abs() <= eps
    (
      UpdateGeometry(id~, transform~, clip~, preserve_hit_order~),
      UpdateGeometry(id=id2, transform=t2, clip=clip2, preserve_hit_order=ph2),
    ) =>
      id == id2 &&
      preserve_hit_order == ph2 &&
      @geom.Mat3::opt_approx_eq(transform, t2, eps~) &&
      @geom.Rect::opt_approx_eq(clip, clip2, eps~)
    (ClearGeometry(id~), ClearGeometry(id=id2)) => id == id2
    (PushClip(m~, rect~), PushClip(m=m2, rect=r2)) =>
      m.approx_eq(m2, eps~) && rect.approx_eq(r2, eps~)
    (PopClip, PopClip) => true
    (PushOpacity(alpha~), PushOpacity(alpha=alpha2)) =>
      (alpha - alpha2).abs() <= eps
    (PopOpacity, PopOpacity) => true
    (_, _) => false
  }
}

///|
/// Structural comparison with float tolerance, for tests and for detecting
/// no-op frames.
pub fn PaintPlan::approx_eq(
  self : Self,
  other : PaintPlan,
  eps~ : Double = 1.0e-9,
) -> Bool {
  if self.ops.length() != other.ops.length() {
    return false
  }
  if self.hit_stack.length() != other.hit_stack.length() {
    return false
  }
  for i, op in self.ops {
    if !op.approx_eq(other.ops[i], eps~) {
      return false
    }
  }
  for i, id in self.hit_stack {
    if !(id == other.hit_stack[i]) {
      return false
    }
  }
  true
}

///|
/// The ids of elements drawn this frame, in paint order (back-to-front).
pub fn PaintPlan::draw_order(self : Self) -> Array[NodeId] {
  let ids : Array[NodeId] = []
  for op in self.ops {
    match op {
      DrawElement(id~, ..) => ids.push(id)
      DrawElementTransformed(id~, ..) => ids.push(id)
      _ => ()
    }
  }
  ids
}
