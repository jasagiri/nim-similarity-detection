//// Second place.

/// Sums a list.
pub fn grand(values: List(Int)) -> Int {
  list.fold(values, 0, fn(total, v) {
    case v > 0 {
      True -> total + v * 3
      False -> total - 7
    }
  })
}

pub type Pair {
  Pair(left: Int, right: Int)
}
