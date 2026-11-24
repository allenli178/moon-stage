///|
/// W4 demo: one scene, two backends. `mount_any` prefers HTML-in-Canvas and
/// falls back to the DOM overlay; both execute the same `PaintPlan`, so the
/// drag code below is backend-agnostic.
///
/// Open with `?backend=overlay` to force the fallback on a browser that does
/// support the canvas API (useful for differential demos and CI on browsers
/// without the API).
///
/// `?selftest=1` drags card0 through scripted pointer events and asserts the
/// dest rect moved by exactly (40, 25) CSS pixels on whichever backend ran.

///|
priv struct Demo {
  mounted : @fb.Mounted
  /// Event host: the canvas for the canvas backend, the overlay div for the
  /// fallback backend (both are stacked, so the coordinate space matches).
  host : @driver.Element
  /// First card, used by the clip check.
  card0 : @driver.Element
  /// Named root group, used by the visibility check.
  root_group : @core.NodeId
  mut drag : @core.NodeId?
  mut grab : @geom.Vec2
  mut origin_x : Double
  mut origin_y : Double
}

///|
extern "js" fn dispatch_pointer(
  host : @driver.Element,
  kind : String,
  x : Double,
  y : Double,
) -> Unit =
  #| (host, kind, x, y) => {
  #|   const r = host.getBoundingClientRect()
  #|   host.dispatchEvent(new PointerEvent(kind, {
  #|     bubbles: true,
  #|     composed: true,
  #|     pointerId: 1,
  #|     button: 0,
  #|     buttons: kind === 'pointerup' ? 0 : 1,
  #|     clientX: r.left + x,
  #|     clientY: r.top + y,
  #|   }))
  #| }

///|
fn mount_error(err : Error) -> String {
  match err {
    @stage.StageError::Context2dUnavailable => "2d context unavailable"
    _ => "canvas and overlay mount both failed"
  }
}

///|
fn mount_demo(
  canvas : @driver.HtmlCanvasElement,
  overlay : @driver.Element,
  force_overlay : Bool,
) -> @fb.Mounted raise {
  if force_overlay {
    @fb.mount_overlay(canvas~, overlay~)
  } else {
    @fb.mount_any(canvas~, overlay~)
  }
}

///|
fn demo_down(demo : Demo, x : Double, y : Double) -> Unit {
  let p : @geom.Vec2 = { x, y, }
  match demo.mounted.hit_test(p) {
    Some(id) =>
      match demo.mounted.props(id) {
        Some(props) => {
          demo.drag = Some(id)
          demo.grab = p
          demo.origin_x = props.transform.e
          demo.origin_y = props.transform.f
          @driver.console_log("fallback: drag start id=\{id.value}")
        }
        None => ()
      }
    None => ()
  }
}

///|
fn demo_move(demo : Demo, x : Double, y : Double) -> Unit {
  match demo.drag {
    Some(id) =>
      match demo.mounted.props(id) {
        Some(props) => {
          let o = props.transform
          let moved : @geom.Mat3 = {
            a: o.a,
            b: o.b,
            c: o.c,
            d: o.d,
            e: demo.origin_x + (x - demo.grab.x),
            f: demo.origin_y + (y - demo.grab.y),
          }
          let _ = demo.mounted.set_props(id~, props=props.with_transform(moved))
        }
        None => ()
      }
    None => ()
  }
}

///|
fn demo_up(demo : Demo) -> Unit {
  match demo.drag {
    Some(_) => @driver.console_log("fallback: drag end")
    None => ()
  }
  demo.drag = None
}

