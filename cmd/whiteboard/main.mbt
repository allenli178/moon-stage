///|
/// W5 demo: an infinite whiteboard painted into `<canvas content="drawable">`.
/// Every sticky note, shape and text block is real DOM inside the canvas, so
/// text stays selectable, copyable, searchable (Ctrl+F) and editable while the
/// scene graph handles camera, hit testing, clipping and paint order.
///
/// Interactions: click/shift-click select, marquee select, drag (group drag),
/// corner/edge resize, rotate handle, double-click to edit, wheel zoom,
/// right-drag/Space pan, delete/duplicate/undo/redo, z-order, tones,
/// localStorage persistence.
///
/// Self-check: `?selftest=1` runs the headless verification (hit test, drag,
/// resize, rotate, undo/redo, persistence, camera) and logs `WB SELFTEST`.

///|
fn main {
  let doc = @driver.document()
  guard doc.query_selector("#stage") is Some(stage_el) else {
    @driver.console_log("whiteboard: missing #stage")
    return
  }
  guard stage_el.as_html_canvas() is Some(canvas) else {
    @driver.console_log("whiteboard: #stage is not a canvas")
    return
  }
  let stage = @stage.Stage::mount(canvas) catch {
    _ => {
      @driver.console_log(
        "whiteboard: HTML-in-Canvas unavailable — enable chrome://flags/#canvas-draw-element",
      )
      return
    }
  }
  let handles : Array[(@driver.Element, Double, Double)] = []
  let dirs : Array[(Int32, Double, Double)] = [
    (0, -1.0, -1.0),
    (1, 0.0, -1.0),
    (2, 1.0, -1.0),
    (3, 1.0, 0.0),
    (4, 1.0, 1.0),
    (5, 0.0, 1.0),
    (6, -1.0, 1.0),
    (7, -1.0, 0.0),
  ]
  for entry in dirs {
    match doc.query_selector("#hd\{entry.0}") {
      Some(el) => handles.push((el, entry.1, entry.2))
      None => ()
    }
  }
  guard doc.query_selector("#rot") is Some(rot_handle) else { return }
  guard doc.query_selector("#selbox") is Some(sel_box) else { return }
  guard doc.query_selector("#hud") is Some(hud) else { return }
  guard doc.query_selector("#zoom") is Some(zoom_label) else { return }
  let board : Board = {
    stage,
    canvas,
    doc,
    items: [],
    elements: Map([]),
    selected: [],
    tool: Select,
    color: 0,
    next_id: 0,
    undo: [],
    redo: [],
    drag: {
      active: false,
      start: { x: 0.0, y: 0.0, },
      origins: [],
      before: None,
      moved: false,
    },
    band: { active: false, start: { x: 0.0, y: 0.0, }, },
    create: {
      active: false,
      tool: Select,
      start_scene: { x: 0.0, y: 0.0, },
      start_screen: { x: 0.0, y: 0.0, },
    },
    resize: { active: false, sx: 0.0, sy: 0.0, id: -1, before: None, },
    rotate: { active: false, id: -1, before: None, },
    panning: false,
    pan_from: { x: 0.0, y: 0.0, },
    pan_camera: @geom.Mat3::identity(),
    space_down: false,
    shift_down: false,
    alt_down: false,
    handles,
    rotate_handle: Some(rot_handle),
    sel_box: Some(sel_box),
    hud,
    zoom_label,
    save_pending: false,
    edit_before: None,
    edit_id: -1,
    hooked: Map([]),
  }
  load_or_seed(board)
  board.set_color(board.color)
  board.sync_grid()
  board.update_hud()
  on_resize(() => {
    board.sync_grid()
    board.update_handles()
    board.update_hud()
  })
  wire_handles(board)
  wire_canvas(board)
  wire_toolbar(board)
  wire_keyboard(board)
  @driver.set_timeout(0, () => {
    board.fit_view(90.0, 1.0)
    if @driver.js_int_param("selftest") != 0 {
      run_selftest(board)
    }
  })
}

