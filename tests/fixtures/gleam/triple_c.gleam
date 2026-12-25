import gleam/io

const limit = 10

pub fn count(numbers: List(Int)) -> Int {
  list.fold(numbers, 0, fn(n, x) {
    case x > 0 {
      True -> n + x * 5
      False -> n - 2
    }
  })
}

const done = "done"
