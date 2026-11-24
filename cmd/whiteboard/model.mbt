///|
/// A whiteboard item. Notes and text boxes keep their text in a real
/// `contenteditable` DOM node, so the canvas snapshot stays searchable and
/// editable; shapes are plain divs.
#derive(Eq)
priv enum ItemKind {
  Note
  Rect
  Ellipse
  Text
}

///|
#derive(Eq)
priv enum Tool {
  Select
  Hand
  NoteTool
  RectTool
  EllipseTool
  TextTool
}

///|
fn kind_tag(kind : ItemKind) -> String {
  match kind {
    Note => "note"
    Rect => "rect"
    Ellipse => "ellipse"
    Text => "text"
  }
}

///|
fn kind_of_tag(tag : String) -> ItemKind {
  match tag {
    "rect" => Rect
    "ellipse" => Ellipse
    "text" => Text
    _ => Note
  }
}

///|
priv struct Item {
  id : @core.NodeId
  kind : ItemKind
  el : @driver.Element
  mut x : Double
  mut y : Double
  mut w : Double
  mut h : Double
  /// Rotation in radians, about the box center.
  mut rot : Double
  mut color : Int32
}

///|
/// Rotation about the box center: translate(cx,cy) * rotate(rot) *
/// translate(-w/2,-h/2). `x,y` stay the unrotated top-left.
fn Item::matrix(self : Self) -> @geom.Mat3 {
  @geom.Mat3::translate(self.x + self.w / 2.0, self.y + self.h / 2.0)
  .mul(@geom.Mat3::rotate(self.rot))
  .mul(@geom.Mat3::translate(-self.w / 2.0, -self.h / 2.0))
}

///|
fn Item::props(self : Self) -> @core.HtmlProps {
  @core.HtmlProps::make(
    size={ width: self.w, height: self.h, },
    transform=self.matrix(),
  )
}

///|
fn Item::center(self : Self) -> @geom.Vec2 {
  { x: self.x + self.w / 2.0, y: self.y + self.h / 2.0, }
}

///|
fn Item::editable(self : Self) -> Bool {
  match self.kind {
    Note | Text => true
    _ => false
  }
}

///|
priv struct ItemState {
  id : Int32
  kind : ItemKind
  x : Double
  y : Double
  w : Double
  h : Double
  rot : Double
  color : Int32
  text : String
}

///|
priv struct Snapshot {
  items : Array[ItemState]
  selected : Array[Int32]
}

///|
priv struct DragState {
  mut active : Bool
  mut start : @geom.Vec2
  origins : Array[(Int32, Double, Double)]
  mut before : Snapshot?
  mut moved : Bool
}

///|
priv struct BandState {
  mut active : Bool
  mut start : @geom.Vec2
}

///|
priv struct CreateState {
  mut active : Bool
  mut tool : Tool
  mut start_scene : @geom.Vec2
  mut start_screen : @geom.Vec2
}

///|
priv struct ResizeState {
  mut active : Bool
  mut sx : Double
  mut sy : Double
  mut id : Int32
  mut before : Snapshot?
}

///|
priv struct RotateState {
  mut active : Bool
  mut id : Int32
  mut before : Snapshot?
}

///|
/// Whiteboard state: items (paint order = array order), selection, tools,
/// drag/resize/rotate sessions and undo history. `elements` keeps every
/// element ever created (detached ones included) so undo can re-attach a
/// deleted note with its original DOM node.
priv struct Board {
  stage : @stage.Stage
  canvas : @driver.HtmlCanvasElement
  doc : @driver.Document
  items : Array[Item]
  elements : Map[Int32, @driver.Element]
  mut selected : Array[@core.NodeId]
  mut tool : Tool
  mut color : Int32
  mut next_id : Int32
  undo : Array[Snapshot]
  redo : Array[Snapshot]
  drag : DragState
  band : BandState
  create : CreateState
  resize : ResizeState
  rotate : RotateState
  mut panning : Bool
  mut pan_from : @geom.Vec2
  mut pan_camera : @geom.Mat3
  mut space_down : Bool
  mut shift_down : Bool
  mut alt_down : Bool
  handles : Array[(@driver.Element, Double, Double)]
  rotate_handle : @driver.Element?
  sel_box : @driver.Element?
  hud : @driver.Element
  zoom_label : @driver.Element
  mut save_pending : Bool
  /// Snapshot captured when a note entered edit mode (committed on blur).
  mut edit_before : Snapshot?
  mut edit_id : Int32
  /// Element ids whose input/blur hooks are installed (once per element).
  hooked : Map[Int32, Unit]
}

