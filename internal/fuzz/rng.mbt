///|
/// Deterministic xorshift64* PRNG for property-based tests. Generic on
/// purpose: type-specific generators live next to the types they build, so
/// this package stays free of dependencies on library packages.
#derive(Debug)
pub struct Rng {
  priv mut state : UInt64
}

///|
/// Creates a generator from `seed`. Seed `0` is remapped to a fixed nonzero
/// constant so every instance progresses; identical seeds replay identically,
/// which makes property-test failures reproducible from the printed seed.
pub fn Rng::new(seed : UInt64) -> Rng {
  { state: if seed == 0UL { 0x9E3779B97F4A7C15UL } else { seed }, }
}

///|
pub fn Rng::next_u64(self : Rng) -> UInt64 {
  let mut x = self.state
  x = x.lxor(x >> 12)
  x = x.lxor(x << 25)
  x = x.lxor(x >> 27)
  self.state = x
  x * 0x2545F4914F6CDD1DUL
}

///|
/// Uniform `Double` in `[0, 1)` (53-bit mantissa).
pub fn Rng::next_f64(self : Rng) -> Double {
  (self.next_u64() >> 11).to_double() * (1.0 / 9007199254740992.0)
}

///|
/// Uniform `Double` in `[lo, hi)`.
pub fn Rng::next_range(self : Rng, lo : Double, hi : Double) -> Double {
  lo + (hi - lo) * self.next_f64()
}

///|
/// Uniform `Int32` in `[lo, hi]` (inclusive).
pub fn Rng::next_int(self : Rng, lo : Int32, hi : Int32) -> Int32 {
  let span = hi - lo
  if span <= 0 {
    lo
  } else {
    lo + (self.next_u64().to_double() * (span.to_double() + 1.0)).to_int()
  }
}

///|
pub fn Rng::next_bool(self : Rng) -> Bool {
  self.next_f64() < 0.5
}
