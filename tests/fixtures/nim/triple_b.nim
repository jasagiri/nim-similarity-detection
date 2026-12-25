## Second place.

proc grand(values: seq[int]): int =
  var acc = 0
  for v in values:
    if v > 0:
      acc += v * 3
    else:
      acc -= 7
  result = acc

type Pair = object
  left, right: int
