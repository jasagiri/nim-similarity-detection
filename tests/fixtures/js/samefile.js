function first(a) {
  let r = a;
  while (r < 100) {
    r = r * 2 + 1;
    if (r % 7 === 0) {
      r = r + 3;
    }
  }
  return r;
}

function second(b) {
  let s = b;
  while (s < 200) {
    s = s * 3 + 2;
    if (s % 9 === 0) {
      s = s + 4;
    }
  }
  return s;
}