///|
fn Board::find(self : Self, id : Int32) -> Item? {
  for item in self.items {
    if item.id.value == id {
      return Some(item)
    }
  }
  None
}

///|
fn Board::is_selected(self : Self, id : @core.NodeId) -> Bool {
  for s in self.selected {
    if s.value == id.value {
      return true
    }
  }
  false
}

///|
fn Board::selected_items(self : Self) -> Array[Item] {
  let out : Array[Item] = []
  for item in self.items {
    if self.is_selected(item.id) {
      out.push(item)
    }
  }
  out
}

///|
fn Board::snapshot(self : Self) -> Snapshot {
  let states : Array[ItemState] = []
  for item in self.items {
    let text = if item.editable() { read_body_text(item.el) } else { "" }
    states.push({
      id: item.id.value,
      kind: item.kind,
      x: item.x,
      y: item.y,
      w: item.w,
      h: item.h,
      rot: item.rot,
      color: item.color,
      text,
    })
  }
  let selected : Array[Int32] = []
  for s in self.selected {
    selected.push(s.value)
  }
  { items: states, selected, }
}

///|
/// Pushes a snapshot captured before a mutation (drag/resize/edit start).
fn Board::push_history(self : Self, snap : Snapshot) -> Unit {
  self.undo.push(snap)
  if self.undo.length() > 80 {
    let _ = self.undo.remove(0)
  }
  self.redo.clear()
}

///|
fn Board::push_undo(self : Self) -> Unit {
  self.undo.push(self.snapshot())
  if self.undo.length() > 80 {
    let _ = self.undo.remove(0)
  }
  self.redo.clear()
}

///|
let storage_key : String = "moon-stage.whiteboard.v1"

///|
fn jnum(v : Double) -> @json.Json {
  @json.to_json(v)
}

///|
fn ItemState::to_json(s : Self) -> @json.Json {
  @json.to_json([
    @json.to_json(kind_tag(s.kind)),
    jnum(s.id.to_double()),
    jnum(s.x),
    jnum(s.y),
    jnum(s.w),
    jnum(s.h),
    jnum(s.rot),
    jnum(s.color.to_double()),
    @json.to_json(s.text),
  ])
}

///|
fn json_num(j : @json.Json) -> Double {
  match j {
    @json.Json::Number(v, ..) => v
    _ => 0.0
  }
}

///|
fn json_str(j : @json.Json) -> String {
  match j {
    @json.Json::String(s) => s
    _ => ""
  }
}

///|
fn json_int(j : @json.Json) -> Int32 {
  json_num(j).to_int()
}

///|
fn parse_items(raw : String) -> Array[ItemState] {
  let out : Array[ItemState] = []
  if raw == "" {
    return out
  }
  let root = Some(@json.parse(raw)) catch { _ => None }
  match root {
    None => ()
    Some(json) =>
      match json {
        @json.Json::Array(rows) =>
          for row in rows {
            match row {
              @json.Json::Array(cols) =>
                if cols.length() >= 9 {
                  out.push({
                    kind: kind_of_tag(json_str(cols[0])),
                    id: json_int(cols[1]),
                    x: json_num(cols[2]),
                    y: json_num(cols[3]),
                    w: json_num(cols[4]),
                    h: json_num(cols[5]),
                    rot: json_num(cols[6]),
                    color: json_int(cols[7]),
                    text: json_str(cols[8]),
                  })
                }
              _ => ()
            }
          }
        _ => ()
      }
  }
  out
}

///|
fn encode_items(items : Array[ItemState]) -> String {
  let arr : Array[@json.Json] = []
  for item in items {
    arr.push(item.to_json())
  }
  @json.to_json(arr).stringify()
}
