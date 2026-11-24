///|
fn item_class(kind : ItemKind, color : Int32) -> String {
  "wb-item wb-\{kind_tag(kind)} t\{color}"
}

///|
/// Creates the real DOM node for an item. Notes and text boxes get an inner
/// `.body` that becomes `contenteditable` while editing; the outer div is
/// what the scene draws.
fn make_element(
  doc : @driver.Document,
  kind : ItemKind,
  color : Int32,
  w : Double,
  h : Double,
  text : String,
) -> @driver.Element {
  let el = doc.create_element_raw("div")
  el.set_attribute("drawable", "")
  el.set_attribute("class", item_class(kind, color))
  el.set_style("position", "absolute")
  el.set_style("left", "0px")
  el.set_style("top", "0px")
  el.set_style("width", "\{w}px")
  el.set_style("height", "\{h}px")
  match kind {
    Note | Text => {
      let body = doc.create_element_raw("div")
      body.set_attribute("class", "body")
      body.set_attribute("contenteditable", "false")
      body.set_attribute("spellcheck", "false")
      body.set_text_content(text)
      el.append_child(body)
      set_editable(el, false)
    }
    _ => ()
  }
  el
}

///|
fn style_item(item : Item) -> Unit {
  item.el.set_attribute("class", item_class(item.kind, item.color))
  item.el.set_style("width", "\{item.w}px")
  item.el.set_style("height", "\{item.h}px")
}

///|
/// Current text of an item (read from the DOM, the source of truth while
/// editing).
fn item_text(item : Item) -> String {
  if item.editable() {
    read_body_text(item.el)
  } else {
    ""
  }
}

///|
/// Replaces the scene tree with the model's current paint order. Node ids are
/// allocated by the board, not a builder, so an existing DOM element keeps its
/// binding across rebuilds (add/delete/z-order/undo).
fn Board::rebuild(self : Self) -> Unit {
  let children : Array[@core.SceneNode] = []
  for item in self.items {
    children.push(@core.SceneNode::Html(id=item.id, props=item.props()))
  }
  self.stage.set_scene(
    root=@core.SceneBuilder::group(@geom.Mat3::identity(), children),
  )
}

///|
fn Board::update_selection(self : Self) -> Unit {
  for item in self.items {
    item.el.toggle_class("sel", self.is_selected(item.id))
  }
  self.update_handles()
}

///|
fn item_quad(m : @geom.Mat3, w : Double, h : Double) -> Array[@geom.Vec2] {
  [
    m.apply({ x: 0.0, y: 0.0, }),
    m.apply({ x: w, y: 0.0, }),
    m.apply({ x: w, y: h, }),
    m.apply({ x: 0.0, y: h, }),
  ]
}

///|
/// Point on the item's screen quad for handle direction (sx, sy), where each
/// component is -1, 0 or 1.
fn handle_point(q : Array[@geom.Vec2], sx : Double, sy : Double) -> @geom.Vec2 {
  let t = (sx + 1.0) / 2.0
  let u = (sy + 1.0) / 2.0
  let top = q[0].lerp(q[1], t)
  let bottom = q[3].lerp(q[2], t)
  top.lerp(bottom, u)
}

///|
fn place(el : @driver.Element, p : @geom.Vec2, on : Bool) -> Unit {
  el.set_style("left", "\{p.x}px")
  el.set_style("top", "\{p.y}px")
  el.set_style("display", if on { "block" } else { "none" })
}

///|
/// Positions the overlay handles/outline for the current selection and
/// camera. Handles sit on the exact rotated quad, so resize/rotate stay
/// correct after the camera zooms or pans.
fn Board::update_handles(self : Self) -> Unit {
  let selected = self.selected_items()
  let single = selected.length() == 1
  for entry in self.handles {
    let (el, sx, sy) = entry
    if single {
      let item = selected[0]
      let q = item_quad(self.stage.camera().mul(item.matrix()), item.w, item.h)
      place(el, handle_point(q, sx, sy), true)
    } else {
      el.set_style("display", "none")
    }
  }
  match self.rotate_handle {
    Some(el) =>
      if single {
        let item = selected[0]
        let q = item_quad(
          self.stage.camera().mul(item.matrix()),
          item.w,
          item.h,
        )
        let top_mid = q[0].lerp(q[1], 0.5)
        let bottom_mid = q[3].lerp(q[2], 0.5)
        let dx = top_mid.x - bottom_mid.x
        let dy = top_mid.y - bottom_mid.y
        let len = (dx * dx + dy * dy).sqrt().max(1.0e-6)
        place(
          el,
          { x: top_mid.x + dx / len * 34.0, y: top_mid.y + dy / len * 34.0, },
          true,
        )
      } else {
        el.set_style("display", "none")
      }
    None => ()
  }
  match self.sel_box {
    Some(box) =>
      if selected.length() > 1 {
        let mut min_x = 1.0e9
        let mut min_y = 1.0e9
        let mut max_x = -1.0e9
        let mut max_y = -1.0e9
        for item in selected {
          let q = item_quad(
            self.stage.camera().mul(item.matrix()),
            item.w,
            item.h,
          )
          for p in q {
            min_x = min_x.min(p.x)
            min_y = min_y.min(p.y)
            max_x = max_x.max(p.x)
            max_y = max_y.max(p.y)
          }
        }
        box.set_style("left", "\{min_x - 6.0}px")
        box.set_style("top", "\{min_y - 6.0}px")
        box.set_style("width", "\{max_x - min_x + 12.0}px")
        box.set_style("height", "\{max_y - min_y + 12.0}px")
        box.set_style("display", "block")
      } else {
        box.set_style("display", "none")
      }
    None => ()
  }
}

