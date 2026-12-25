pub fn first(a: Int) -> Int {
  case a < 100 {
    True -> first(a * 2 + 1)
    False -> a + 3
  }
}

pub fn second(b: Int) -> Int {
  case b < 200 {
    True -> second(b * 3 + 2)
    False -> b + 4
  }
}
