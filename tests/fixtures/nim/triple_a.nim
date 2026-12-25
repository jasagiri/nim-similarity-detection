## First place.
import std/strutils

proc total(items: seq[int]): int =
  var sum = 0
  for item in items:
    if item > 0:
      sum += item * 2
    else:
      sum -= 1
  result = sum

echo total(@[1, 2, 3])
