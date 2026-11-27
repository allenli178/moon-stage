///|
/// W3 benchmark: N real drawable cards scheduled and drawn per frame.
/// Reports cold start (DOM creation + first full frame) and steady-state
/// per-frame cost (plan_paint + N drawElementImage calls + forced paint).
/// Configure with `?n=1000` / `?n=5000`.
///
/// Cards cycle through a 5x4 spot grid, so higher N means more overlap —
/// every draw call still runs, which is the scheduling throughput we want
/// to measure. `?paths=N` runs a path-only board instead, which is the
/// scenario that measures `StrokePath` plan/execute cost and path culling.
/// `?split=1` adds approximate plan / execute / `drawElementImage` timing to
/// the card benchmark without changing the runner or its public API.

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
extern "js" fn bench_ffi_reset() -> Unit =
  #| () => globalThis.__moonStageBenchFfi?.reset()

///|
extern "js" fn bench_ffi_ms() -> Double =
  #| () => globalThis.__moonStageBenchFfi?.ms() ?? 0

///|
extern "js" fn bench_ffi_calls() -> Int32 =
  #| () => globalThis.__moonStageBenchFfi?.calls() ?? 0

///|
fn main {
  let n_raw = @driver.js_int_param("n")
  let n = if n_raw <= 0 { 1000 } else { n_raw }
  // `?spread=1` lays the cards out as a wide board instead of piling them on
  // a 5x4 spot grid, so the run separates draw-call cost from overdraw.
  let spread = @driver.js_int_param("spread") != 0
  let split = @driver.js_int_param("split") != 0
  // `?cull=1` turns on viewport culling with `?margin=` (default 120px): the
  // comparison that keeps the p95 numbers honest about what culling buys.
  let cull = @driver.js_int_param("cull") != 0
  let margin_raw = @driver.js_int_param("margin")
  let margin = if margin_raw > 0 { margin_raw.to_double() } else { 120.0 }
  // `?paths=N` switches the run to a path-only scene (N cubic edges over a
  // wide board): the comparison for path-op culling, since cards do not
  // exercise `StrokePath` execution at all.
  let paths_n = @driver.js_int_param("paths")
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

  if paths_n > 0 {
    if split {
      @driver.console_log(
        "bench: split supports card mode only; running paths without split",
      )
    }
    run_paths_bench(stage, paths_n, cull, margin)
    return
  }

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
  let root = @core.SceneBuilder::group(@geom.Mat3::identity(), nodes)
  stage.set_scene(root~)
  if cull {
    stage.set_cull(Some(margin))
  }
  let cold_ms = @driver.perf_now() - t0
  let mirror = if split {
    let scene = @core.Scene::new(root~)
    if cull {
      scene.set_cull(Some(margin))
    }
    Some(scene)
  } else {
    None
  }

  // Phase 2: steady-state — one card moves per logical frame; every frame
  // replans and redraws all N cards (plus a forced paint event).
  @driver.set_timeout(400, () => {
    let mut total = 0.0
    let mut max_ms = 0.0
    // Every frame's cost, so the report can give p95 rather than only a mean:
    // a mean hides the tail that actually drops frames on a big board.
    let samples : Array[Double] = []
    let plan_samples : Array[Double] = []
    let execute_samples : Array[Double] = []
    let ffi_samples : Array[Double] = []
    let runner_samples : Array[Double] = []
    let mut ffi_call_total = 0
    if split {
      match mirror {
        Some(scene) =>
          for warm in 0..<16 {
            let nid : @core.NodeId = { value: warm % n, }
            guard stage.props(nid) is Some(props) else { continue }
            let moved = moved_props(props)
            let _ = scene.replace_props(nid, moved)
            let _ = stage.set_props(id=nid, props=moved)
          }
        None => ()
      }
      bench_ffi_reset()
    }
    let mut f = 0
    while f < frames {
      let nid : @core.NodeId = { value: f % n, }
      if split {
        guard stage.props(nid) is Some(props) else { continue }
        let moved = moved_props(props)
        match mirror {
          Some(scene) => {
            let _ = scene.replace_props(nid, moved)
            bench_ffi_reset()
            let plan_start = @driver.perf_now()
            ignore(scene.plan_paint(stage.viewport()))
            let plan_ms = @driver.perf_now() - plan_start
            let t = @driver.perf_now()
            let _ = stage.set_props(id=nid, props=moved)
            let dt = @driver.perf_now() - t
            let ffi_ms = bench_ffi_ms()
            let execute_ms = dt - plan_ms
            plan_samples.push(plan_ms)
            execute_samples.push(execute_ms)
            ffi_samples.push(ffi_ms)
            runner_samples.push(execute_ms - ffi_ms)
            ffi_call_total += bench_ffi_calls()
            total += dt
            samples.push(dt)
            if dt > max_ms {
              max_ms = dt
            }
          }
          None => ()
        }
      } else {
        let t = @driver.perf_now()
        guard stage.props(nid) is Some(props) else { continue }
        let moved = moved_props(props)
        let _ = stage.set_props(id=nid, props=moved)
        let dt = @driver.perf_now() - t
        total += dt
        samples.push(dt)
        if dt > max_ms {
          max_ms = dt
        }
      }
      f += 1
    }
    let avg = total / frames.to_double()
    let p50 = percentile(samples, 0.50)
    let p95 = percentile(samples, 0.95)
    let fps_est = (1000.0 / avg).min(60.0)
    let cull_tag = if cull { "\{margin}" } else { "off" }
    let split_fields = if split {
      let ffi_per_frame = ffi_call_total.to_double() / frames.to_double()
      " split=1 \{timing_fields("plan", plan_samples)} \{timing_fields("execute", execute_samples)} \{timing_fields("draw_ffi", ffi_samples)} \{timing_fields("runner", runner_samples)} ffi_calls/frame=\{ffi_per_frame}"
    } else {
      ""
    }
    @driver.console_log(
      "bench n=\{n} spread=\{spread} cull=\{cull_tag} frames=\{frames} draws/frame=\{n} avg_ms=\{avg} p50_ms=\{p50} p95_ms=\{p95} max_ms=\{max_ms} fps_est=\{fps_est} cold_ms=\{cold_ms}\{split_fields}",
    )
    @driver.console_log("BENCH DONE")
  })
}

