proc fibonacci(n: int): int =
  if n < 2:
    return n
  fibonacci(n - 1) + fibonacci(n - 2)

echo fibonacci(10)