///|
fn load_or_seed(board : Board) -> Unit {
  let states = parse_items(storage_get(storage_key))
  if states.length() > 0 {
    board.apply_states(states, [])
  } else {
    board.apply_states(seed_states(), [])
    board.save()
  }
}

///|
fn set_tool(board : Board, tool : Tool) -> Unit {
  board.tool = tool
  let all : Array[(String, Tool)] = [
    ("select", Select),
    ("hand", Hand),
    ("note", NoteTool),
    ("rect", RectTool),
    ("ellipse", EllipseTool),
    ("text", TextTool),
  ]
  for entry in all {
    match board.doc.query_selector("#tool-\{entry.0}") {
      Some(el) => el.toggle_class("on", tool == entry.1)
      None => ()
    }
  }
  let cursor = match tool {
    Select => "default"
    Hand => "grab"
    _ => "crosshair"
  }
  board.canvas.as_element().set_style("cursor", cursor)
}

///|
fn scene_pt(board : Board, p : @geom.Vec2) -> @geom.Vec2 {
  match board.stage.camera().inverse() {
    Some(inv) => inv.apply(p)
    None => p
  }
}

///|
fn snap8(v : Double) -> Double {
  js_round(v / 8.0) * 8.0
}

///|
fn rect_between(a : @geom.Vec2, b : @geom.Vec2) -> @geom.Rect {
  @geom.Rect::new(
    x=a.x.min(b.x),
    y=a.y.min(b.y),
    width=(a.x - b.x).abs(),
    height=(a.y - b.y).abs(),
  )
}

///|
fn toggle_selected(board : Board, id : @core.NodeId) -> Unit {
  let next : Array[@core.NodeId] = []
  let mut found = false
  for s in board.selected {
    if s.value == id.value {
      found = true
    } else {
      next.push(s)
    }
  }
  if !found {
    next.push(id)
  }
  board.selected = next
  board.update_selection()
  board.update_hud()
}

///|
fn select_only(board : Board, id : @core.NodeId) -> Unit {
  board.selected = [id]
  board.update_selection()
  board.update_hud()
}

///|
fn clear_selection(board : Board) -> Unit {
  board.selected = []
  board.update_selection()
  board.update_hud()
}

///|
fn start_select_pointer(board : Board, p : @geom.Vec2) -> Unit {
  match board.stage.hit_test(p) {
    Some(id) =>
      if board.shift_down {
        toggle_selected(board, id)
      } else {
        if !board.is_selected(id) {
          select_only(board, id)
        }
        board.drag.active = true
        board.drag.start = scene_pt(board, p)
        board.drag.origins.clear()
        for item in board.selected_items() {
          board.drag.origins.push((item.id.value, item.x, item.y))
        }
        board.drag.before = Some(board.snapshot())
        board.drag.moved = false
      }
    None => {
      if !board.shift_down {
        clear_selection(board)
      }
      board.band.active = true
      board.band.start = p
    }
  }
}

///|
fn update_drag(board : Board, p : @geom.Vec2) -> Unit {
  let sp = scene_pt(board, p)
  let dx = sp.x - board.drag.start.x
  let dy = sp.y - board.drag.start.y
  let updates : Array[(@core.NodeId, @core.HtmlProps)] = []
  for entry in board.drag.origins {
    let (id, ox, oy) = entry
    guard board.find(id) is Some(item) else { continue }
    let nx = if board.alt_down { ox + dx } else { snap8(ox + dx) }
    let ny = if board.alt_down { oy + dy } else { snap8(oy + dy) }
    item.x = nx
    item.y = ny
    updates.push((item.id, item.props()))
  }
  if updates.length() > 0 {
    let _ = board.stage.set_props_many(updates)
  }
  if dx.abs() > 0.5 || dy.abs() > 0.5 {
    board.drag.moved = true
  }
  board.update_handles()
}

