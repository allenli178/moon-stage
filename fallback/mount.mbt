///|
/// A mounted runtime, whichever backend the browser supports.
///
/// `mount_any` prefers the canvas backend (real HTML-in-Canvas) and falls
/// back to the DOM overlay when the API is missing. Both execute the same
/// `PaintPlan`, so scene code stays backend-agnostic.
pub enum Mounted {
  Canvas(@stage.Stage)
  Overlay(OverlayStage)
}

///|
fn try_canvas_mount(canvas : @driver.HtmlCanvasElement) -> @stage.Stage? {
  fn attempt() -> @stage.Stage? raise {
    Some(@stage.Stage::mount(canvas))
  }

  attempt() catch {
    _ => None
  }
}

///|
/// Mounts the best available backend: canvas snapshots when HTML-in-Canvas is
/// available, otherwise the DOM overlay stacked over `canvas`. Raises
/// `Context2dUnavailable` when the canvas has no 2D context (both backends
/// need one for background chrome).
pub fn mount_any(
  canvas~ : @driver.HtmlCanvasElement,
  overlay~ : @driver.Element,
) -> Mounted raise {
  if canvas.get_context_2d() is None {
    raise @stage.StageError::Context2dUnavailable
  }
  match try_canvas_mount(canvas) {
    Some(stage) => Mounted::Canvas(stage)
    None => Mounted::Overlay(OverlayStage::mount(canvas~, overlay~))
  }
}

///|
/// Mounts the DOM-overlay backend explicitly, wrapped as `Mounted`. Demos and
/// differential tests use it on browsers that do support the canvas API but
/// should exercise the fallback anyway.
pub fn mount_overlay(
  canvas~ : @driver.HtmlCanvasElement,
  overlay~ : @driver.Element,
) -> Mounted raise {
  Mounted::Overlay(OverlayStage::mount(canvas~, overlay~))
}

///|
/// `"canvas"` or `"overlay"` — for logging and for tests that assert which
/// path a browser took.
pub fn Mounted::backend(self : Self) -> String {
  match self {
    Canvas(_) => "canvas"
    Overlay(_) => "overlay"
  }
}

///|
/// The canvas stage, when that backend was selected.
pub fn Mounted::as_canvas(self : Self) -> @stage.Stage? {
  match self {
    Canvas(stage) => Some(stage)
    Overlay(_) => None
  }
}

///|
/// The overlay stage, when that backend was selected.
pub fn Mounted::as_overlay(self : Self) -> OverlayStage? {
  match self {
    Canvas(_) => None
    Overlay(stage) => Some(stage)
  }
}

///|
pub fn Mounted::bind(
  self : Self,
  id~ : @core.NodeId,
  element~ : @driver.Element,
) -> Unit {
  match self {
    Canvas(stage) => stage.bind(id~, element~)
    Overlay(stage) => stage.bind(id~, element~)
  }
}

///|
pub fn Mounted::set_scene(self : Self, root~ : @core.SceneNode) -> Unit {
  match self {
    Canvas(stage) => stage.set_scene(root~)
    Overlay(stage) => stage.set_scene(root~)
  }
}

///|
pub fn Mounted::set_props(
  self : Self,
  id~ : @core.NodeId,
  props~ : @core.HtmlProps,
) -> Bool {
  match self {
    Canvas(stage) => stage.set_props(id~, props~)
    Overlay(stage) => stage.set_props(id~, props~)
  }
}

///|
pub fn Mounted::set_props_many(
  self : Self,
  updates : Array[(@core.NodeId, @core.HtmlProps)],
) -> Int32 {
  match self {
    Canvas(stage) => stage.set_props_many(updates)
    Overlay(stage) => stage.set_props_many(updates)
  }
}

///|
pub fn Mounted::props(self : Self, id : @core.NodeId) -> @core.HtmlProps? {
  match self {
    Canvas(stage) => stage.props(id)
    Overlay(stage) => stage.props(id)
  }
}

///|
pub fn Mounted::hit_test(self : Self, css : @geom.Vec2) -> @core.NodeId? {
  match self {
    Canvas(stage) => stage.hit_test(css)
    Overlay(stage) => stage.hit_test(css)
  }
}