///|
fn Board::update_hud(self : Self) -> Unit {
  let n = self.items.length()
  let m = self.selected.length()
  let noun = if n == 1 { "item" } else { "items" }
  let extra = if m == 0 {
    ""
  } else if m == 1 {
    " · 1 selected"
  } else {
    " · \{m} selected"
  }
  self.hud.set_text_content("\{n} \{noun}\{extra}")
  let z = js_round(self.stage.camera().a * 100.0)
  self.zoom_label.set_text_content("\{z.to_int()}%")
}

///|
fn Board::save(self : Self) -> Unit {
  storage_set(storage_key, encode_items(self.snapshot().items))
  self.save_pending = false
}

///|
/// Coalesces typing bursts into one localStorage write.
fn Board::schedule_save(self : Self) -> Unit {
  if self.save_pending {
    return
  }
  self.save_pending = true
  @driver.set_timeout(350, () => {
    self.save_pending = false
    self.save()
  })
}

///|
fn Board::add_item(
  self : Self,
  kind : ItemKind,
  color : Int32,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  text : String,
  focus : Bool,
) -> Item {
  let id : @core.NodeId = { value: self.next_id, }
  self.next_id += 1
  let el = make_element(self.doc, kind, color, w, h, text)
  self.canvas.append_child(el)
  self.elements[id.value] = el
  self.stage.bind(id~, element=el)
  self.attach_hooks(id.value, el)
  let item : Item = { id, kind, el, x, y, w, h, rot: 0.0, color, }
  self.items.push(item)
  if focus && item.editable() {
    @driver.set_timeout(0, () => {
      set_editable(el, true)
      focus_element(el)
    })
  }
  item
}

///|
fn Board::delete_selected(self : Self) -> Unit {
  if self.selected.length() == 0 {
    return
  }
  self.finish_edit()
  self.push_undo()
  let keep : Array[Item] = []
  for item in self.items {
    if self.is_selected(item.id) {
      remove_element(item.el)
    } else {
      keep.push(item)
    }
  }
  self.items.clear()
  for item in keep {
    self.items.push(item)
  }
  self.selected = []
  self.rebuild()
  self.update_selection()
  self.update_hud()
  self.save()
}

///|
fn Board::duplicate_selected(self : Self) -> Unit {
  let picked = self.selected_items()
  if picked.length() == 0 {
    return
  }
  self.push_undo()
  let copies : Array[@core.NodeId] = []
  for item in picked {
    let copy = self.add_item(
      item.kind,
      item.color,
      item.x + 24.0,
      item.y + 24.0,
      item.w,
      item.h,
      item_text(item),
      false,
    )
    copies.push(copy.id)
  }
  self.selected = copies
  self.rebuild()
  self.update_selection()
  self.update_hud()
  self.save()
}

///|
fn Board::reorder_selected(self : Self, to_front : Bool) -> Unit {
  if self.selected.length() == 0 {
    return
  }
  self.push_undo()
  let picked : Array[Item] = []
  let rest : Array[Item] = []
  for item in self.items {
    if self.is_selected(item.id) {
      picked.push(item)
    } else {
      rest.push(item)
    }
  }
  self.items.clear()
  if to_front {
    for item in rest {
      self.items.push(item)
    }
    for item in picked {
      self.items.push(item)
    }
  } else {
    for item in picked {
      self.items.push(item)
    }
    for item in rest {
      self.items.push(item)
    }
  }
  self.rebuild()
  self.update_hud()
  self.save()
}

///|
fn Board::set_color(self : Self, color : Int32) -> Unit {
  self.color = color
  let mut i = 0
  while i < 6 {
    match self.doc.query_selector("#sw\{i}") {
      Some(el) => el.toggle_class("on", i == color)
      None => ()
    }
    i += 1
  }
  if self.selected.length() == 0 {
    return
  }
  self.push_undo()
  for item in self.items {
    if self.is_selected(item.id) {
      item.color = color
      style_item(item)
    }
  }
  self.update_selection()
  self.save()
}

