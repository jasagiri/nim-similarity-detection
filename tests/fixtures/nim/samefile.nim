proc first(a: int): int =
  var r = a
  while r < 100:
    r = r * 2 + 1
    if r mod 7 == 0:
      r = r + 3
  result = r

proc second(b: int): int =
  var s = b
  while s < 200:
    s = s * 3 + 2
    if s mod 9 == 0:
      s = s + 4
  result = s
