///|
/// Canvas viewport: CSS pixel size plus the device scale factor mapping CSS
/// pixels onto the canvas grid (device pixels, tracked via
/// `device-pixel-content-box` resize observation).
#derive(Debug)
pub(all) struct Viewport {
  size : @geom.Size
  dpr : Double
}

///|
/// Allocates `NodeId`s for scene construction. Ids are unique per builder,
/// so build each scene with a fresh builder.
#derive(Debug)
pub struct SceneBuilder {
  priv mut next_id : Int32
}

///|
pub fn SceneBuilder::new() -> SceneBuilder {
  { next_id: 0, }
}

///|
fn SceneBuilder::alloc(self : Self) -> NodeId {
  let id = { value: self.next_id, }
  self.next_id += 1
  id
}

///|
/// Allocates a fresh id and wraps it into an `Html` leaf.
pub fn SceneBuilder::html(self : Self, props : HtmlProps) -> SceneNode {
  Html(id=self.alloc(), props~)
}

///|
/// Structural group: no id, so its transform is fixed at construction. Cheap
/// and enough for layout-only nesting.
pub fn SceneBuilder::group(
  m : @geom.Mat3,
  children : Array[SceneNode],
) -> SceneNode {
  Group(id=None, m~, children~)
}

///|
/// Structural clip group: no id, transform and clip fixed at construction.
pub fn SceneBuilder::clip(
  m : @geom.Mat3,
  rect : @geom.Rect,
  children : Array[SceneNode],
) -> SceneNode {
  Clip(id=None, m~, rect~, children~)
}

///|
/// Clip group with an id, so `Scene::replace_group` can move it later.
pub fn SceneBuilder::clip_named(
  self : Self,
  m : @geom.Mat3,
  rect : @geom.Rect,
  children : Array[SceneNode],
) -> SceneNode {
  Clip(id=Some(self.alloc()), m~, rect~, children~)
}

///|
/// Allocates an id for the group so `Scene::replace_group` can move it later
/// (a column, a panel, a camera rig). `node.id()` returns that id.
pub fn SceneBuilder::group_named(
  self : Self,
  m : @geom.Mat3,
  children : Array[SceneNode],
) -> SceneNode {
  Group(id=Some(self.alloc()), m~, children~)
}

///|
/// A mutable scene graph with dirty tracking. Structural changes go through
/// `Scene::new` (`Stage::set_scene`); per-node updates go through
/// `replace_props` / `replace_props_many`, which write into an override table
/// in O(1) per node instead of rebuilding the tree. Both feed the dirty set
/// that `plan_paint` consumes to decide which elements need explicit
/// `UpdateGeometry` ops.
#derive(Debug)
pub struct Scene {
  priv root : SceneNode
  /// Everything dirty — set on construction and full rebuilds; consumed
  /// (reset) by the first `plan_paint` afterwards.
  priv mut all_dirty : Bool
  /// Per-node dirty flags since the last plan; consumed by `plan_paint`.
  priv mut node_dirty : Map[Int32, Unit]
  /// Props applied on top of the tree (drag/scale/size hot path). The tree
  /// keeps the props captured at build time, so an update costs one map
  /// write and the paint plan reads through this table.
  priv props_override : Map[Int32, HtmlProps]
  /// Props captured at construction, indexed by id — makes `props` and the
  /// "does this id exist" check O(1) even for nodes that were never updated.
  priv base_props : Map[Int32, HtmlProps]
  /// Scene-space -> canvas transform applied before the root (pan/zoom).
  priv mut camera : @geom.Mat3
  /// Transforms of `group_named` groups, applied on top of the tree.
  priv group_override : Map[Int32, @geom.Mat3]
  /// Group transforms captured at construction, for O(1) existence checks.
  priv base_groups : Map[Int32, @geom.Mat3]
  /// Live hit-test stack model (front-most first), carried across frames so
  /// `preserve_hit_order` keeps its slot. Reset when the scene is rebuilt.
  priv mut hit_stack : Array[NodeId]
  /// Named groups hidden from painting/hit testing (`set_group_visible`).
  priv hidden_groups : Map[Int32, Bool]
  /// Per-group alpha multipliers (`set_group_opacity`).
  priv group_opacity : Map[Int32, Double]
  /// Element ids drawn by the previous plan, so hiding a subtree can clear
  /// the geometry the browser still holds for it.
  priv mut drawn : Map[Int32, Unit]
  /// Root-level paths (`set_paths`), merged with the root children by `z`.
  priv mut paths : Array[ScenePath]
  /// Paths owned by named groups, painted with that group's inherited state.
  priv group_paths : Map[Int32, Array[ScenePath]]
  /// Viewport cull margin in CSS pixels; `None` disables culling entirely,
  /// which keeps 0.1 behaviour byte-for-byte.
  priv mut cull_margin : Double?
  /// Element ids culled by the previous plan. A leaf that reappears must be
  /// treated as dirty so its geometry (`preserve_hit_order`, `clip`, a11y)
  /// is re-emitted instead of assumed unchanged.
  priv mut culled : Map[Int32, Unit]
  /// Viewport of the previous plan, so a resize/zoom can mark the scene dirty
  /// when culling is on (otherwise newly visible leaves stay un-drawn).
  priv mut last_viewport : Viewport?
}