///|
/// Applies a snapshot (undo/redo, load, seed). Existing elements are reused;
/// deleted ones are re-attached from `elements`, so a note keeps its DOM
/// identity — and its text — across history.
fn Board::apply_states(
  self : Self,
  states : Array[ItemState],
  selected : Array[Int32],
) -> Unit {
  self.clear_edit()
  let old : Map[Int32, Item] = Map([])
  for item in self.items {
    old[item.id.value] = item
  }
  let used : Map[Int32, Unit] = Map([])
  let next : Array[Item] = []
  let mut max_id = -1
  for s in states {
    used[s.id] = ()
    if s.id > max_id {
      max_id = s.id
    }
    match old.get(s.id) {
      Some(item) => {
        item.x = s.x
        item.y = s.y
        item.w = s.w
        item.h = s.h
        item.rot = s.rot
        item.color = s.color
        style_item(item)
        if item.editable() {
          set_body_text(item.el, s.text)
        }
        next.push(item)
      }
      None => {
        let el = match self.elements.get(s.id) {
          Some(existing) => {
            self.canvas.append_child(existing)
            existing
          }
          None => {
            let created = make_element(
              self.doc,
              s.kind,
              s.color,
              s.w,
              s.h,
              s.text,
            )
            self.canvas.append_child(created)
            self.elements[s.id] = created
            created
          }
        }
        let id : @core.NodeId = { value: s.id, }
        self.stage.bind(id~, element=el)
        self.attach_hooks(s.id, el)
        let item : Item = {
          id,
          kind: s.kind,
          el,
          x: s.x,
          y: s.y,
          w: s.w,
          h: s.h,
          rot: s.rot,
          color: s.color,
        }
        if item.editable() {
          set_body_text(el, s.text)
        }
        next.push(item)
      }
    }
  }
  for item in self.items {
    if used.get(item.id.value) is None {
      remove_element(item.el)
    }
  }
  self.items.clear()
  for item in next {
    self.items.push(item)
  }
  if self.next_id <= max_id {
    self.next_id = max_id + 1
  }
  let sel : Array[@core.NodeId] = []
  for id in selected {
    if self.find(id) is Some(_) {
      sel.push({ value: id, })
    }
  }
  self.selected = sel
  self.rebuild()
  self.update_selection()
  self.update_hud()
}

///|
fn Board::undo_once(self : Self) -> Unit {
  match self.undo.pop() {
    Some(prev) => {
      self.redo.push(self.snapshot())
      self.apply_states(prev.items, prev.selected)
      self.save()
    }
    None => ()
  }
}

///|
fn Board::redo_once(self : Self) -> Unit {
  match self.redo.pop() {
    Some(next) => {
      self.undo.push(self.snapshot())
      self.apply_states(next.items, next.selected)
      self.save()
    }
    None => ()
  }
}

///|
fn wrap(v : Double, period : Double) -> Double {
  v - (v / period).to_int().to_double() * period
}

///|
/// Dot grid behind the scene. CSS draws it, the camera moves it: spacing
/// follows zoom and the offset follows pan, so the grid reads as one surface
/// with the items without another draw pass.
fn Board::sync_grid(self : Self) -> Unit {
  let cam = self.stage.camera()
  let spacing = (24.0 * cam.a).clamp(min=9.0, max=72.0)
  let canvas = self.canvas.as_element()
  canvas.set_style("background-size", "\{spacing}px \{spacing}px")
  canvas.set_style(
    "background-position",
    "\{wrap(cam.e, spacing)}px \{wrap(cam.f, spacing)}px",
  )
}

///|
fn Board::set_camera_synced(self : Self, m : @geom.Mat3) -> Unit {
  self.stage.set_camera(m)
  self.sync_grid()
  self.update_handles()
  self.update_hud()
}

///|
fn Board::zoom_at(self : Self, p : @geom.Vec2, delta_y : Double) -> Unit {
  let cur = self.stage.camera().a.max(1.0e-4)
  let factor = if delta_y < 0.0 { 1.12 } else { 1.0 / 1.12 }
  let next = (cur * factor).clamp(min=0.15, max=5.0)
  let k = next / cur
  if (k - 1.0).abs() < 1.0e-6 {
    return
  }
  self.set_camera_synced(
    @geom.Mat3::around_point(p, @geom.Mat3::scale(k, k)).mul(
      self.stage.camera(),
    ),
  )
}

