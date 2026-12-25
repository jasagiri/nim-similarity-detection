## External tests of detection over the fixtures (ADR-SIM-0001 DET-*, NRM-05).

import std/[unittest, os]
import nim_similarity_detection/[normalize, detect, analysis]

let fixtures = currentSourcePath().parentDir.parentDir / "fixtures"

proc load(names: varargs[string]): seq[SourceInput] =
  for name in names:
    result.add SourceInput(path: name, text: readFile(fixtures / name))

proc config(minTokens: int; mode = modeRenamed): Config =
  Config(minTokens: minTokens, mode: mode)

proc inline(files: openArray[(string, string)]): seq[SourceInput] =
  for (path, text) in files: result.add SourceInput(path: path, text: text)

proc spans(g: CloneGroup): seq[string] =
  for o in g.occurrences: result.add o.path & ":" & $o.startLine & "-" & $o.endLine

suite "planted duplicates are found where they were planted":
  # SPEC: DET-04
  test "Given three Nim files holding the same function under other names, When analyzed, Then one group of three is found at the right lines":
    let a = analyze(load("nim/triple_a.nim", "nim/triple_b.nim", "nim/triple_c.nim"), config(30))
    check a.skipped.len == 0
    check a.groups.len == 1
    check a.groups[0].tokens == 40
    check spans(a.groups[0]) == @["nim/triple_a.nim:4-11", "nim/triple_b.nim:3-10", "nim/triple_c.nim:5-12"]
    check a.duplicatedTokens == 120

  # SPEC: DET-04
  test "Given three Gleam files holding the same function, When analyzed, Then one group of three is found at the right lines":
    let a = analyze(load("gleam/triple_a.gleam", "gleam/triple_b.gleam", "gleam/triple_c.gleam"), config(30))
    check a.groups.len == 1
    check a.groups[0].tokens == 50
    check spans(a.groups[0]) == @["gleam/triple_a.gleam:3-10", "gleam/triple_b.gleam:4-11", "gleam/triple_c.gleam:5-12"]

  # SPEC: DET-04
  test "Given JavaScript and TypeScript files holding the same function, When analyzed, Then one group of three is found, across .js, .mjs and .ts":
    let a = analyze(load("js/triple_a.js", "js/triple_b.mjs", "js/triple_c.ts"), config(30))
    check a.groups.len == 1
    check a.groups[0].tokens == 45
    check spans(a.groups[0]) == @["js/triple_a.js:3-13", "js/triple_b.mjs:3-13", "js/triple_c.ts:3-13"]

  # SPEC: DET-05
  test "Given a file that holds the same function twice, When analyzed, Then the two places in that one file are a group":
    let nim = analyze(load("nim/samefile.nim"), config(30))
    check nim.groups.len == 1
    check spans(nim.groups[0]) == @["nim/samefile.nim:1-7", "nim/samefile.nim:9-15"]
    check nim.groups[0].tokens == 41
    let gleam = analyze(load("gleam/samefile.gleam"), config(30))
    check gleam.groups.len == 1
    check spans(gleam.groups[0]) == @["gleam/samefile.gleam:1-6", "gleam/samefile.gleam:8-13"]
    let js = analyze(load("js/samefile.js"), config(30))
    check js.groups.len == 1
    check spans(js.groups[0]) == @["js/samefile.js:1-10", "js/samefile.js:12-21"]

  # SPEC: DET-01
  test "Given files that share a function, When the minimum is just above its length, Then nothing is reported; at its length, it is":
    let nim = load("nim/triple_a.nim", "nim/triple_b.nim", "nim/triple_c.nim")
    check analyze(nim, config(41)).groups.len == 0
    check analyze(nim, config(40)).groups.len == 1
    let gleam = load("gleam/triple_a.gleam", "gleam/triple_b.gleam", "gleam/triple_c.gleam")
    check analyze(gleam, config(51)).groups.len == 0
    check analyze(gleam, config(50)).groups.len == 1

  # SPEC: DET-01
  test "Given files without duplication, When analyzed, Then no group is found":
    for names in [@["nim/clean/one.nim", "nim/clean/two.nim"], @["gleam/clean/one.gleam", "gleam/clean/two.gleam"],
                  @["js/clean/one.js", "js/clean/two.js"]]:
      let a = analyze(load(names), config(10))
      check a.groups.len == 0
      check a.duplicatedTokens == 0
      check a.totalTokens > 0

  # SPEC: NRM-02
  test "Given names that differ, When analyzed as renamed, Then the duplicate is found, and as exact it is not":
    let files = load("nim/triple_a.nim", "nim/triple_b.nim")
    check analyze(files, config(30, modeRenamed)).groups.len == 1
    check analyze(files, config(30, modeExact)).groups.len == 0

  # SPEC: NRM-01
  test "Given two copies that differ only in comments and spacing, When analyzed exactly, Then they are a group":
    let files = inline({"a.nim": "proc f(a: int): int =\n  # one\n  result = a + 1 * 2 - 3\n",
                        "b.nim": "proc f(a:int):int =\n  #[ two ]#  result = a+1*2-3"})
    let a = analyze(files, config(8, modeExact))
    check a.groups.len == 1
    check a.groups[0].tokens == 19

  # SPEC: NRM-03
  test "Given copies that differ in one operator, When analyzed as renamed, Then no group spans the difference":
    let files = inline({"a.js": "x = a + b * c - d / e % f + g;", "b.js": "x = a + b * c - d / e - f + g;"})
    check analyze(files, config(12)).groups.len == 0
    let shorter = analyze(files, config(11))
    check shorter.groups.len == 1
    check shorter.groups[0].tokens == 11