///|
fn run_selftest(demo : Demo) -> Unit {
  @driver.set_timeout(400, () => {
    let id : @core.NodeId = { value: 0, }
    let hit = demo.mounted.hit_test({ x: 60.0, y: 60.0, })
    let hit_ok = hit is Some(hit_id) && hit_id == id
    let before = demo.mounted.dest_of(id)
    dispatch_pointer(demo.host, "pointerdown", 60.0, 60.0)
    dispatch_pointer(demo.host, "pointermove", 100.0, 85.0)
    dispatch_pointer(demo.host, "pointerup", 100.0, 85.0)
    @driver.set_timeout(150, () => {
      let dpr = demo.mounted.viewport().dpr
      match (before, demo.mounted.dest_of(id)) {
        (Some(b), Some(a)) => {
          let dx = (a.x - b.x) / dpr
          let dy = (a.y - b.y) / dpr
          let moved = (dx - 40.0).abs() <= 1.5 && (dy - 25.0).abs() <= 1.5
          let ok = hit_ok && moved
          @driver.console_log(
            "\{if ok { "FALLBACK PASS" } else { "FALLBACK FAIL" }}: backend=\{demo.mounted.backend()} hit=\{hit_ok} dx=\{dx} dy=\{dy}",
          )
        }
        (_, _) => @driver.console_log("FALLBACK FAIL: card0 was not drawn")
      }
      @driver.console_log("SELFTEST DONE")
    })
  })
}

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("fallback: missing #stage")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("fallback: #stage is not a canvas")
    return
  }
  guard doc.query_selector("#overlay") is Some(overlay) else {
    @driver.console_log("fallback: missing #overlay")
    return
  }
  let force_overlay = @driver.js_string_param("backend") == "overlay"
  let clip_mode = @driver.js_int_param("clip") == 1
  let mounted = mount_demo(canvas, overlay, force_overlay) catch {
    err => {
      @driver.console_log("fallback: \{mount_error(err)}")
      return
    }
  }
  let backend = mounted.backend()
  overlay.set_style(
    "display",
    if backend == "overlay" {
      "block"
    } else {
      "none"
    },
  )
  @driver.console_log("fallback: backend=\{backend}")

  let builder = @core.SceneBuilder::new()
  let nodes : Array[@core.SceneNode] = []
  let mut card0_el : @driver.Element? = None
  for
    def in [
      ("#card0", 40.0, 40.0),
      ("#card1", 280.0, 120.0),
      ("#card2", 120.0, 250.0),
    ] {
    guard doc.query_selector(def.0) is Some(el) else { continue }
    let box = el.measure_box()
    let node = builder.html(
      @core.HtmlProps::make(
        size={ width: box[0], height: box[1], },
        transform=@geom.Mat3::translate(def.1, def.2),
      ),
    )
    guard node.id() is Some(id) else { continue }
    mounted.bind(id~, element=el)
    if def.0 == "#card0" {
      card0_el = Some(el)
    }
    if clip_mode && def.0 == "#card0" {
      // ?clip=1: clip the first card to a 120x80 rect in scene space.
      nodes.push(
        @core.SceneBuilder::clip(
          @geom.Mat3::identity(),
          @geom.Rect::new(x=0.0, y=0.0, width=120.0, height=80.0),
          [node],
        ),
      )
    } else {
      nodes.push(node)
    }
  }
  guard card0_el is Some(first_card) else {
    @driver.console_log("fallback: missing #card0")
    return
  }
  let root = builder.group_named(@geom.Mat3::identity(), nodes)
  guard root.id() is Some(root_group) else {
    @driver.console_log("fallback: root group has no id")
    return
  }
  mounted.set_scene(root~)

  let demo : Demo = {
    mounted,
    host: if backend == "overlay" {
      overlay
    } else {
      canvas.as_element()
    },
    card0: first_card,
    root_group,
    drag: None,
    grab: { x: 0.0, y: 0.0, },
    origin_x: 0.0,
    origin_y: 0.0,
  }
  match mounted.as_canvas() {
    Some(_) => {
      canvas.set_onpointerdown((x, y, _button) => demo_down(demo, x, y))
      canvas.set_onpointermove((x, y) => demo_move(demo, x, y))
      canvas.set_onpointerup((_x, _y) => demo_up(demo))
    }
    None =>
      overlay.track_pointer(
        (x, y, _button) => demo_down(demo, x, y),
        (x, y) => demo_move(demo, x, y),
        (_x, _y) => demo_up(demo),
      )
  }
  @driver.console_log("fallback: READY backend=\{backend}")
  if @driver.js_int_param("selftest") == 1 {
    run_selftest(demo)
  } else if clip_mode {
    run_clip_selftest(demo)
  } else if @driver.js_int_param("hide") == 1 {
    run_visibility_selftest(demo)
  } else if @driver.js_int_param("opacity") == 1 {
    run_opacity_selftest(demo)
  }
}

