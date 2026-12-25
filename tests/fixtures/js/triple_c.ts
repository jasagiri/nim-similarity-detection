const limit = 10;

function count(numbers) {
  let n = 0;
  for (const x of numbers) {
    if (x > 0) {
      n += x * 5;
    } else {
      n -= 2;
    }
  }
  return n;
}

class Box {}