///|
fn moved_props(props : @core.HtmlProps) -> @core.HtmlProps {
  let o = props.transform
  props.with_transform(@geom.Mat3::{
    a: o.a,
    b: o.b,
    c: o.c,
    d: o.d,
    e: o.e + 1.0,
    f: o.f,
  })
}

///|
fn average(samples : Array[Double]) -> Double {
  if samples.length() == 0 {
    return 0.0
  }
  let mut total = 0.0
  for sample in samples {
    total += sample
  }
  total / samples.length().to_double()
}

///|
fn timing_fields(name : String, samples : Array[Double]) -> String {
  "\{name}_avg_ms=\{average(samples)} \{name}_p50_ms=\{percentile(samples, 0.50)} \{name}_p95_ms=\{percentile(samples, 0.95)}"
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

///|
/// N cubic edges over a wide board, one `ScenePath` each, for the path
/// culling benchmark. Every edge is its own `StrokePath` op, so a frame costs
/// plan + N canvas strokes (plus the array copy `set_paths` performs).
fn bench_path_board(n : Int32) -> Array[@core.ScenePath] {
  let out : Array[@core.ScenePath] = []
  let style = @core.PathStrokeStyle::make(color="#7a8aa8", line_width=2.0)
  let mut i = 0
  while i < n {
    let col = (i % 40).to_double()
    let row = (i / 40).to_double()
    let x = 20.0 + col * 160.0
    let y = 20.0 + row * 90.0
    let path = @geom.Path::new()
      .move_to({ x, y, })
      .cubic_to({ x: x + 60.0, y, }, { x: x + 100.0, y: y + 50.0, }, {
        x: x + 140.0,
        y: y + 50.0,
      })
    out.push(@core.ScenePath::stroke(path~, style~, z=i.to_double()))
    i += 1
  }
  out
}

///|
/// Path-only benchmark: each frame re-submits the same path list, so the
/// measured cost is `set_paths` copy + plan + N `StrokePath` executions (or
/// far fewer with culling, where off-screen edges emit no op).
fn run_paths_bench(
  stage : @stage.Stage,
  paths_n : Int32,
  cull : Bool,
  margin : Double,
) -> Unit {
  let paths = bench_path_board(paths_n)
  stage.set_paths(paths)
  if cull {
    stage.set_cull(Some(margin))
  }
  @driver.set_timeout(400, () => {
    let frames = if paths_n > 2000 { 60 } else { 240 }
    let mut total = 0.0
    let mut max_ms = 0.0
    let samples : Array[Double] = []
    let mut f = 0
    while f < frames {
      let t = @driver.perf_now()
      stage.set_paths(paths)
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
    let cull_tag = if cull { "\{margin}" } else { "off" }
    @driver.console_log(
      "bench mode=paths paths=\{paths_n} cull=\{cull_tag} frames=\{frames} paths/frame=\{paths_n} avg_ms=\{avg} p50_ms=\{p50} p95_ms=\{p95} max_ms=\{max_ms}",
    )
    @driver.console_log("BENCH DONE")
  })
}
