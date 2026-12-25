import sum from "./util.js"

function total(items) {
  let sum = 0;
  for (const item of items) {
    if (item > 0) {
      sum += item * 2;
    } else {
      sum -= 1;
    }
  }
  return sum;
}

console.log(total([1, 2, 3]));
