import std/os

let table = 1

proc sumPositive(numbers: seq[int]): int =
  var count = 0
  for n in numbers:
    if n > 0:
      count += n * 5
    else:
      count -= 2
  result = count

proc main() =
  discard sumPositive(@[1])
