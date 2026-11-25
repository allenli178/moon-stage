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
  // `?cull=1` turns on viewport culling with `?margin=` (default 120px): the
  // comparison that keeps the p95 numbers honest about what culling buys.
  let cull = @driver.js_int_param("cull") != 0
  let margin_raw = @driver.js_int_param("margin")
  let margin = if margin_raw > 0 { margin_raw.to_double() } else { 120.0 }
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
  if cull {
    stage.set_cull(Some(margin))
  }
  let cold_ms = @driver.perf_now() - t0

  // Phase 2: steady-state — one card moves per logical frame; every frame
  // replans and redraws all N cards (plus a forced paint event).
  @driver.set_timeout(400, () => {
    let mut total = 0.0
    let mut max_ms = 0.0
    // Every frame's cost, so the report can give p95 rather than only a mean:
    // a mean hides the tail that actually drops frames on a big board.
    let samples : Array[Double] = []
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
      samples.push(dt)
      if dt > max_ms {
        max_ms = dt
      }
      f += 1
    }
    let avg = total / frames.to_double()
    let p50 = percentile(samples, 0.50)
    let p95 = percentile(samples, 0.95)
    let fps_est = (1000.0 / avg).min(60.0)
    let cull_tag = if cull { "\{margin}" } else { "off" }
    @driver.console_log(
      "bench n=\{n} spread=\{spread} cull=\{cull_tag} frames=\{frames} draws/frame=\{n} avg_ms=\{avg} p50_ms=\{p50} p95_ms=\{p95} max_ms=\{max_ms} fps_est=\{fps_est} cold_ms=\{cold_ms}",
    )
    @driver.console_log("BENCH DONE")
  })
}

///|
/// Nearest-rank percentile of an unsorted sample list (`p` in 0..1). Kept
/// dependency-free: a sort plus one index, no interpolation, so the reported
/// number is always an actual measured frame.
fn percentile(samples : Array[Double], p : Double) -> Double {
  if samples.length() == 0 {
    return 0.0
  }
  let sorted = samples.copy()
  sorted.sort()
  let idx = ((sorted.length().to_double() - 1.0) * p).round().to_int()
  let clamped = idx.clamp(min=0, max=sorted.length() - 1)
  sorted[clamped]
}
