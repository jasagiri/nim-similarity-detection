## Clone detection on normalized token sequences (ADR-SIM-0001 DET-*).
##
## All files are joined into one sequence, a unique separator before each
## file and after the last, so no repeat can cross a file boundary. The
## maximal repeats of that sequence are the nodes of its suffix tree that
## are long enough and whose occurrences are not all preceded by the same
## token; they are read off the suffix array and the LCP array. Because the
## comparison is on the sequence itself, nothing can collide.

import std/[algorithm, hashes, sets]

type
  SourceSymbols* = object
    ## One file after normalization. The symbols are non-negative and mean
    ## something only among the files of one `findClones` call.
    path*: string
    symbols*: seq[int32]
    startLines*: seq[int32]   ## per token
    endLines*: seq[int32]     ## per token

  Occurrence* = object
    path*: string
    startToken*: int
    startLine*: int
    endLine*: int

  CloneGroup* = object
    tokens*: int                       ## length of the shared run
    occurrences*: seq[Occurrence]      ## by file name, then position

  Detection* = object
    groups*: seq[CloneGroup]           ## longest first
    coveredTokens*: int                ## tokens inside some occurrence, each once

const
  noState = -3'i32      # no token seen yet
  diverse = -2'i32      # at least two different tokens seen

proc buildSuffixArray(text: seq[int32]; alphabet: int): seq[int32] {.raises: [].} =
  ## Prefix doubling with counting sorts, O(n log n).
  let n = text.len
  result = newSeq[int32](n)
  if n == 0: return
  var rank = newSeq[int32](n)
  var tmp = newSeq[int32](n)
  var order = newSeq[int32](n)
  var count = newSeq[int32](max(alphabet, n) + 1)
  for c in text: inc count[c]
  var sum = 0'i32
  for i in 0 ..< count.len:
    sum += count[i]
    count[i] = sum
  for i in countdown(n - 1, 0):
    dec count[text[i]]
    result[count[text[i]]] = i.int32
  var classes = 1
  rank[result[0]] = 0
  for i in 1 ..< n:
    if text[result[i]] != text[result[i - 1]]: inc classes
    rank[result[i]] = (classes - 1).int32
  var k = 1
  while classes < n and k < n:
    var p = 0
    for i in n - k ..< n:
      order[p] = i.int32
      inc p
    for j in 0 ..< n:
      if result[j] >= k:
        order[p] = result[j] - k.int32
        inc p
    for i in 0 ..< classes: count[i] = 0
    for i in 0 ..< n: inc count[rank[i]]
    sum = 0
    for i in 0 ..< classes:
      sum += count[i]
      count[i] = sum
    for j in countdown(n - 1, 0):
      let s = order[j]
      dec count[rank[s]]
      result[count[rank[s]]] = s
    tmp[result[0]] = 0
    classes = 1
    for j in 1 ..< n:
      let a = result[j - 1].int
      let b = result[j].int
      let secondA = if a + k < n: rank[a + k] else: -1'i32
      let secondB = if b + k < n: rank[b + k] else: -1'i32
      if rank[a] != rank[b] or secondA != secondB: inc classes
      tmp[b] = (classes - 1).int32
    swap(rank, tmp)
    k *= 2

proc buildLcp(text, sa: seq[int32]): seq[int32] {.raises: [].} =
  ## `result[i]` is the length of the common prefix of the suffixes `sa[i-1]` and `sa[i]`.
  let n = text.len
  result = newSeq[int32](n)
  var inverse = newSeq[int32](n)
  for i in 0 ..< n: inverse[sa[i]] = i.int32
  var h = 0
  for i in 0 ..< n:
    if inverse[i] > 0:
      let j = sa[inverse[i] - 1].int
      while i + h < n and j + h < n and text[i + h] == text[j + h]: inc h
      result[inverse[i]] = h.int32
      if h > 0: dec h
    else:
      h = 0

proc mergeState(a, b: int32): int32 {.raises: [].} =
  if a == noState: b
  elif b == noState: a
  elif a == b: a
  else: diverse

type Candidate = object
  length: int32
  positions: seq[int32]    ## ascending, no two closer than `length`

proc keepApart(positions: seq[int32]; length: int32): seq[int32] {.raises: [].} =
  ## Of overlapping places keeps the earliest (DET-05).
  var lastEnd = -1'i32
  for p in positions:
    if p >= lastEnd:
      result.add p
      lastEnd = p + length

proc spaced(positions: seq[int32]; length: int32): bool {.raises: [].} =
  ## No two places of this length overlap.
  for i in 1 ..< positions.len:
    if positions[i] < positions[i - 1] + length: return false
  true