///|
pub fn Mounted::hit_paths(
  self : Self,
  css : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[@core.PathHit] {
  match self {
    Canvas(stage) => stage.hit_paths(css, tolerance~)
    Overlay(stage) => stage.hit_paths(css, tolerance~)
  }
}

///|
pub fn Mounted::hit_group_paths(
  self : Self,
  id : @core.NodeId,
  css : @geom.Vec2,
  tolerance~ : Double = 4.0,
) -> Array[@core.PathHit] {
  match self {
    Canvas(stage) => stage.hit_group_paths(id, css, tolerance~)
    Overlay(stage) => stage.hit_group_paths(id, css, tolerance~)
  }
}

///|
pub fn Mounted::set_camera(self : Self, m : @geom.Mat3) -> Unit {
  match self {
    Canvas(stage) => stage.set_camera(m)
    Overlay(stage) => stage.set_camera(m)
  }
}

///|
pub fn Mounted::camera(self : Self) -> @geom.Mat3 {
  match self {
    Canvas(stage) => stage.camera()
    Overlay(stage) => stage.camera()
  }
}

///|
pub fn Mounted::set_group_transform(
  self : Self,
  id : @core.NodeId,
  m : @geom.Mat3,
) -> Bool {
  match self {
    Canvas(stage) => stage.set_group_transform(id, m)
    Overlay(stage) => stage.set_group_transform(id, m)
  }
}

///|
pub fn Mounted::set_group_paths(
  self : Self,
  id : @core.NodeId,
  paths : Array[@core.ScenePath],
) -> Bool {
  match self {
    Canvas(stage) => stage.set_group_paths(id, paths)
    Overlay(stage) => stage.set_group_paths(id, paths)
  }
}

///|
pub fn Mounted::set_group_visible(
  self : Self,
  id : @core.NodeId,
  visible : Bool,
) -> Bool {
  match self {
    Canvas(stage) => stage.set_group_visible(id, visible)
    Overlay(stage) => stage.set_group_visible(id, visible)
  }
}

///|
pub fn Mounted::set_group_opacity(
  self : Self,
  id : @core.NodeId,
  alpha : Double,
) -> Bool {
  match self {
    Canvas(stage) => stage.set_group_opacity(id, alpha)
    Overlay(stage) => stage.set_group_opacity(id, alpha)
  }
}

///|
pub fn Mounted::dest_of(self : Self, id : @core.NodeId) -> @geom.Rect? {
  match self {
    Canvas(stage) => stage.dest_of(id)
    Overlay(stage) => stage.dest_of(id)
  }
}

///|
pub fn Mounted::viewport(self : Self) -> @core.Viewport {
  match self {
    Canvas(stage) => stage.viewport()
    Overlay(stage) => stage.viewport()
  }
}

///|
pub fn Mounted::set_overlay_rect(self : Self, rect~ : @geom.Rect?) -> Unit {
  match self {
    Canvas(stage) => stage.set_overlay_rect(rect~)
    Overlay(stage) => stage.set_overlay_rect(rect~)
  }
}

///|
/// Stops observers/handlers on the active backend.
pub fn Mounted::unmount(self : Self) -> Unit {
  match self {
    Canvas(stage) => stage.unmount()
    Overlay(stage) => stage.unmount()
  }
}

///|
/// Replaces the scene's root-level paths on whichever backend is mounted.
pub fn Mounted::set_paths(self : Self, paths : Array[@core.ScenePath]) -> Unit {
  match self {
    Canvas(stage) => stage.set_paths(paths)
    Overlay(overlay) => overlay.set_paths(paths)
  }
}

///|
/// Enables or disables viewport culling on whichever backend is mounted.
pub fn Mounted::set_cull(self : Self, margin : Double?) -> Unit {
  match self {
    Canvas(stage) => stage.set_cull(margin)
    Overlay(overlay) => overlay.set_cull(margin)
  }
}

///|
/// The overlay container when the overlay backend is mounted, so a demo can
/// attach pointer tracking to the element that actually hosts the cards.
/// `None` on the canvas backend.
pub fn Mounted::overlay_host(self : Self) -> @driver.Element? {
  match self {
    Canvas(_) => None
    Overlay(overlay) => Some(overlay.host())
  }
}
