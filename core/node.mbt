///|
/// Opaque handle to a drawable DOM element. The core package never touches
/// the DOM: `NodeId` values are allocated by `SceneBuilder` and resolved to
/// elements by the driver layer, which keeps the scheduler pure and
/// testable without a browser.
#derive(Debug, Eq)
pub(all) struct NodeId {
  value : Int32
}

///|
/// Per-element scene properties.
#derive(Debug)
pub(all) struct HtmlProps {
  /// Element border-box size in CSS pixels; required to derive the
  /// `canvasTransform` (property tests I4/I5) and destination rects.
  /// `Stage::bind` observes the element and refreshes this on reflow.
  size : @geom.Size
  /// Element-local transform (CSS pixel space), applied after the
  /// accumulated group transform: `m = acc.mul(transform)`. Dragging and
  /// scaling update this field.
  transform : @geom.Mat3
  /// Explicit paint z-order. Nodes sort ascending by `z`, ties keep document
  /// order; the hit stack follows draw order, except `preserve_hit_order`
  /// nodes keep an existing slot.
  z : Double
  /// Canvas element clip (hit-test clipping) in `canvasTransform` space.
  clip : @geom.Rect?
  /// When true, geometry updates use `preserveHitTestOrder: true` and the
  /// element is drawn with `preserveElementGeometry: true`, keeping its
  /// current hit-test stack position instead of being re-pushed per frame.
  preserve_hit_order : Bool
}

///|
/// Creates props with defaults for the optional fields.
pub fn HtmlProps::make(
  size~ : @geom.Size,
  transform~ : @geom.Mat3 = @geom.Mat3::identity(),
  z~ : Double = 0.0,
  clip~ : @geom.Rect? = None,
  preserve_hit_order~ : Bool = false,
) -> HtmlProps {
  { size, transform, z, clip, preserve_hit_order, }
}

///|
/// Copy of `self` with a replaced transform — the drag/scale hot path.
pub fn HtmlProps::with_transform(
  self : Self,
  transform : @geom.Mat3,
) -> HtmlProps {
  {
    size: self.size,
    transform,
    z: self.z,
    clip: self.clip,
    preserve_hit_order: self.preserve_hit_order,
  }
}

///|
/// A scene-graph node. `Group` composes child transforms (parent applied after
/// child); `Html` is a drawable element leaf.
///
/// A group may carry an id (`SceneBuilder::group_named`) so its transform can
/// be updated later with `Scene::replace_group` — useful for columns, panels
/// and other containers that move as a unit. Ids are allocated by the builder,
/// so a group built with the static `group` constructor is structural only.
#derive(Debug)
pub(all) enum SceneNode {
  Html(id~ : NodeId, props~ : HtmlProps)
  Group(id~ : NodeId?, m~ : @geom.Mat3, children~ : Array[SceneNode])
  /// Rectangular clip group. `rect` lives in this node's local space and is
  /// inherited by the subtree; nested clips intersect.
  Clip(
    id~ : NodeId?,
    m~ : @geom.Mat3,
    rect~ : @geom.Rect,
    children~ : Array[SceneNode],
  )
}

///|
/// The element id of an `Html` leaf; `None` for groups.
pub fn SceneNode::id(self : Self) -> NodeId? {
  match self {
    Html(id~, ..) => Some(id)
    Group(id~, ..) => id
    Clip(id~, ..) => id
  }
}

///|
/// Counts the drawable elements in the subtree rooted at `node`.
pub fn SceneNode::count_html(self : Self) -> Int32 {
  match self {
    Html(..) => 1
    Group(children~, ..) | Clip(children~, ..) => {
      let mut n = 0
      for child in children {
        n += child.count_html()
      }
      n
    }
  }
}
