///|
/// W3 benchmark: N real drawable cards scheduled and drawn per frame.
/// Reports cold start (DOM creation + first full frame) and steady-state
/// per-frame cost (plan_paint + N drawElementImage calls + forced paint).
/// Configure with `?n=1000` / `?n=5000`.
///
/// Cards cycle through a 5x4 spot grid, so higher N means more overlap —
/// every draw call still runs, which is the scheduling throughput we want
/// to measure.

///|
fn try_mount(canvas : @driver.HtmlCanvasElement) -> @stage.Stage? {
  fn mount_or_none() -> @stage.Stage? raise {
    Some(@stage.Stage::mount(canvas))
  }

  mount_or_none() catch {
    _ => {
      @driver.console_log(
        "bench: HTML-in-Canvas unavailable — enable chrome://flags/#canvas-draw-element",
      )
      None
    }
  }
}

///|
fn main {
  let n_raw = @driver.js_int_param("n")
  let n = if n_raw <= 0 { 1000 } else { n_raw }
  // `?spread=1` lays the cards out as a wide board instead of piling them on
  // a 5x4 spot grid, so the run separates draw-call cost from overdraw.
  let spread = @driver.js_int_param("spread") != 0
  let frames = if n > 2000 { 60 } else { 240 }
  let t0 = @driver.perf_now()
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("bench: missing #stage canvas")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("bench: #stage is not a canvas")
    return
  }
  guard try_mount(canvas) is Some(stage) else { return }

  // Phase 1: create N real drawable elements and one big scene.
  let builder = @core.SceneBuilder::new()
  let nodes : Array[@core.SceneNode] = []
  let mut i = 0
  while i < n {
    guard doc.create_element("div") is Some(el) else {
      @driver.console_log("bench: element creation failed")
      return
    }
    el.set_attribute("drawable", "")
    el.set_attribute("class", "bench-card")
    el.set_text_content("card \{i}")
    canvas.append_child(el)
    let col = (if spread { i % 40 } else { i % 5 }).to_double()
    let row = (if spread { i / 40 % 40 } else { i / 5 % 4 }).to_double()
    let node = builder.html(
      @core.HtmlProps::make(
        size={ width: 140.0, height: 60.0, },
        transform=@geom.Mat3::translate(20.0 + col * 150.0, 20.0 + row * 70.0),
        z=i.to_double(),
      ),
    )
    guard node.id() is Some(id) else { return }
    stage.bind(id~, element=el)
    nodes.push(node)
    i += 1
  }
  stage.set_scene(root=@core.SceneBuilder::group(@geom.Mat3::identity(), nodes))
  let cold_ms = @driver.perf_now() - t0

  // Phase 2: steady-state — one card moves per logical frame; every frame
  // replans and redraws all N cards (plus a forced paint event).
  @driver.set_timeout(400, () => {
    let mut total = 0.0
    let mut max_ms = 0.0
    let mut f = 0
    while f < frames {
      let nid : @core.NodeId = { value: f % n, }
      let t = @driver.perf_now()
      guard stage.props(nid) is Some(props) else { continue }
      let o = props.transform
      let moved = @geom.Mat3::{
        a: o.a,
        b: o.b,
        c: o.c,
        d: o.d,
        e: o.e + 1.0,
        f: o.f,
      }
      let _ = stage.set_props(id=nid, props=props.with_transform(moved))
      let dt = @driver.perf_now() - t
      total += dt
      if dt > max_ms {
        max_ms = dt
      }
      f += 1
    }
    let avg = total / frames.to_double()
    let fps_est = (1000.0 / avg).min(60.0)
    @driver.console_log(
      "bench n=\{n} spread=\{spread} frames=\{frames} draws/frame=\{n} avg_ms=\{avg} max_ms=\{max_ms} fps_est=\{fps_est} cold_ms=\{cold_ms}",
    )
    @driver.console_log("BENCH DONE")
  })
}