///|
fn root_group_hidden(root : SceneNode, hidden : Map[Int32, Bool]) -> Bool {
  match root {
    Html(..) => false
    Group(id~, ..) | Clip(id~, ..) =>
      match id {
        Some(gid) => hidden.get(gid.value) == Some(true)
        None => false
      }
  }
}

///|
fn effective_group_matrix(
  id : NodeId?,
  base : @geom.Mat3,
  overrides : Map[Int32, @geom.Mat3],
) -> @geom.Mat3 {
  match id {
    Some(gid) =>
      match overrides.get(gid.value) {
        Some(overridden) => overridden
        None => base
      }
    None => base
  }
}

///|
fn collect_props(node : SceneNode, out : Map[Int32, HtmlProps]) -> Unit {
  match node {
    Html(id~, props~) => out[id.value] = props
    Group(children~, ..) | Clip(children~, ..) =>
      for child in children {
        collect_props(child, out)
      }
  }
}

///|
fn collect_groups(node : SceneNode, out : Map[Int32, @geom.Mat3]) -> Unit {
  match node {
    Html(..) => ()
    Group(id~, m~, children~) | Clip(id~, m~, children~, ..) => {
      match id {
        Some(gid) => out[gid.value] = m
        None => ()
      }
      for child in children {
        collect_groups(child, out)
      }
    }
  }
}

///|
pub fn Scene::new(root~ : SceneNode) -> Scene {
  let base_props : Map[Int32, HtmlProps] = Map([])
  collect_props(root, base_props)
  let base_groups : Map[Int32, @geom.Mat3] = Map([])
  collect_groups(root, base_groups)
  {
    root,
    all_dirty: true,
    node_dirty: Map([]),
    props_override: Map([]),
    base_props,
    camera: @geom.Mat3::identity(),
    group_override: Map([]),
    base_groups,
    hit_stack: [],
    hidden_groups: Map([]),
    group_opacity: Map([]),
    drawn: Map([]),
    paths: [],
    group_paths: Map([]),
    cull_margin: None,
    culled: Map([]),
    last_viewport: None,
  }
}

///|
/// Total number of drawable elements in this scene.
pub fn Scene::size(self : Self) -> Int32 {
  self.root.count_html()
}

///|
/// Replaces the props of the `Html` node with `id`, keeping tree shape.
/// Marks the node dirty. Returns false when `id` is not present.
///
/// O(1): the value lands in the props override table, so dragging a node in
/// a large scene no longer rebuilds the whole tree per pointer event.
pub fn Scene::replace_props(
  self : Self,
  id : NodeId,
  props : HtmlProps,
) -> Bool {
  if self.base_props.get(id.value) is None {
    return false
  }
  self.props_override[id.value] = props
  self.node_dirty[id.value] = ()
  true
}

///|
/// Replaces several nodes' props in one call (group drag, multi-select,
/// batched resize). Unknown ids are skipped; returns how many updates landed.
/// Renderers pair this with a single repaint.
pub fn Scene::replace_props_many(
  self : Self,
  updates : Array[(NodeId, HtmlProps)],
) -> Int32 {
  let mut applied = 0
  for update in updates {
    let id = update.0
    if self.base_props.get(id.value) is Some(_) {
      self.props_override[id.value] = update.1
      self.node_dirty[id.value] = ()
      applied += 1
    }
  }
  applied
}

///|
/// Sets the scene -> canvas camera (pan/zoom). Marks every node dirty so
/// `preserve_hit_order` geometry is re-emitted with the new transform.
pub fn Scene::set_camera(self : Self, m : @geom.Mat3) -> Unit {
  self.camera = m
  self.all_dirty = true
}

///|
/// Current camera transform (identity by default).
pub fn Scene::camera(self : Self) -> @geom.Mat3 {
  self.camera
}

///|
/// Shows or hides an id-bearing group (`group_named` / `clip_named`) and its
/// whole subtree. Hidden subtrees emit no draw ops; elements that were drawn
/// before get a `ClearGeometry` so browser hit testing/a11y drop them too.
/// Returns false for unknown ids and structural (id-less) groups.
pub fn Scene::set_group_visible(
  self : Self,
  id : NodeId,
  visible : Bool,
) -> Bool {
  if self.base_groups.get(id.value) is None {
    return false
  }
  self.hidden_groups[id.value] = !visible
  self.all_dirty = true
  true
}

