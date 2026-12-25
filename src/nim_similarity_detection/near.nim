## Near-duplicate routines: for a routine, the existing routines that look most
## like it (ADR-SIM-0002).
##
## Nim only. A routine is found by indentation over the token stream, not by
## parsing (NEAR-01 .. NEAR-04). Two routines are compared by the 3-grams of
## their normalized bodies and by the shape of their signatures (NEAR-05,
## NEAR-06). It does no I/O.

import std/[algorithm, sequtils, strutils, tables]
import lexer, normalize

type
  Routine* = object
    path*: string
    name*: string
    kind*: string          ## proc, func, iterator, ...
    startLine*: int        ## the line of the keyword
    endLine*: int          ## the last line of the body
    signature*: string     ## the source of the signature, on one line
    shape*: seq[string]    ## sorted: `p:<type>` per parameter, `r:<type>` for the result
    grams*: seq[uint64]    ## sorted, distinct 3-grams of the normalized body
    bodyTokens*: int

  Score* = object
    score*: float
    gram*: float           ## Jaccard of the 3-gram sets
    shape*: float          ## multiset Jaccard of the signature shapes

  NearOptions* = object
    top*: int              ## how many candidates to keep
    minScore*: float       ## candidates below it are dropped
    minTokens*: int        ## candidates with a smaller body are not considered

  Candidate* = object
    routine*: Routine
    score*: Score

const
  GramLength* = 3
  GramWeight* = 0.6        ## the score is GramWeight * gram + (1 - GramWeight) * shape
  NearDefaultTop* = 5
  NearDefaultMinScore* = 0.4
  NearDefaultMinTokens* = 10
  symbolBits = 21          ## a symbol of a 3-gram takes 21 bits, so the key is exact

  routineKeywords = ["proc", "func", "method", "iterator", "converter", "template", "macro"]

proc isOpen(t: Token): bool {.raises: [].} = t.kind == tkOperator and t.text in ["(", "[", "{"]
proc isClose(t: Token): bool {.raises: [].} = t.kind == tkOperator and t.text in [")", "]", "}"]

proc indentOf(line: string): int {.raises: [].} =
  while result < line.len and line[result] in {' ', '\t'}: inc result

proc typeText(tokens: openArray[Token]): string {.raises: [].} =
  ## Tokens as one string; names are read as Nim reads them (style-insensitive).
  var lastWord = false
  for t in tokens:
    let word = t.kind != tkOperator
    if word and lastWord: result.add ' '
    result.add(if t.kind == tkIdent: nimStyleInsensitive(t.text) else: t.text)
    lastWord = word

proc shapeOf(sig: openArray[Token]): seq[string] {.raises: [].} =
  ## `sig`: the tokens after the name up to (not including) the `=`.
  var found: seq[string]
  var k = 0
  if k < sig.len and sig[k].text in ["*", "*:"]:
    if sig[k].text == "*:": return @["r:" & typeText(sig[k + 1 .. ^1])]
    inc k
  if k < sig.len and sig[k].text == "[":      # generic parameters
    var depth = 0
    while k < sig.len:
      if isOpen(sig[k]): inc depth
      elif isClose(sig[k]):
        dec depth
        if depth == 0:
          inc k
          break
      inc k
  if k < sig.len and sig[k].text == "(":
    inc k
    var depth = 1
    var names = 0
    var inType = false
    var inDefault = false
    var typeTokens: seq[Token]
    proc finish() {.raises: [].} =
      let count = max(names, 1)
      let text = typeText(typeTokens)
      if names > 0 or typeTokens.len > 0:
        for _ in 1 .. count: found.add "p:" & text
      names = 0
      inType = false
      inDefault = false
      typeTokens.setLen(0)
    while k < sig.len and depth > 0:
      let t = sig[k]
      if isOpen(t): inc depth
      elif isClose(t): dec depth
      if depth == 0: break
      if depth == 1 and t.kind == tkOperator and
         (t.text == ";" or (t.text == "," and (inType or inDefault))):
        finish()
      elif depth == 1 and not inType and not inDefault and t.kind == tkOperator and t.text == ":":
        inType = true
      elif depth == 1 and t.kind == tkOperator and t.text == "=":
        inDefault = true
      elif inDefault:
        discard
      elif inType:
        typeTokens.add t
      elif t.kind == tkIdent:
        inc names
      inc k
    finish()
    inc k       # the closing paren
  if k < sig.len and sig[k].text == ":":
    var resultTokens: seq[Token]
    var depth = 0
    inc k
    while k < sig.len:
      if depth == 0 and sig[k].text == "{": break
      if isOpen(sig[k]): inc depth
      elif isClose(sig[k]): dec depth
      resultTokens.add sig[k]
      inc k
    found.add "r:" & typeText(resultTokens)
  result = found
  result.sort()