///|
fn finish_band(board : Board, p : @geom.Vec2) -> Unit {
  let r = rect_between(board.band.start, p)
  board.band.active = false
  board.stage.set_overlay_rect(rect=None)
  let dpr = board.stage.viewport().dpr
  let picked : Array[@core.NodeId] = []
  for item in board.items {
    guard board.stage.dest_of(item.id) is Some(dest) else { continue }
    if dest.scaled_by(1.0 / dpr).intersects(r) {
      picked.push(item.id)
    }
  }
  board.selected = picked
  board.update_selection()
  board.update_hud()
}

///|
fn finish_create(board : Board, p : @geom.Vec2) -> Unit {
  let tool = board.create.tool
  let start = board.create.start_scene
  let end = scene_pt(board, p)
  let tiny = (p.x - board.create.start_screen.x).abs() < 6.0 &&
    (p.y - board.create.start_screen.y).abs() < 6.0
  board.create.active = false
  board.stage.set_overlay_rect(rect=None)
  let kind = match tool {
    RectTool => Rect
    EllipseTool => Ellipse
    TextTool => Text
    _ => Note
  }
  let (dx, dy) = match kind {
    Note => (250.0, 184.0)
    Text => (340.0, 90.0)
    Rect | Ellipse => (180.0, 140.0)
  }
  let mut x = start.x
  let mut y = start.y
  let mut w = dx
  let mut h = dy
  if !tiny {
    let r = rect_between(start, end)
    x = r.x
    y = r.y
    w = r.width.max(24.0)
    h = r.height.max(24.0)
  } else if kind == Note || kind == Text {
    x = start.x - dx / 2.0
    y = start.y - dy / 2.0
  }
  board.push_undo()
  let item = board.add_item(
    kind,
    board.color,
    x,
    y,
    w,
    h,
    "",
    kind == Note || kind == Text,
  )
  board.selected = [item.id]
  board.rebuild()
  board.update_selection()
  board.update_hud()
  board.save()
  set_tool(board, Select)
}

///|
fn state_of(prev : Snapshot, id : Int32) -> ItemState? {
  for s in prev.items {
    if s.id == id {
      return Some(s)
    }
  }
  None
}

///|
fn geometry_changed(prev : Snapshot, item : Item) -> Bool {
  match state_of(prev, item.id.value) {
    Some(s) =>
      (s.x - item.x).abs() > 0.01 ||
      (s.y - item.y).abs() > 0.01 ||
      (s.w - item.w).abs() > 0.01 ||
      (s.h - item.h).abs() > 0.01 ||
      (s.rot - item.rot).abs() > 0.0001
    None => true
  }
}

///|
fn start_resize(
  board : Board,
  sx : Double,
  sy : Double,
  x : Double,
  y : Double,
) -> Unit {
  let _ = (x, y)
  let sel = board.selected_items()
  if sel.length() != 1 {
    return
  }
  board.finish_edit()
  board.resize.active = true
  board.resize.sx = sx
  board.resize.sy = sy
  board.resize.id = sel[0].id.value
  board.resize.before = Some(board.snapshot())
}

