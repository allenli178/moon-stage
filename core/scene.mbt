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
/// Groups don't need ids, so this constructor is static: it only composes
/// a transform over already-built children.
pub fn SceneBuilder::group(
  m : @geom.Mat3,
  children : Array[SceneNode],
) -> SceneNode {
  Group(m~, children~)
}

///|
/// A mutable scene graph with dirty tracking. Mutation happens through
/// `replace_props` (drag/scale hot path) and full `Scene::new` rebuilds
/// (`Stage::set_scene`); both feed the dirty set that `plan_paint` consumes
/// to decide which elements need explicit `UpdateGeometry` ops.
#derive(Debug)
pub struct Scene {
  priv mut root : SceneNode
  /// Everything dirty — set on construction and full rebuilds; consumed
  /// (reset) by the first `plan_paint` afterwards.
  priv mut all_dirty : Bool
  /// Per-node dirty flags since the last plan; consumed by `plan_paint`.
  priv mut node_dirty : Map[Int32, Unit]
}

///|
pub fn Scene::new(root~ : SceneNode) -> Scene {
  { root, all_dirty: true, node_dirty: Map([]), }
}

///|
/// Total number of drawable elements in this scene.
pub fn Scene::size(self : Self) -> Int32 {
  self.root.count_html()
}

///|
/// Replaces the props of the `Html` node with `id`, keeping tree shape.
/// Marks the node dirty. Returns false when `id` is not present.
pub fn Scene::replace_props(
  self : Self,
  id : NodeId,
  props : HtmlProps,
) -> Bool {
  match replace_props_in(self.root, id, props) {
    Some(new_root) => {
      self.root = new_root
      self.node_dirty[id.value] = ()
      true
    }
    None => false
  }
}

///|
fn replace_props_in(
  node : SceneNode,
  id : NodeId,
  props : HtmlProps,
) -> SceneNode? {
  match node {
    Html(id=nid, props=_) =>
      if nid == id {
        Some(Html(id~, props~))
      } else {
        None
      }
    Group(m~, children~) => {
      let mut changed = false
      let new_children : Array[SceneNode] = []
      for child in children {
        match replace_props_in(child, id, props) {
          Some(new_child) => {
            new_children.push(new_child)
            changed = true
          }
          None => new_children.push(child)
        }
      }
      if changed {
        Some(Group(m~, children=new_children))
      } else {
        None
      }
    }
  }
}

///|
/// Current props of the `Html` node with `id`; `None` for missing ids.
pub fn Scene::props(self : Self, id : NodeId) -> HtmlProps? {
  find_props(self.root, id)
}

///|
fn find_props(node : SceneNode, id : NodeId) -> HtmlProps? {
  match node {
    Html(id=nid, props~) => if nid == id { Some(props) } else { None }
    Group(m=_, children~) => {
      for child in children {
        let found = find_props(child, id)
        if found is Some(_) {
          return found
        }
      }
      None
    }
  }
}