///|
/// Sets an id-bearing group's opacity (clamped to 0..1). Children multiply
/// this with their own group's value. Rendering uses per-element alpha on the
/// canvas, so overlapping children are not composited as one layer; hit
/// testing is intentionally unchanged (CSS opacity behaves the same way).
pub fn Scene::set_group_opacity(
  self : Self,
  id : NodeId,
  alpha : Double,
) -> Bool {
  if self.base_groups.get(id.value) is None {
    return false
  }
  self.group_opacity[id.value] = alpha.clamp(min=0.0, max=1.0)
  self.all_dirty = true
  true
}

///|
/// Replaces an id-bearing group's transform (`SceneBuilder::group_named`).
/// Marks the scene dirty because every descendant dest moves. Returns false
/// for unknown ids and for structural (id-less) groups.
pub fn Scene::replace_group(self : Self, id : NodeId, m : @geom.Mat3) -> Bool {
  if self.base_groups.get(id.value) is None {
    return false
  }
  self.group_override[id.value] = m
  self.all_dirty = true
  true
}

///|
/// Current props of the `Html` node with `id`; `None` for missing ids.
pub fn Scene::props(self : Self, id : NodeId) -> HtmlProps? {
  match self.props_override.get(id.value) {
    Some(props) => Some(props)
    None => self.base_props.get(id.value)
  }
}

///|
/// Replaces the root-level path list (`ScenePath`). Paths paint interleaved
/// with the root children according to `z`, under the scene camera, so a
/// node editor can draw its grid and edges from the same plan that positions
/// the DOM nodes.
///
/// Paths stay at the root by design: `SceneNode` is a frozen 0.1 shape and a
/// new variant would break exhaustive matches in user code. Fold a group's
/// transform into `ScenePath.m` to place a path inside it.
///
/// Marks the scene dirty because every path contributes ops to the next plan.
///
/// Ownership: the **array** is copied, so a caller may reuse its buffer. Each
/// `ScenePath` keeps the `Path` it was built with by value, and `Path.cmds` is
/// a shared `Array` (a `pub(all)` field), so mutating a `Path` after handing it
/// over still changes the scene. Treat paths as immutable once submitted.
pub fn Scene::set_paths(self : Self, paths : Array[ScenePath]) -> Unit {
  // Take a copy: the scene keeps this list across frames, and callers commonly
  // build it from a reusable buffer. Aliasing would let a later mutation change
  // a plan that was already scheduled.
  let owned : Array[ScenePath] = []
  for entry in paths {
    owned.push(entry)
  }
  self.paths = owned
  self.all_dirty = true
}

///|
/// The current root-level path list.
///
/// Returns a **copy**: the scene owns its list, and handing out the internal
/// array would let a caller mutate a plan that is already scheduled. This
/// matches the ownership rule `set_paths` follows in the other direction.
pub fn Scene::paths(self : Self) -> Array[ScenePath] {
  let out : Array[ScenePath] = []
  for entry in self.paths {
    out.push(entry)
  }
  out
}

///|
/// Replaces the paths owned by a named group or clip. The list is copied and
/// inherits the group's transform, clipping, visibility, and opacity. An empty
/// list removes the group's paths. Returns false without mutation for unknown
/// ids, element ids, and structural groups without ids.
///
/// Ownership follows `set_paths`: the array is copied, but each `Path` is
/// kept by value and its `cmds` array is shared, so treat a submitted path as
/// immutable.
pub fn Scene::set_group_paths(
  self : Self,
  gid : NodeId,
  paths : Array[ScenePath],
) -> Bool {
  if self.base_groups.get(gid.value) is None {
    return false
  }
  if paths.length() == 0 {
    self.group_paths.remove(gid.value)
  } else {
    let owned : Array[ScenePath] = []
    for entry in paths {
      owned.push(entry)
    }
    self.group_paths[gid.value] = owned
  }
  self.all_dirty = true
  true
}

///|
/// Enables viewport culling with a margin in CSS pixels, or disables it with
/// `None` (the default).
///
/// With culling on, an `Html` leaf whose scene AABB misses the viewport
/// expanded by `margin` emits no draw op. Because such a leaf also drops out
/// of the drawn set, the existing teardown path runs `ClearGeometry` and the
/// hit stack forgets it — no extra bookkeeping per frame.
///
/// Root paths (`set_paths`) are culled as well, by their own conservative
/// rule: the path bounds inflated by the Canvas2D miter limit, transformed by
/// `camera × ScenePath.m`, must meet the same expanded viewport. Paths have no
/// browser geometry, so a culled path is just an omitted op.
///
/// `margin` buys hysteresis: panning by less than the margin does not flip
/// membership, which keeps a continuous gesture from re-binding elements
/// every pointer move. 64-200 px is a sensible range for a pan/zoom canvas.
///
/// Negative or NaN margins disable culling (treated as `None`).
pub fn Scene::set_cull(self : Self, margin : Double?) -> Unit {
  self.cull_margin = match margin {
    Some(m) => if m.is_nan() || m < 0.0 { None } else { Some(m) }
    None => None
  }
  self.all_dirty = true
}

///|
/// The current cull margin (`None` when culling is off).
pub fn Scene::cull_margin(self : Self) -> Double? {
  self.cull_margin
}
