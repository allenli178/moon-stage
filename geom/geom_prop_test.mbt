///|
/// Random affine matrix, possibly singular: linear part in [-3, 3], translation
/// in [-100, 100]. Values stay small so epsilon comparisons are meaningful.
fn rng_next_mat3(rng : @fuzz.Rng) -> @geom.Mat3 {
  {
    a: rng.next_range(-3.0, 3.0),
    b: rng.next_range(-3.0, 3.0),
    c: rng.next_range(-3.0, 3.0),
    d: rng.next_range(-3.0, 3.0),
    e: rng.next_range(-100.0, 100.0),
    f: rng.next_range(-100.0, 100.0),
  }
}

///|
/// `translate * shear * scale` composition — invertible by construction
/// (determinant = sx * sy > 0), covering translation, shear and anisotropic
/// scaling without trigonometric precision pitfalls.
fn rng_next_invertible_mat3(rng : @fuzz.Rng) -> @geom.Mat3 {
  let t = @geom.Mat3::translate(
    rng.next_range(-100.0, 100.0),
    rng.next_range(-100.0, 100.0),
  )
  let sh = @geom.Mat3::shear(rng.next_range(-2.0, 2.0))
  let s = @geom.Mat3::scale(rng.next_range(0.5, 2.0), rng.next_range(0.5, 2.0))
  t.mul(sh).mul(s)
}

///|
test "I2: matrix multiplication is associative" {
  let rng = @fuzz.Rng::new(0xA11CE)
  for _ in 0..<500 {
    let a = rng_next_mat3(rng)
    let b = rng_next_mat3(rng)
    let c = rng_next_mat3(rng)
    let ab_c = a.mul(b).mul(c)
    let a_bc = a.mul(b.mul(c))
    assert_true(
      ab_c.approx_eq(a_bc, eps=1.0e-8),
      msg="associativity violated (seeded rng, reproduce by rerunning)",
    )
  }
}

///|
test "I2: identity is neutral on both sides" {
  let rng = @fuzz.Rng::new(0xB0B)
  let i = @geom.Mat3::identity()
  for _ in 0..<200 {
    let m = rng_next_mat3(rng)
    assert_true(i.mul(m).approx_eq(m))
    assert_true(m.mul(i).approx_eq(m))
  }
}

///|
test "I2: application composes like matrix multiplication" {
  let rng = @fuzz.Rng::new(0xC0FFEE)
  for _ in 0..<500 {
    let a = rng_next_mat3(rng)
    let b = rng_next_mat3(rng)
    let p : @geom.Vec2 = {
      x: rng.next_range(-50.0, 50.0),
      y: rng.next_range(-50.0, 50.0),
    }
    let direct = a.mul(b).apply(p)
    let staged = a.apply(b.apply(p))
    assert_true(direct.approx_eq(staged, eps=1.0e-8))
  }
}

///|
test "I2: inverse roundtrip restores the identity" {
  let rng = @fuzz.Rng::new(0xD00D)
  let i = @geom.Mat3::identity()
  for _ in 0..<500 {
    let m = rng_next_invertible_mat3(rng)
    guard m.inverse() is Some(inv) else {
      fail("generated matrix must be invertible")
    }
    assert_true(m.mul(inv).approx_eq(i, eps=1.0e-8))
    assert_true(inv.mul(m).approx_eq(i, eps=1.0e-8))
  }
}

///|
test "I2: affine maps preserve affine combinations (interpolation)" {
  let rng = @fuzz.Rng::new(0xE11A)
  for _ in 0..<500 {
    let m = rng_next_mat3(rng)
    let p1 : @geom.Vec2 = {
      x: rng.next_range(-50.0, 50.0),
      y: rng.next_range(-50.0, 50.0),
    }
    let p2 : @geom.Vec2 = {
      x: rng.next_range(-50.0, 50.0),
      y: rng.next_range(-50.0, 50.0),
    }
    let t = rng.next_f64()
    let lerped = m.apply(p1.lerp(p2, t))
    let mapped = m.apply(p1).lerp(m.apply(p2), t)
    assert_true(lerped.approx_eq(mapped, eps=1.0e-8))
  }
}

///|
test "I2: transform_aabb is translation/scale exact and rotation superset" {
  let rng = @fuzz.Rng::new(0xF17E)
  for _ in 0..<300 {
    let r = @geom.Rect::new(
      x=rng.next_range(-20.0, 20.0),
      y=rng.next_range(-20.0, 20.0),
      width=rng.next_range(0.0, 40.0),
      height=rng.next_range(0.0, 40.0),
    )
    // translation + scale must map the rect onto itself exactly
    let m = @geom.Mat3::translate(
      rng.next_range(-50.0, 50.0),
      rng.next_range(-50.0, 50.0),
    ).mul(@geom.Mat3::scale(rng.next_range(0.5, 3.0), rng.next_range(0.5, 3.0)))
    let out = r.transform_aabb(m)
    let expected = m.apply({ x: r.x, y: r.y, })
    assert_true(
      out.approx_eq(
        @geom.Rect::new(
          x=expected.x,
          y=expected.y,
          width=r.width * m.a,
          height=r.height * m.d,
        ),
        eps=1.0e-8,
      ),
    )
    // aabb of a rotated rect must contain all four transformed corners
    let rot = @geom.Mat3::rotate(rng.next_range(-@math.PI, @math.PI))
    let aabb = r.transform_aabb(rot)
    let corners : Array[@geom.Vec2] = [
      { x: r.x, y: r.y, },
      { x: r.x + r.width, y: r.y, },
      { x: r.x, y: r.y + r.height, },
      { x: r.x + r.width, y: r.y + r.height, },
    ]
    for corner in corners {
      let p = rot.apply(corner)
      assert_true(p.x >= aabb.x - 1.0e-8 && p.x <= aabb.x + aabb.width + 1.0e-8)
      assert_true(
        p.y >= aabb.y - 1.0e-8 && p.y <= aabb.y + aabb.height + 1.0e-8,
      )
    }
  }
}

///|
test "I2: determinism — same seed replays the same sequence" {
  let a = @fuzz.Rng::new(42)
  let b = @fuzz.Rng::new(42)
  for _ in 0..<50 {
    assert_eq(a.next_u64(), b.next_u64())
    assert_eq(a.next_f64(), b.next_f64())
    assert_eq(a.next_int(-5, 5), b.next_int(-5, 5))
  }
}