suite "what a group is":
  # SPEC: DET-03
  test "Given copies with different neighbours, When analyzed, Then the group is exactly the shared part":
    let files = inline({"a.js": "return a + b * c - d / e;\nif (x) {}\n", "b.js": "throw a + b * c - d / e;\nfor (;;) {}\n"})
    let a = analyze(files, config(5))
    check a.groups.len == 1
    check a.groups[0].tokens == 10
    check spans(a.groups[0]) == @["a.js:1-1", "b.js:1-1"]

  # SPEC: DET-05
  test "Given a long run of the same unit, When analyzed, Then no two places of a group overlap":
    let a = analyze(inline({"t.js": "a; a; a; a; a; a; a; a; a; a;"}), config(4))
    check a.groups.len >= 1
    for g in a.groups:
      check g.occurrences.len >= 2
      for i in 1 ..< g.occurrences.len:
        check g.occurrences[i].startToken >= g.occurrences[i - 1].startToken + g.tokens

  # SPEC: DET-07
  test "Given a repeat inside a longer duplicate, When analyzed, Then only the longer duplicate is reported":
    let l = "f(a);\ng(b);\nh(c);\n"
    let a = analyze(inline({"a.js": l, "b.js": l}), config(5))
    check a.groups.len == 1
    check a.groups[0].tokens == 15

  # SPEC: DET-07
  test "Given a fragment that also appears once outside the longer duplicate, When analyzed, Then both are reported, the fragment with all its places":
    let x = "while (a) { b++; }"
    let files = inline({"a.js": x & " return c;", "b.js": x & " return c;", "c.js": x & " throw d;"})
    let a = analyze(files, config(5))
    check a.groups.len == 2
    check a.groups[0].tokens == 12
    check spans(a.groups[0]) == @["a.js:1-1", "b.js:1-1"]
    check a.groups[1].tokens == 9
    check spans(a.groups[1]) == @["a.js:1-1", "b.js:1-1", "c.js:1-1"]

  # SPEC: DET-09
  test "Given a file and its copy, When analyzed, Then the whole file is in one group":
    let text = readFile(fixtures / "js" / "triple_a.js")
    let a = analyze(inline({"x.js": text, "y.js": text}), config(30))
    check a.groups.len == 1
    check a.groups[0].tokens == a.totalTokens div 2
    check a.groups[0].occurrences[0].startToken == 0
    check a.duplicatedTokens == a.totalTokens

  # SPEC: NRM-05
  test "Given a Nim file and a JavaScript file of the same token shapes, When analyzed, Then they are not matched with each other":
    let shape = "let a = b + c * d - e / f"
    check analyze(inline({"x.nim": shape, "y.js": shape}), config(5)).groups.len == 0
    check analyze(inline({"x.js": shape, "y.ts": shape}), config(5)).groups.len == 1

  # SPEC: DET-06
  test "Given files whose ends and starts would form a repeat if joined, When analyzed, Then no group is found":
    # a.js + b.js joined read the same as c.js, but neither half alone is long enough.
    let a = analyze(inline({"a.js": "if while for", "b.js": "do return break", "c.js": "if while for do return break"}),
                    config(4))
    check a.groups.len == 0
