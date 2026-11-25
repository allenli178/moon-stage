///|
/// Reference model for `hit_stack_next`: the straightforward quadratic version.
/// The linear implementation must agree with it on every op sequence.
fn ref_push_top(stack : Array[NodeId], id : NodeId) -> Array[NodeId] {
  let out : Array[NodeId] = []
  for existing in stack {
    if !(existing == id) {
      out.push(existing)
    }
  }
  out.push(id)
  out
}

///|
fn ref_index(stack : Array[NodeId], id : NodeId) -> Int32 {
  let mut i = 0
  for existing in stack {
    if existing == id {
      return i
    }
    i += 1
  }
  -1
}

///|
fn ref_hit_stack_next(
  prev : Array[NodeId],
  ops : Array[PlanOp],
) -> Array[NodeId] {
  let mut stack : Array[NodeId] = prev.rev()
  let drawn : Array[NodeId] = []
  for op in ops {
    match op {
      DrawElement(id~, preserve_geometry~, ..) => {
        drawn.push(id)
        if !preserve_geometry {
          stack = ref_push_top(stack, id)
        }
      }
      DrawElementTransformed(id~, preserve_geometry~, ..) => {
        drawn.push(id)
        if !preserve_geometry {
          stack = ref_push_top(stack, id)
        }
      }
      UpdateGeometry(id~, preserve_hit_order~, ..) =>
        if preserve_hit_order {
          if ref_index(stack, id) < 0 {
            stack.push(id)
          }
        } else {
          stack = ref_push_top(stack, id)
        }
      ClearGeometry(id~) => {
        let out : Array[NodeId] = []
        for existing in stack {
          if !(existing == id) {
            out.push(existing)
          }
        }
        stack = out
      }
      PushClip(..)
      | PopClip
      | PushOpacity(..)
      | PopOpacity
      | StrokePath(..)
      | FillPath(..) => ()
    }
  }
  let filtered : Array[NodeId] = []
  for id in stack {
    if ref_index(drawn, id) >= 0 {
      filtered.push(id)
    }
  }
  filtered.rev()
}

///|
/// 4 op kinds x 3 ids, sequences of length 4, over all 6 previous orders.
test "hit_stack_next matches the reference implementation exhaustively" {
  let ids : Array[NodeId] = [{ value: 0, }, { value: 1, }, { value: 2, }]
  let perms : Array[Array[NodeId]] = [
    [ids[0], ids[1], ids[2]],
    [ids[0], ids[2], ids[1]],
    [ids[1], ids[0], ids[2]],
    [ids[1], ids[2], ids[0]],
    [ids[2], ids[0], ids[1]],
    [ids[2], ids[1], ids[0]],
    [],
  ]
  let dst = @geom.Rect::new(x=0.0, y=0.0, width=1.0, height=1.0)
  fn op(kind : Int32, id : NodeId) -> PlanOp {
    match kind {
      0 => DrawElement(id~, dest=dst, src=None, preserve_geometry=false)
      1 => DrawElement(id~, dest=dst, src=None, preserve_geometry=true)
      2 =>
        UpdateGeometry(id~, transform=None, clip=None, preserve_hit_order=true)
      _ =>
        UpdateGeometry(id~, transform=None, clip=None, preserve_hit_order=false)
    }
  }

  let mut checked = 0
  for prev in perms {
    let mut a = 0
    while a < 12 {
      let mut b = 0
      while b < 12 {
        let mut c = 0
        while c < 12 {
          let mut d = 0
          while d < 12 {
            let ops : Array[PlanOp] = [
              op(a / 3, ids[a % 3]),
              op(b / 3, ids[b % 3]),
              op(c / 3, ids[c % 3]),
              op(d / 3, ids[d % 3]),
            ]
            // sprinkle a clear as the 5th op half the time
            if (a + b + c + d) % 2 == 0 {
              ops.push(ClearGeometry(id=ids[(a + d) % 3]))
            }
            let got = hit_stack_next(prev, ops)
            let want = ref_hit_stack_next(prev, ops)
            assert_eq(got.length(), want.length())
            for i, id in want {
              assert_eq(got[i], id)
            }
            checked += 1
            d += 1
          }
          c += 1
        }
        b += 1
      }
      a += 1
    }
  }
  assert_true(checked > 10000)
}