///|
/// `?opacity=1`: fade the whole board group; the overlay must carry the
/// per-element opacity and keep the card hit-testable.
fn run_opacity_selftest(demo : Demo) -> Unit {
  @driver.set_timeout(300, () => {
    let id : @core.NodeId = { value: 0, }
    let _ = demo.mounted.set_group_opacity(demo.root_group, 0.35)
    let faded = demo.card0.computed_style("opacity")
    let hit = demo.mounted.hit_test({ x: 60.0, y: 60.0, }) is Some(hit) &&
      hit == id
    let _ = demo.mounted.set_group_opacity(demo.root_group, 1.0)
    let full = demo.card0.computed_style("opacity")
    let overlay = demo.mounted.backend() == "overlay"
    let styled = if overlay {
      faded.contains("0.35") && full == "1"
    } else {
      true
    }
    let ok = styled && hit
    @driver.console_log(
      "\{if ok { "OPACITY PASS" } else { "OPACITY FAIL" }}: backend=\{demo.mounted.backend()} faded=\{faded} full=\{full} hit=\{hit}",
    )
    @driver.console_log("SELFTEST DONE")
  })
}

///|
/// `?hide=1`: hide the whole board group, then show it. Hit testing must drop
/// it; on the overlay backend the DOM nodes must actually be hidden.
fn run_visibility_selftest(demo : Demo) -> Unit {
  @driver.set_timeout(300, () => {
    let id : @core.NodeId = { value: 0, }
    let overlay = demo.mounted.backend() == "overlay"
    let _ = demo.mounted.set_group_visible(demo.root_group, false)
    let hidden_hit = demo.mounted.hit_test({ x: 60.0, y: 60.0, }) is None
    let hidden_style = demo.card0.computed_style("visibility") == "hidden"
    let _ = demo.mounted.set_group_visible(demo.root_group, true)
    let shown_hit = demo.mounted.hit_test({ x: 60.0, y: 60.0, }) is Some(hit) &&
      hit == id
    let shown_style = demo.card0.computed_style("visibility") == "visible"
    let style_ok = if overlay { hidden_style && shown_style } else { true }
    let ok = hidden_hit && shown_hit && style_ok
    @driver.console_log(
      "\{if ok { "HIDE PASS" } else { "HIDE FAIL" }}: backend=\{demo.mounted.backend()} hidden_hit=\{hidden_hit} shown_hit=\{shown_hit} style_ok=\{style_ok}",
    )
    @driver.console_log("SELFTEST DONE")
  })
}

///|
/// `?clip=1`: card0 is clipped to (0,0,120,80). The overlay must carry a
/// `clip-path` polygon and hit testing must reject the clipped part.
fn run_clip_selftest(demo : Demo) -> Unit {
  @driver.set_timeout(300, () => {
    let id : @core.NodeId = { value: 0, }
    let inside = demo.mounted.hit_test({ x: 60.0, y: 60.0, }) is Some(hit) &&
      hit == id
    let outside = demo.mounted.hit_test({ x: 200.0, y: 50.0, }) is Some(hit) &&
      hit == id
    let style = demo.card0.computed_style("clip-path")
    let overlay = demo.mounted.backend() == "overlay"
    let styled = if overlay { style.contains("polygon") } else { true }
    let ok = inside && !outside && styled
    @driver.console_log(
      "\{if ok { "CLIP PASS" } else { "CLIP FAIL" }}: backend=\{demo.mounted.backend()} hit_inside=\{inside} hit_outside=\{outside} clip_path=\{style}",
    )
    @driver.console_log("SELFTEST DONE")
  })
}