proc packGrams(symbols: openArray[int32]): seq[uint64] {.raises: [].} =
  if symbols.len >= GramLength:
    for i in 0 .. symbols.len - GramLength:
      var key = 0'u64
      for j in 0 ..< GramLength:
        key = (key shl symbolBits) or (uint64(symbols[i + j]) and ((1'u64 shl symbolBits) - 1))
      result.add key
    result.sort()
    result = deduplicate(result, isSorted = true)

proc routinesOf*(source, path: string; interner: var Interner): seq[Routine] {.raises: [LexError].} =
  ## Every routine in `source`, in order of its first line (NEAR-01 .. NEAR-04).
  let tokens = lex(source, langNim, path)
  let symbols = normalize(tokens, langNim, modeRenamed, interner)
  let lines = source.splitLines
  let n = tokens.len
  var indent = newSeq[int](n)
  var lineStart = newSeq[bool](n)
  for i, t in tokens:
    indent[i] = if t.line - 1 < lines.len: indentOf(lines[t.line - 1]) else: 0
    lineStart[i] = i == 0 or t.line > tokens[i - 1].endLine
  for i in 0 ..< n:
    if not lineStart[i] or tokens[i].kind != tkKeyword or tokens[i].text notin routineKeywords: continue
    var j = i + 1
    var name = ""
    if j < n and tokens[j].text == "`":
      var k = j + 1
      while k < n and k < j + 4 and tokens[k].text != "`":
        name.add tokens[k].text
        inc k
      if k >= n or tokens[k].text != "`": continue
      j = k + 1
    elif j < n and tokens[j].kind == tkIdent:
      name = tokens[j].text
      inc j
    else:
      continue
    let afterName = j
    var depth = 0
    var eq = -1
    var k = j
    while k < n:
      if lineStart[k] and depth == 0 and indent[k] <= indent[i]: break
      if depth == 0 and tokens[k].kind == tkOperator and tokens[k].text == "=":
        eq = k
        break
      if isOpen(tokens[k]): inc depth
      elif isClose(tokens[k]): dec depth
      inc k
    if eq < 0: continue                         # a declaration without a body (NEAR-02)
    var stop = eq + 1
    while stop < n and not (lineStart[stop] and indent[stop] <= indent[i]): inc stop
    # The signature as written: the source lines from the keyword to the `=`, joined.
    var written: seq[string]
    for ln in tokens[i].line .. tokens[eq].endLine:
      if ln - 1 < lines.len: written.add lines[ln - 1].strip()
    var sigText = written.join(" ").replace("( ", "(").replace(" )", ")")
    var cut = sigText.find(" #")
    if cut >= 0 and tokens[eq].line == tokens[i].line: sigText = sigText[0 ..< cut].strip()
    result.add Routine(
      path: path, name: name, kind: tokens[i].text,
      startLine: tokens[i].line, endLine: tokens[stop - 1].endLine,
      signature: sigText,
      shape: shapeOf(tokens[afterName ..< eq]),
      grams: packGrams(symbols[eq + 1 ..< stop]),
      bodyTokens: stop - eq - 1)

proc jaccardSorted(a, b: openArray[uint64]): float {.raises: [].} =
  if a.len == 0 and b.len == 0: return 0.0
  var i, j, common = 0
  while i < a.len and j < b.len:
    if a[i] == b[j]:
      inc common
      inc i
      inc j
    elif a[i] < b[j]: inc i
    else: inc j
  common.float / (a.len + b.len - common).float

proc multisetJaccard(a, b: openArray[string]): float {.raises: [].} =
  ## Both sorted. Empty against empty is the same shape: 1.
  if a.len == 0 and b.len == 0: return 1.0
  var counts = initCountTable[string]()
  for x in a: counts.inc x
  var other = initCountTable[string]()
  for x in b: other.inc x
  var common, total = 0
  for key, c in counts:
    common += min(c, other.getOrDefault(key))
    total += max(c, other.getOrDefault(key))
  for key, c in other:
    if key notin counts: total += c
  common.float / total.float

proc similarity*(a, b: Routine): Score {.raises: [].} =
  result.gram = jaccardSorted(a.grams, b.grams)
  result.shape = multisetJaccard(a.shape, b.shape)
  result.score = GramWeight * result.gram + (1.0 - GramWeight) * result.shape

proc nearest*(target: Routine; pool: openArray[Routine]; options: NearOptions): seq[Candidate]
             {.raises: [].} =
  ## The candidates of `pool` closest to `target`, best first; ties by path then line.
  ## The target itself (same path, first line and name) is not its own candidate.
  for r in pool:
    if r.path == target.path and r.startLine == target.startLine and r.name == target.name: continue
    if r.bodyTokens < options.minTokens: continue
    let s = similarity(target, r)
    if s.score >= options.minScore: result.add Candidate(routine: r, score: s)
  result.sort(proc(a, b: Candidate): int =
    if a.score.score != b.score.score: return cmp(b.score.score, a.score.score)
    if a.routine.path != b.routine.path: return cmp(a.routine.path, b.routine.path)
    cmp(a.routine.startLine, b.routine.startLine))
  if result.len > options.top: result.setLen(options.top)

proc touching*(routines: openArray[Routine]; first, last: int): seq[Routine] {.raises: [].} =
  ## The routines whose lines meet `first .. last`, without any that holds
  ## another such routine (the innermost ones, NEAR-10).
  var met: seq[Routine]
  for r in routines:
    if r.startLine <= last and r.endLine >= first: met.add r
  for a, r in met:
    var holdsOther = false
    for b, o in met:
      if a != b and o.startLine >= r.startLine and o.endLine <= r.endLine:
        holdsOther = true
        break
    if not holdsOther: result.add r
