import gleam/list

pub fn total(items: List(Int)) -> Int {
  list.fold(items, 0, fn(acc, item) {
    case item > 0 {
      True -> acc + item * 2
      False -> acc - 1
    }
  })
}

fn helper() {
  Nil
}