///|
fn move_resize(board : Board, p : @geom.Vec2) -> Unit {
  guard board.find(board.resize.id) is Some(item) else { return }
  guard item.matrix().inverse() is Some(inv) else { return }
  let lp = inv.apply(scene_pt(board, p))
  let sx = board.resize.sx
  let sy = board.resize.sy
  // Local space runs 0..w / 0..h from the unrotated top-left; the opposite
  // edge stays put while the dragged edge follows the pointer.
  let nw = if sx == 0.0 {
    item.w
  } else if sx > 0.0 {
    lp.x.max(24.0)
  } else {
    (item.w - lp.x).max(24.0)
  }
  let nh = if sy == 0.0 {
    item.h
  } else if sy > 0.0 {
    lp.y.max(24.0)
  } else {
    (item.h - lp.y).max(24.0)
  }
  let shift = @geom.Mat3::rotate(item.rot).apply({
    x: (nw - item.w) / 2.0 * sx,
    y: (nh - item.h) / 2.0 * sy,
  })
  let c = item.center()
  item.w = nw
  item.h = nh
  item.x = c.x + shift.x - nw / 2.0
  item.y = c.y + shift.y - nh / 2.0
  item.el.set_style("width", "\{nw}px")
  item.el.set_style("height", "\{nh}px")
  let _ = board.stage.set_props(id=item.id, props=item.props())
  board.update_handles()
}

///|
fn end_resize(board : Board) -> Unit {
  board.resize.active = false
  match board.resize.before {
    Some(prev) =>
      match board.find(board.resize.id) {
        Some(item) =>
          if geometry_changed(prev, item) {
            board.push_history(prev)
            board.save()
          }
        None => ()
      }
    None => ()
  }
  board.resize.before = None
}

///|
fn start_rotate(board : Board, x : Double, y : Double) -> Unit {
  let _ = (x, y)
  let sel = board.selected_items()
  if sel.length() != 1 {
    return
  }
  board.finish_edit()
  board.rotate.active = true
  board.rotate.id = sel[0].id.value
  board.rotate.before = Some(board.snapshot())
}

///|
fn move_rotate(board : Board, p : @geom.Vec2) -> Unit {
  guard board.find(board.rotate.id) is Some(item) else { return }
  let c = item.center()
  let sp = scene_pt(board, p)
  let step = 0.2617993877991494
  let raw = @math.atan2(sp.y - c.y, sp.x - c.x) + 1.5707963267948966
  let angle = if board.shift_down { js_round(raw / step) * step } else { raw }
  item.rot = angle
  let _ = board.stage.set_props(id=item.id, props=item.props())
  board.update_handles()
}

///|
fn end_rotate(board : Board) -> Unit {
  board.rotate.active = false
  match board.rotate.before {
    Some(prev) =>
      match board.find(board.rotate.id) {
        Some(item) =>
          if geometry_changed(prev, item) {
            board.push_history(prev)
            board.save()
          }
        None => ()
      }
    None => ()
  }
  board.rotate.before = None
}

///|
fn wire_handles(board : Board) -> Unit {
  for entry in board.handles {
    let (el, sx, sy) = entry
    bind_handle(
      el,
      board.canvas,
      (x, y) => start_resize(board, sx, sy, x, y),
      (x, y) => move_resize(board, { x, y, }),
      (x, y) => {
        let _ = (x, y)
        end_resize(board)
      },
    )
  }
  match board.rotate_handle {
    Some(el) =>
      bind_handle(
        el,
        board.canvas,
        (x, y) => start_rotate(board, x, y),
        (x, y) => move_rotate(board, { x, y, }),
        (x, y) => {
          let _ = (x, y)
          end_rotate(board)
        },
      )
    None => ()
  }
}