///|
fn Board::content_bounds(self : Self) -> @geom.Rect? {
  if self.items.length() == 0 {
    return None
  }
  let mut min_x = 1.0e9
  let mut min_y = 1.0e9
  let mut max_x = -1.0e9
  let mut max_y = -1.0e9
  for item in self.items {
    let q = item_quad(item.matrix(), item.w, item.h)
    for p in q {
      min_x = min_x.min(p.x)
      min_y = min_y.min(p.y)
      max_x = max_x.max(p.x)
      max_y = max_y.max(p.y)
    }
  }
  Some(
    @geom.Rect::new(
      x=min_x,
      y=min_y,
      width=(max_x - min_x).max(1.0),
      height=(max_y - min_y).max(1.0),
    ),
  )
}

///|
fn Board::fit_view(self : Self, margin : Double, max_zoom : Double) -> Unit {
  guard self.content_bounds() is Some(bounds) else { return }
  let vp = self.stage.viewport().size
  let scale = (vp.width / (bounds.width + margin * 2.0))
    .min(vp.height / (bounds.height + margin * 2.0))
    .clamp(min=0.15, max=max_zoom)
  let cx = bounds.x + bounds.width / 2.0
  let cy = bounds.y + bounds.height / 2.0
  self.set_camera_synced(
    @geom.Mat3::translate(vp.width / 2.0, vp.height / 2.0)
    .mul(@geom.Mat3::scale(scale, scale))
    .mul(@geom.Mat3::translate(-cx, -cy)),
  )
}

///|
fn Board::reset_view(self : Self) -> Unit {
  self.set_camera_synced(@geom.Mat3::identity())
}

///|
/// First-run content: enough to try every interaction without reading docs.
fn seed_states() -> Array[ItemState] {
  [
    {
      id: 0,
      kind: Text,
      x: 120.0,
      y: 88.0,
      w: 640.0,
      h: 64.0,
      rot: 0.0,
      color: 6,
      text: "A whiteboard whose text is real.",
    },
    {
      id: 1,
      kind: Note,
      x: 120.0,
      y: 200.0,
      w: 250.0,
      h: 184.0,
      rot: 0.0,
      color: 0,
      text: "Double-click to edit.\n\nSelect this sentence — it is real DOM, so copy and Ctrl+F work.",
    },
    {
      id: 2,
      kind: Note,
      x: 410.0,
      y: 236.0,
      w: 250.0,
      h: 184.0,
      rot: 0.0,
      color: 2,
      text: "Drag to move.\n\nPull any corner or edge to resize; the dot above rotates.",
    },
    {
      id: 3,
      kind: Note,
      x: 700.0,
      y: 188.0,
      w: 250.0,
      h: 184.0,
      rot: 0.0,
      color: 3,
      text: "Right-drag or hold Space to pan.\n\nWheel zooms at the cursor. Press F to fit the board.",
    },
    {
      id: 4,
      kind: Ellipse,
      x: 176.0,
      y: 470.0,
      w: 190.0,
      h: 190.0,
      rot: 0.0,
      color: 4,
      text: "",
    },
    {
      id: 5,
      kind: Rect,
      x: 430.0,
      y: 470.0,
      w: 330.0,
      h: 150.0,
      rot: 0.0,
      color: 5,
      text: "",
    },
  ]
}

///|
/// Installs the per-element edit hooks once (elements survive undo/redo, so
/// re-attaching would double-fire).
fn Board::attach_hooks(self : Self, id : Int32, el : @driver.Element) -> Unit {
  if self.hooked.get(id) is Some(_) {
    return
  }
  self.hooked[id] = ()
  on_input(el, () => self.schedule_save())
  on_blur(el, () => self.finish_edit())
}

///|
fn Board::start_edit(self : Self, item : Item) -> Unit {
  if !item.editable() {
    return
  }
  self.finish_edit()
  self.edit_before = Some(self.snapshot())
  self.edit_id = item.id.value
  set_editable(item.el, true)
  focus_element(item.el)
}

///|
/// Leaves edit mode. The snapshot taken on focus becomes an undo step only
/// when the text actually changed.
fn Board::finish_edit(self : Self) -> Unit {
  match self.edit_before {
    Some(prev) => {
      let id = self.edit_id
      self.edit_before = None
      self.edit_id = -1
      match self.elements.get(id) {
        Some(el) => set_editable(el, false)
        None => ()
      }
      let mut changed = false
      match self.find(id) {
        Some(item) => {
          let now = item_text(item)
          for st in prev.items {
            if st.id == id && st.text != now {
              changed = true
            }
          }
        }
        None => ()
      }
      if changed {
        self.push_history(prev)
        self.save()
      }
    }
    None => ()
  }
}

///|
fn Board::clear_edit(self : Self) -> Unit {
  self.edit_before = None
  self.edit_id = -1
}
