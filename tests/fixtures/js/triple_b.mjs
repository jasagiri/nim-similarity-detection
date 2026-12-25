// Second place.

function grand(values) {
  let acc = 0;
  for (const v of values) {
    if (v > 0) {
      acc += v * 3;
    } else {
      acc -= 7;
    }
  }
  return acc;
}

export default grand;