///|
fn wire_canvas(board : Board) -> Unit {
  let canvas = board.canvas
  canvas.suppress_context_menu()
  canvas.set_onpointerdown((x, y, button) => {
    let p : @geom.Vec2 = { x, y, }
    if button != 0 || board.space_down || board.tool == Hand {
      board.panning = true
      board.pan_from = p
      board.pan_camera = board.stage.camera()
      return
    }
    match board.tool {
      Select => start_select_pointer(board, p)
      Hand => ()
      tool => {
        board.create.active = true
        board.create.tool = tool
        board.create.start_screen = p
        board.create.start_scene = scene_pt(board, p)
        board.stage.set_overlay_rect(
          rect=Some(@geom.Rect::new(x=p.x, y=p.y, width=0.0, height=0.0)),
        )
      }
    }
  })
  canvas.set_onpointermove((x, y) => {
    let p : @geom.Vec2 = { x, y, }
    if board.panning {
      let cam = @geom.Mat3::translate(
        p.x - board.pan_from.x,
        p.y - board.pan_from.y,
      ).mul(board.pan_camera)
      board.set_camera_synced(cam)
      return
    }
    if board.resize.active {
      move_resize(board, p)
      return
    }
    if board.rotate.active {
      move_rotate(board, p)
      return
    }
    if board.drag.active {
      update_drag(board, p)
      return
    }
    if board.create.active {
      board.stage.set_overlay_rect(
        rect=Some(rect_between(board.create.start_screen, p)),
      )
      return
    }
    if board.band.active {
      board.stage.set_overlay_rect(rect=Some(rect_between(board.band.start, p)))
    }
  })
  canvas.set_onpointerup((x, y) => {
    let p : @geom.Vec2 = { x, y, }
    board.panning = false
    if board.drag.active {
      board.drag.active = false
      if board.drag.moved {
        match board.drag.before {
          Some(prev) => {
            board.push_history(prev)
            board.save()
          }
          None => ()
        }
      }
      board.drag.before = None
      board.update_handles()
      return
    }
    if board.resize.active {
      end_resize(board)
      return
    }
    if board.rotate.active {
      end_rotate(board)
      return
    }
    if board.band.active {
      finish_band(board, p)
      return
    }
    if board.create.active {
      finish_create(board, p)
    }
  })
  canvas.set_onwheel((x, y, delta_y) => board.zoom_at({ x, y, }, delta_y))
  canvas.set_ondblclick((x, y) => {
    match board.stage.hit_test({ x, y, }) {
      Some(id) =>
        match board.find(id.value) {
          Some(item) => board.start_edit(item)
          None => ()
        }
      None => {
        let p = scene_pt(board, { x, y, })
        board.push_undo()
        let item = board.add_item(
          Note,
          board.color,
          p.x - 125.0,
          p.y - 92.0,
          250.0,
          184.0,
          "",
          true,
        )
        board.selected = [item.id]
        board.rebuild()
        board.update_selection()
        board.update_hud()
        board.save()
      }
    }
  })
}

///|
fn on_click(board : Board, selector : String, cb : () -> Unit) -> Unit {
  match board.doc.query_selector(selector) {
    Some(el) => el.set_onclick(cb)
    None => ()
  }
}

///|
fn wire_toolbar(board : Board) -> Unit {
  let tools : Array[(String, Tool)] = [
    ("select", Select),
    ("hand", Hand),
    ("note", NoteTool),
    ("rect", RectTool),
    ("ellipse", EllipseTool),
    ("text", TextTool),
  ]
  for entry in tools {
    let (name, tool) = entry
    on_click(board, "#tool-\{name}", () => set_tool(board, tool))
  }
  on_click(board, "#undo", () => board.undo_once())
  on_click(board, "#redo", () => board.redo_once())
  on_click(board, "#delete", () => board.delete_selected())
  on_click(board, "#duplicate", () => board.duplicate_selected())
  on_click(board, "#front", () => board.reorder_selected(true))
  on_click(board, "#back", () => board.reorder_selected(false))
  on_click(board, "#fit", () => board.fit_view(90.0, 2.5))
  on_click(board, "#reset", () => board.reset_view())
  on_click(board, "#zoom-in", () => {
    let vp = board.stage.viewport().size
    board.zoom_at({ x: vp.width / 2.0, y: vp.height / 2.0, }, -1.0)
  })
  on_click(board, "#zoom-out", () => {
    let vp = board.stage.viewport().size
    board.zoom_at({ x: vp.width / 2.0, y: vp.height / 2.0, }, 1.0)
  })
  let mut i = 0
  while i < 6 {
    let color = i
    on_click(board, "#sw\{i}", () => board.set_color(color))
    i += 1
  }
}

