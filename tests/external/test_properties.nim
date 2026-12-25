## Property tests of detection (ADR-SIM-0001 DET-*), seed fixed.

import std/[unittest, strutils, tables, algorithm]
import propcheck
import nim_similarity_detection/[lexer, normalize, detect, analysis]

const
  vocabulary = @["x", "y", "1", "\"s\"", "+", "if", "(", ")", ";"]
  periodic = @["if", ";"]       # few words: long runs of one unit, where places overlap
  minTokens = 3

proc source(words: seq[string]): string {.raises: [].} = words.join(" ")

proc files(texts: seq[seq[string]]; reversed = false): seq[SourceInput] {.raises: [].} =
  for i, words in texts:
    result.add SourceInput(path: "f" & $i & ".nim", text: source(words))
  if reversed: result.reverse

proc config(mode: Mode): Config {.raises: [].} = Config(minTokens: minTokens, mode: mode)

proc symbolsByPath(inputs: seq[SourceInput]; mode: Mode): Table[string, seq[int32]] {.raises: [LexError].} =
  ## The normalized sequences, made here again, independently of the analysis.
  var interner = newInterner()
  for input in inputs:
    result[input.path] = normalize(lex(input.text, langNim, input.path), langNim, mode, interner)

proc describeGroup(g: CloneGroup): string {.raises: [].} =
  result = $g.tokens & ":"
  for o in g.occurrences: result.add " " & o.path & "@" & $o.startToken

proc groupSet(a: Analysis): seq[string] {.raises: [].} =
  for g in a.groups: result.add describeGroup(g)
  result.sort

proc violation(inputs: seq[SourceInput]; mode: Mode): string {.raises: [LexError].} =
  ## "" when every group of the analysis is a sound one, else why not.
  let a = analyze(inputs, config(mode))
  let syms = symbolsByPath(inputs, mode)
  for g in a.groups:
    if g.occurrences.len < 2 or g.tokens < minTokens: return "too small: " & describeGroup(g)
    let first = g.occurrences[0]
    for o in g.occurrences:
      let seqOfFile = syms.getOrDefault(o.path)
      if o.startToken < 0 or o.startToken + g.tokens > seqOfFile.len: return "outside its file: " & describeGroup(g)
      if seqOfFile[o.startToken ..< o.startToken + g.tokens] !=
         syms.getOrDefault(first.path)[first.startToken ..< first.startToken + g.tokens]:
        return "occurrences differ: " & describeGroup(g)
    for i in 1 ..< g.occurrences.len:
      let (p, q) = (g.occurrences[i - 1], g.occurrences[i])
      if p.path == q.path and q.startToken < p.startToken + g.tokens: return "overlap: " & describeGroup(g)
    # Maximal: one more token on either side would not keep all equal, or would make two places overlap.
    var spaced = true
    for i in 1 ..< g.occurrences.len:
      let (p, q) = (g.occurrences[i - 1], g.occurrences[i])
      if p.path == q.path and q.startToken < p.startToken + g.tokens + 1: spaced = false
    if spaced:
      var rightEqual = true
      var leftEqual = true
      let f = g.occurrences[0]
      let fs = syms.getOrDefault(f.path)
      for o in g.occurrences:
        let s = syms.getOrDefault(o.path)
        let r = o.startToken + g.tokens
        if r >= s.len or f.startToken + g.tokens >= fs.len or s[r] != fs[f.startToken + g.tokens]: rightEqual = false
        if o.startToken < 1 or f.startToken < 1 or s[o.startToken - 1] != fs[f.startToken - 1]: leftEqual = false
      if rightEqual or leftEqual: return "not maximal: " & describeGroup(g)
  ""

suite "detection properties":
  # SPEC: DET-02
  test "Given any files of a small vocabulary, When analyzed, Then every group's places are equal as normalized sequences, in range, apart, and maximal":
    let gen = seqOf(seqOf(pick(vocabulary), 0, 24), 1, 3)
    for mode in [modeExact, modeRenamed]:
      let outcome = check(gen, proc(texts: seq[seq[string]]): bool =
        let why = violation(files(texts), mode)
        if why.len > 0: echo why
        why.len == 0, CheckConfig(runs: 400, seed: 20261012, maxShrinks: 2000))
      if not outcome.passed: echo describe(outcome)
      check outcome.passed

  # SPEC: DET-03
  test "Given files made of one or two words, When analyzed, Then the groups are still sound, though places overlap everywhere":
    let gen = seqOf(seqOf(pick(periodic), 0, 40), 1, 2)
    let outcome = check(gen, proc(texts: seq[seq[string]]): bool =
      let why = violation(files(texts), modeExact)
      if why.len > 0: echo why
      why.len == 0, CheckConfig(runs: 600, seed: 20261012, maxShrinks: 2000))
    if not outcome.passed: echo describe(outcome)
    check outcome.passed

  # SPEC: DET-08
  test "Given any files, When they are given in the opposite order, Then the groups are the same":
    let gen = seqOf(seqOf(pick(vocabulary), 0, 24), 2, 4)
    let outcome = check(gen, proc(texts: seq[seq[string]]): bool =
      groupSet(analyze(files(texts), config(modeRenamed))) == groupSet(analyze(files(texts, reversed = true), config(modeRenamed))),
      CheckConfig(runs: 400, seed: 20261012, maxShrinks: 2000))
    if not outcome.passed: echo describe(outcome)
    check outcome.passed

  # SPEC: DET-09
  test "Given any file of at least the minimum length, When it is duplicated, Then all of it is in one group":
    let gen = seqOf(pick(vocabulary), minTokens, 30)
    for mode in [modeExact, modeRenamed]:
      let outcome = check(gen, proc(words: seq[string]): bool =
        let text = source(words)
        let a = analyze(@[SourceInput(path: "x.nim", text: text), SourceInput(path: "y.nim", text: text)], config(mode))
        for g in a.groups:
          if g.tokens == words.len:
            var inX, inY = false
            for o in g.occurrences:
              if o.path == "x.nim" and o.startToken == 0: inX = true
              if o.path == "y.nim" and o.startToken == 0: inY = true
            if inX and inY: return true
        false, CheckConfig(runs: 400, seed: 20261012, maxShrinks: 2000))
      if not outcome.passed: echo describe(outcome)
      check outcome.passed