proc extendMaximal(text: seq[int32]; positions: var seq[int32]; length: var int32) {.raises: [].} =
  ## Grows the group by one token at a time on either side while all its
  ## places agree and stay apart (DET-03).
  var grew = true
  while grew:
    grew = false
    var rightAgree = spaced(positions, length + 1)
    if rightAgree:
      let wanted = text[positions[0] + length]
      for p in positions:
        if text[p + length] != wanted:
          rightAgree = false
          break
    if rightAgree:
      inc length
      grew = true
    var leftAgree = spaced(positions, length + 1)
    if leftAgree:
      let wanted = text[positions[0] - 1]
      for p in positions:
        if text[p - 1] != wanted:
          leftAgree = false
          break
    if leftAgree:
      for i in 0 ..< positions.len: dec positions[i]
      inc length
      grew = true

proc candidates(text, sa, lcp: seq[int32]; minTokens: int): seq[Candidate] {.raises: [].} =
  ## The maximal repeats at least `minTokens` long, extended, once each.
  let n = text.len
  var seen = initHashSet[(int32, seq[int32])]()
  var stackHeight: seq[int32] = @[0'i32]
  var stackLeft: seq[int32] = @[0'i32]
  var stackState: seq[int32] = @[noState]
  for i in 1 .. n:
    let current = if i < n: lcp[i] else: 0'i32
    let last = sa[i - 1]
    var left = (i - 1).int32
    var child = if last > 0: text[last - 1] else: -1'i32     # the token before the suffix
    while current < stackHeight[^1]:
      let state = mergeState(stackState[^1], child)
      let height = stackHeight[^1]
      let boundary = stackLeft[^1]
      stackHeight.setLen(stackHeight.len - 1)
      stackLeft.setLen(stackLeft.len - 1)
      stackState.setLen(stackState.len - 1)
      if height >= minTokens and state == diverse:
        var positions = sa[boundary.int ..< i]
        positions.sort()
        var length = height
        var apart = keepApart(positions, length)
        if apart.len >= 2:
          extendMaximal(text, apart, length)
          if not seen.containsOrIncl((length, apart)):
            result.add Candidate(length: length, positions: apart)
      child = state
      left = boundary
    if current > stackHeight[^1]:
      stackHeight.add current
      stackLeft.add left
      stackState.add child
    else:
      stackState[^1] = mergeState(stackState[^1], child)

proc before(a, b: Candidate): int {.raises: [].} =
  ## Longer first, then more places, then by position.
  if a.length != b.length: return cmp(b.length, a.length)
  if a.positions.len != b.positions.len: return cmp(b.positions.len, a.positions.len)
  for i in 0 ..< a.positions.len:
    if a.positions[i] != b.positions[i]: return cmp(a.positions[i], b.positions[i])
  0

proc findClones*(files: seq[SourceSymbols]; minTokens: int): Detection {.raises: [].} =
  ## The groups of at least `minTokens` equal tokens, found in `files`
  ## whatever order they come in (DET-08). Paths should be distinct.
  let minimum = max(minTokens, 1)
  var sorted = files
  sorted.sort(proc(a, b: SourceSymbols): int = cmp(a.path, b.path))
  var maxSymbol = 0'i32
  var total = 1
  for f in sorted:
    for s in f.symbols: maxSymbol = max(maxSymbol, s)
    total += f.symbols.len + 1
  if total == 1 + sorted.len: return
  # text = S0 f0 S1 f1 ... Sk, every S unique.
  let firstSeparator = maxSymbol + 1
  var text = newSeqOfCap[int32](total)
  var starts = newSeq[int32](sorted.len)
  text.add firstSeparator
  for i, f in sorted:
    starts[i] = text.len.int32
    text.add f.symbols
    text.add firstSeparator + (i + 1).int32
  let sa = buildSuffixArray(text, firstSeparator.int + sorted.len + 2)
  let lcp = buildLcp(text, sa)
  var found = candidates(text, sa, lcp, minimum)
  found.sort(before)
  var covered = newSeq[bool](text.len)
  var kept: seq[Candidate]
  for c in found:
    var inside = true
    block scan:
      for p in c.positions:
        for j in 0 ..< c.length:
          if not covered[p + j]:
            inside = false
            break scan
    if inside: continue      # every place is in a longer group already (DET-07)
    for p in c.positions:
      for j in 0 ..< c.length: covered[p + j] = true
    kept.add c
  for c in covered:
    if c: inc result.coveredTokens
  for c in kept:
    var group = CloneGroup(tokens: c.length)
    for p in c.positions:
      var lo = 0
      var hi = starts.len - 1
      while lo < hi:                       # the last file that starts at or before p
        let mid = (lo + hi + 1) div 2
        if starts[mid] <= p: lo = mid else: hi = mid - 1
      let f = sorted[lo]
      let first = (p - starts[lo]).int
      group.occurrences.add Occurrence(path: f.path, startToken: first, startLine: f.startLines[first].int,
                                       endLine: f.endLines[first + c.length - 1].int)
    result.groups.add group