///|
fn select_all(board : Board) -> Unit {
  let ids : Array[@core.NodeId] = []
  for item in board.items {
    ids.push(item.id)
  }
  board.selected = ids
  board.update_selection()
  board.update_hud()
}

///|
fn nudge(board : Board, dx : Double, dy : Double) -> Unit {
  let picked = board.selected_items()
  if picked.length() == 0 {
    return
  }
  board.push_undo()
  let updates : Array[(@core.NodeId, @core.HtmlProps)] = []
  for item in picked {
    item.x = item.x + dx
    item.y = item.y + dy
    updates.push((item.id, item.props()))
  }
  let _ = board.stage.set_props_many(updates)
  board.update_handles()
  board.save()
}

///|
fn zoom_center(board : Board, delta_y : Double) -> Unit {
  let vp = board.stage.viewport().size
  board.zoom_at({ x: vp.width / 2.0, y: vp.height / 2.0, }, delta_y)
}

///|
fn handle_key(board : Board, key : String, meta : Bool, shift : Bool) -> Unit {
  if meta && (key == "z" || key == "Z") {
    if shift {
      board.redo_once()
    } else {
      board.undo_once()
    }
    return
  }
  if meta && (key == "d" || key == "D") {
    board.duplicate_selected()
    return
  }
  if meta && (key == "a" || key == "A") {
    select_all(board)
    return
  }
  let step = if shift { 10.0 } else { 1.0 }
  match key {
    "Backspace" | "Delete" => board.delete_selected()
    "Escape" => {
      board.finish_edit()
      set_tool(board, Select)
      clear_selection(board)
    }
    "ArrowLeft" => nudge(board, -step, 0.0)
    "ArrowRight" => nudge(board, step, 0.0)
    "ArrowUp" => nudge(board, 0.0, -step)
    "ArrowDown" => nudge(board, 0.0, step)
    "+" | "=" => zoom_center(board, -1.0)
    "-" | "_" => zoom_center(board, 1.0)
    "0" => board.reset_view()
    "f" | "F" => board.fit_view(90.0, 2.5)
    "v" | "V" => set_tool(board, Select)
    "h" | "H" => set_tool(board, Hand)
    "n" | "N" => set_tool(board, NoteTool)
    "r" | "R" => set_tool(board, RectTool)
    "o" | "O" => set_tool(board, EllipseTool)
    "t" | "T" => set_tool(board, TextTool)
    "1" | "2" | "3" | "4" | "5" | "6" => board.set_color(color_key(key))
    _ => ()
  }
}

///|
fn color_key(key : String) -> Int32 {
  match key {
    "1" => 0
    "2" => 1
    "3" => 2
    "4" => 3
    "5" => 4
    "6" => 5
    _ => 0
  }
}

///|
fn wire_keyboard(board : Board) -> Unit {
  on_keydown((key, meta, shift, alt, editing) => {
    board.shift_down = shift
    board.alt_down = alt
    if key == " " {
      board.space_down = true
    }
    if editing {
      if key == "Escape" {
        blur_active()
      }
      return
    }
    handle_key(board, key, meta, shift)
  })
  on_keyup(key => {
    if key == "Shift" {
      board.shift_down = false
    }
    if key == "Alt" {
      board.alt_down = false
    }
    if key == " " {
      board.space_down = false
    }
  })
}

///|
fn wb_check(tally : Array[Int32], name : String, ok : Bool) -> Unit {
  if ok {
    tally[0] += 1
  } else {
    tally[1] += 1
    @driver.console_log("WB FAIL \{name}")
  }
}

///|
fn item_screen_center(board : Board, item : Item) -> @geom.Vec2 {
  board.stage.camera().apply(item.center())
}

///|
fn near(a : Double, b : Double, eps : Double) -> Bool {
  (a - b).abs() <= eps
}

///|
/// Headless verification: reset to the seed board and check the interaction
/// primitives end to end (real pointer events, resize/rotate math, history,
/// persistence, camera). Logs one summary line for CI/CDP.
fn run_selftest(board : Board) -> Unit {
  let seed = seed_states()
  board.apply_states(seed, [])
  board.reset_view()
  let tally : Array[Int32] = [0, 0]

  let count0 = board.items.length()
  wb_check(tally, "seed-count", count0 == 6)
  match board.find(1) {
    Some(note) => {
      let c = item_screen_center(board, note)
      wb_check(tally, "hit-test", board.stage.hit_test(c) == Some(note.id))
      dispatch_pointer(board.canvas, "pointerdown", c.x, c.y, 0)
      dispatch_pointer(board.canvas, "pointermove", c.x + 40.0, c.y + 25.0, 0)
      dispatch_pointer(board.canvas, "pointerup", c.x + 40.0, c.y + 25.0, 0)
      wb_check(tally, "drag-x", near(note.x, 160.0, 0.01))
      wb_check(tally, "drag-y", near(note.y, 224.0, 0.01))
      wb_check(tally, "drag-hud", board.is_selected(note.id))
    }
    None => wb_check(tally, "find-note", false)
  }
  match board.find(2) {
    Some(item) => {
      let w0 = item.w
      let h0 = item.h
      board.selected = [item.id]
      board.update_selection()
      let br = board.stage
        .camera()
        .apply(item.matrix().apply({ x: item.w, y: item.h, }))
      start_resize(board, 1.0, 1.0, br.x, br.y)
      move_resize(board, { x: br.x + 40.0, y: br.y + 20.0, })
      end_resize(board)
      wb_check(tally, "resize-w", near(item.w, w0 + 40.0, 0.5))
      wb_check(tally, "resize-h", near(item.h, h0 + 20.0, 0.5))
      let c = item_screen_center(board, item)
      start_rotate(board, c.x, c.y)
      move_rotate(board, { x: c.x + 120.0, y: c.y, })
      end_rotate(board)
      wb_check(tally, "rotate-set", (item.rot - 1.5707963).abs() < 0.01)
      board.undo_once()
      wb_check(tally, "undo-rotate", item.rot.abs() < 0.001)
      board.undo_once()
      wb_check(tally, "undo-resize", near(item.w, w0, 0.01))
      board.redo_once()
      wb_check(tally, "redo-resize", near(item.w, w0 + 40.0, 0.5))
      board.undo_once()
    }
    None => wb_check(tally, "find-shape", false)
  }
  board.selected = [{ value: 3, }]
  board.delete_selected()
  wb_check(tally, "delete", board.find(3) is None)
  board.undo_once()
  wb_check(tally, "undo-delete", board.find(3) is Some(_))
  board.fit_view(90.0, 2.5)
  let vp = board.stage.viewport().size
  let mut on_screen = true
  for item in board.items {
    match board.stage.dest_of(item.id) {
      Some(d) => {
        let r = d.scaled_by(1.0 / board.stage.viewport().dpr)
        if r.x < -1.0 ||
          r.y < -1.0 ||
          r.x + r.width > vp.width + 1.0 ||
          r.y + r.height > vp.height + 1.0 {
          on_screen = false
        }
      }
      None => on_screen = false
    }
  }
  wb_check(tally, "fit-view", on_screen)
  board.save()
  let roundtrip = parse_items(storage_get(storage_key))
  wb_check(tally, "persist", roundtrip.length() == board.items.length())
  // Handles sit on the rotated quad; drag the bottom-right dot.
  board.reset_view()
  board.selected = [{ value: 2, }]
  board.update_selection()
  match board.find(2) {
    Some(item) => {
      let br = item.matrix().apply({ x: item.w, y: item.h, })
      let canvas_rect = board.canvas.as_element().get_rect()
      match board.doc.query_selector("#hd4") {
        Some(h) => {
          let r = h.get_rect()
          let cx = r[0] + r[2] / 2.0 - canvas_rect[0]
          let cy = r[1] + r[3] / 2.0 - canvas_rect[1]
          wb_check(
            tally,
            "handle-pos",
            near(cx, br.x, 1.5) && near(cy, br.y, 1.5),
          )
          let w0 = item.w
          dispatch_on(h, "pointerdown", r[0] + r[2] / 2.0, r[1] + r[3] / 2.0)
          dispatch_window(
            "pointermove",
            canvas_rect[0] + br.x + 32.0,
            canvas_rect[1] + br.y + 16.0,
          )
          dispatch_window(
            "pointerup",
            canvas_rect[0] + br.x + 32.0,
            canvas_rect[1] + br.y + 16.0,
          )
          wb_check(tally, "handle-resize", near(item.w, w0 + 32.0, 0.5))
          board.undo_once()
        }
        None => wb_check(tally, "handle-pos", false)
      }
    }
    None => wb_check(tally, "handle-pos", false)
  }
  // Create a note with the tool, then undo it.
  board.reset_view()
  let before_create = board.items.length()
  set_tool(board, NoteTool)
  dispatch_pointer(board.canvas, "pointerdown", 860.0, 780.0, 0)
  dispatch_pointer(board.canvas, "pointerup", 860.0, 780.0, 0)
  wb_check(tally, "create-note", board.items.length() == before_create + 1)
  wb_check(tally, "tool-reset", board.tool == Select)
  board.undo_once()
  wb_check(tally, "undo-create", board.items.length() == before_create)
  // Camera: right-drag pans, wheel zooms at the cursor, color/undo works.
  board.reset_view()
  dispatch_pointer(board.canvas, "pointerdown", 700.0, 400.0, 2)
  dispatch_pointer(board.canvas, "pointermove", 740.0, 425.0, 2)
  dispatch_pointer(board.canvas, "pointerup", 740.0, 425.0, 2)
  let cam = board.stage.camera()
  wb_check(tally, "pan", near(cam.e, 40.0, 0.01) && near(cam.f, 25.0, 0.01))
  let anchor : @geom.Vec2 = { x: 400.0, y: 300.0, }
  let before_zoom = scene_pt(board, anchor)
  dispatch_wheel(board.canvas, anchor.x, anchor.y, -100.0)
  let after_zoom = scene_pt(board, anchor)
  wb_check(
    tally,
    "zoom-anchor",
    near(before_zoom.x, after_zoom.x, 0.01) &&
    near(before_zoom.y, after_zoom.y, 0.01) &&
    board.stage.camera().a > 1.0,
  )
  match board.find(2) {
    Some(item) => {
      board.selected = [item.id]
      board.set_color(3)
      wb_check(tally, "color", item.color == 3)
      board.undo_once()
      wb_check(tally, "undo-color", item.color == 2)
    }
    None => wb_check(tally, "color", false)
  }
  // Edit real DOM text, commit on blur, undo restores it.
  match board.find(1) {
    Some(item) => {
      board.selected = [item.id]
      board.start_edit(item)
      set_body_text(item.el, "Edited on the canvas")
      blur_active()
      wb_check(tally, "edit-text", item_text(item) == "Edited on the canvas")
      board.undo_once()
      wb_check(tally, "undo-text", item_text(item).contains("Double-click"))
    }
    None => wb_check(tally, "edit-text", false)
  }
  board.apply_states(seed, [])
  board.fit_view(90.0, 1.0)
  board.selected = []
  board.update_selection()
  board.update_hud()
  board.undo.clear()
  board.redo.clear()
  @driver.console_log(
    "WB SELFTEST PASS \{tally[0]} FAIL \{tally[1]} items=\{board.items.length()}",
  )
  @driver.console_log("WB SELFTEST DONE")
}
