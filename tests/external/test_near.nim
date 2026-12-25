## External tests of the near-duplicate routine search (ADR-SIM-0002 NEAR-*).
## The fixtures are synthetic Nim written for these tests.

import std/[unittest, os, osproc, json, strutils, sequtils, algorithm]
import nim_similarity_detection/[near, normalize, cli]

let testsDir = currentSourcePath().parentDir.parentDir
let work = getTempDir() / "nim_similarity_detection_near_test"

setCurrentDir(testsDir)

proc put(rel, text: string): string =
  ## Writes a file under the scratch tree; returns its path.
  result = work / rel
  createDir(parentDir(result))
  writeFile(result, text)

proc fresh(rel: string) =
  removeDir(work / rel)
  createDir(work / rel)

proc routines(source: string; path = "t.nim"): seq[Routine] =
  var interner = newInterner()
  routinesOf(source, path, interner)

proc named(rs: seq[Routine]; name: string): Routine =
  for r in rs:
    if r.name == name: return r
  raise newException(ValueError, "no routine " & name)

const kinds = """
proc plain*(a: int): int =
  result = a + 1

func pure(a: int): int = a * 2

iterator items2(a: seq[int]): int =
  for x in a:
    yield x

template twice(body: untyped) =
  body
  body

converter toInt(b: bool): int =
  if b: 1 else: 0

method speak(self: Animal) =
  echo "..."

macro build(x: untyped): untyped =
  result = x

proc `+++`*(a, b: int): int =
  a + b
"""

const walkerIf = """
proc usesSym(n: PNode; s: PSym): bool =
  if n.kind == nkSym:
    result = n.sym == s
  else:
    result = false
    for i in 0 ..< n.len:
      if usesSym(n[i], s):
        return true
"""

# The same question, written with a case and the parameters swapped.
const walkerCase = """
proc isNamedIn(s: PSym; n: PNode): bool =
  case n.kind
  of nkSym:
    result = n.sym == s
  else:
    for i in 0 ..< n.len:
      if isNamedIn(s, n[i]):
        return true
    result = false
"""

# Same signature as the walker, unrelated body.
const unrelatedSameShape = """
proc renderName(n: PNode; s: PSym): bool =
  var text = ""
  text.add $n.kind
  text.add "/"
  text.add s.name.s
  while text.len < 40:
    text.add ' '
  result = text.len > 3 and text[0] != 'x'
"""

const unrelatedOther = """
proc countBits(x: uint64): int =
  var v = x
  while v != 0:
    v = v and (v - 1)
    inc result
"""

suite "routine segmentation":
  # SPEC: NEAR-01
  test "Given proc, func, iterator, template, converter, method, macro and a backticked operator, When segmented, Then each is a routine named as written":
    let rs = routines(kinds)
    check rs.mapIt(it.name) == @["plain", "pure", "items2", "twice", "toInt", "speak", "build", "+++"]
    check rs.mapIt(it.kind) == @["proc", "func", "iterator", "template", "converter", "method", "macro", "proc"]

  # SPEC: NEAR-01
  test "Given a proc type, an anonymous proc and a keyword inside a string, When segmented, Then none of them is a routine":
    let rs = routines("type\n  Callback = proc (x: int): int\nlet f = proc (x: int): int =\n  x\nlet s = \"\"\"\nproc fake(a: int) =\n  discard\n\"\"\"\nproc real() =\n  discard\n")
    check rs.mapIt(it.name) == @["real"]

  # SPEC: NEAR-02
  test "Given a forward declaration and an imported proc without a body, When segmented, Then they are not routines":
    let rs = routines("proc later(a: int): int\nproc ext(a: int) {.importc.}\nproc later(a: int): int =\n  a\n")
    check rs.len == 1
    check rs[0].startLine == 3

  # SPEC: NEAR-02
  test "Given a signature over several lines with a default value, When segmented, Then the signature ends at the equals sign outside the brackets":
    let rs = routines("proc wide(a: int;\n          b: string = \"x\";\n          c: float): bool =\n  true\n")
    check rs.len == 1
    check rs[0].startLine == 1
    check rs[0].endLine == 4
    check rs[0].signature == "proc wide(a: int; b: string = \"x\"; c: float): bool ="

  # SPEC: NEAR-03
  test "Given a body followed by a dedent, a comment and another routine, When segmented, Then the body ends before the first line that is not indented deeper":
    let rs = routines("proc a() =\n  discard 1\n\n  # comment\n  discard 2\nproc b() =\n  discard\n")
    check rs.named("a").startLine == 1
    check rs.named("a").endLine == 5
    check rs.named("b").startLine == 6

  # SPEC: NEAR-03
  test "Given a routine whose body is on the same line, When segmented, Then that line is the whole routine":
    let rs = routines("func pure(a: int): int = a * 2\nlet z = 1\n")
    check rs.len == 1
    check rs[0].startLine == 1 and rs[0].endLine == 1
    check rs[0].bodyTokens == 3

  # SPEC: NEAR-04
  test "Given a routine inside a routine and one inside a when block, When segmented, Then each is a routine and the outer body holds the inner":
    let rs = routines("when defined(x):\n  proc outer(a: int): int =\n    proc inner(b: int): int =\n      b\n    inner(a)\n  proc other() =\n    discard\n")
    check rs.mapIt(it.name) == @["outer", "inner", "other"]
    check rs.named("outer").endLine == 5
    check rs.named("inner").startLine == 3 and rs.named("inner").endLine == 4
    check rs.named("other").startLine == 6

suite "signature shape":
  # SPEC: NEAR-05
  test "Given parameters sharing a type and a return type, When read, Then the shape counts each parameter and the return, without names":
    let r = routines("proc f(a, b: int; c: string = \"\"): seq[int] =\n  discard\n")[0]
    check r.shape == @["p:int", "p:int", "p:string", "r:seq[int]"]

  # SPEC: NEAR-05
  test "Given the same parameters in another order with other names, When compared, Then the shapes are the same":
    let a = routines("proc f(n: PNode; s: PSym): bool =\n  discard\n")[0]
    let b = routines("proc g(sym: PSym; node: PNode): bool =\n  discard\n")[0]
    check a.shape == b.shape

  # SPEC: NEAR-05
  test "Given Nim style-insensitive spellings of a type and a name with generics, When read, Then the type is the same":
    let a = routines("proc f(x: My_Type2): int =\n  discard\n")[0]
    let b = routines("proc f(x: MyType2): int =\n  discard\n")[0]
    check a.shape == b.shape

suite "scoring":
  # SPEC: NEAR-06
  test "Given a routine and its exact copy, When scored, Then every term is 1":
    let a = routines(walkerIf)[0]
    let s = similarity(a, a)
    check s.score == 1.0 and s.gram == 1.0 and s.shape == 1.0

  # SPEC: NEAR-06
  test "Given routines with nothing in common, When scored, Then the score is 0 to 1 and below the copy":
    let a = routines(walkerIf)[0]
    let b = routines(unrelatedOther)[0]
    let s = similarity(a, b)
    check s.score >= 0.0 and s.score < 0.3
    check similarity(a, b) == similarity(b, a)

  # SPEC: NEAR-07
  test "Given the same routine with other names and swapped parameters, When scored, Then the shape term is 1 and the gram term is 1":
    let a = routines("proc f(n: PNode; s: PSym): bool =\n  result = n.sym == s\n")[0]
    let b = routines("proc g(sym: PSym; node: PNode): bool =\n  result = node.sym == sym\n")[0]
    let s = similarity(a, b)
    check s.shape == 1.0 and s.gram == 1.0

  # SPEC: NEAR-07
  test "Given a routine calling itself and a copy calling another name, When scored, Then the self-call is no difference":
    let a = routines("proc f(n: int): int =\n  if n > 0: f(n - 1) else: 0\n")[0]
    let b = routines("proc f(n: int): int =\n  if n > 0: other(n - 1) else: 0\n")[0]
    check similarity(a, b).gram == 1.0

  # SPEC: NEAR-08
  test "Given a walker written with if and the same walker written with case and swapped parameters, When ranked, Then it is first, above unrelated routines of the same signature":
    let target = routines(walkerIf, "target.nim")[0]
    let pool = routines(walkerCase & "\n" & unrelatedSameShape & "\n" & unrelatedOther)
    let ranked = nearest(target, pool, NearOptions(top: 3, minScore: 0.0, minTokens: 1))
    check ranked.len == 3
    check ranked[0].routine.name == "isNamedIn"
    check ranked[0].score.score > ranked[1].score.score
    check ranked[1].routine.name == "renderName"

suite "choosing targets":
  # SPEC: NEAR-09
  test "Given a pool holding the target itself, When ranked, Then the target is not its own candidate":
    let target = routines(walkerIf)[0]
    let pool = routines(walkerIf & "\n" & walkerCase)
    let ranked = nearest(target, pool, NearOptions(top: 5, minScore: 0.0, minTokens: 1))
    check ranked.mapIt(it.routine.name) == @["isNamedIn"]

  # SPEC: NEAR-09
  test "Given --top, --min-score and --min-tokens, When ranked, Then at most top candidates of at least the score and body size are kept, best first":
    let target = routines(walkerIf, "target.nim")[0]
    let pool = routines(walkerCase & "\n" & unrelatedSameShape & "\n" & unrelatedOther)
    check nearest(target, pool, NearOptions(top: 1, minScore: 0.0, minTokens: 1)).len == 1
    check nearest(target, pool, NearOptions(top: 9, minScore: 0.99, minTokens: 1)).len == 0
    let big = nearest(target, pool, NearOptions(top: 9, minScore: 0.0, minTokens: 1000))
    check big.len == 0
    let all = nearest(target, pool, NearOptions(top: 9, minScore: 0.0, minTokens: 1))
    check all.mapIt(it.score.score).isSorted(SortOrder.Descending)

  # SPEC: NEAR-10
  test "Given a line range inside an inner routine, When touching, Then only the innermost routine is chosen":
    let rs = routines("proc outer(a: int): int =\n  proc inner(b: int): int =\n    b\n  inner(a)\nproc after() =\n  discard\n")
    check touching(rs, 3, 3).mapIt(it.name) == @["inner"]
    check touching(rs, 4, 4).mapIt(it.name) == @["outer"]
    check touching(rs, 1, 6).mapIt(it.name) == @["inner", "after"]
    check touching(rs, 99, 99).len == 0

suite "the near command":
  # SPEC: NEAR-09
  test "Given a file and a line range, When run with near, Then the routine in that range is paired with the similar one in the other file":
    fresh("range")
    let a = put("range/new.nim", walkerCase)
    let b = put("range/old.nim", walkerIf & "\n" & unrelatedOther)
    let r = runCli(@["near", a & ":1-3", "--in", b, "--min-score", "0.3"])
    check r.code == 0
    check r.stdout.contains("isNamedIn")
    check r.stdout.contains("usesSym")
    check r.stdout.find("usesSym") < r.stdout.len
    check not r.stdout.contains("countBits")

  # SPEC: NEAR-11
  test "Given a git repository and a commit adding a routine, When run with --diff over the commit, Then only the added routine is the target":
    fresh("gitrepo")
    let dir = work / "gitrepo"
    proc git(args: varargs[string]): string =
      var all = @["-C", dir, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
      for a in args: all.add a
      let (output, code) = execCmdEx("git " & all.mapIt(quoteShell(it)).join(" "))
      doAssert code == 0, output
      output
    discard git("init", "-q")
    discard put("gitrepo/old.nim", walkerIf & "\n" & unrelatedOther)
    discard git("add", "-A")
    discard git("commit", "-q", "-m", "old")
    discard put("gitrepo/old.nim", walkerIf & "\n" & unrelatedOther & "\n" & walkerCase)
    discard git("add", "-A")
    discard git("commit", "-q", "-m", "new")
    let r = runCli(@["near", "--diff", "HEAD~1..HEAD", "--repo", dir, "--in", dir, "--min-score", "0.3"])
    check r.code == 0
    check r.stdout.contains("== 対象: ")
    check r.stdout.count("== 対象: ") == 1
    check r.stdout.contains("isNamedIn")
    check r.stdout.contains("usesSym")
    # The added routine is a target, so it is not offered as an existing candidate.
    let candidateLines = r.stdout.splitLines.filterIt(it.startsWith("  [")) 
    check candidateLines.len >= 1
    check candidateLines.allIt(it.contains("old.nim") and not it.contains("isNamedIn"))

  # SPEC: NEAR-11
  test "Given an uncommitted edit that replaces a line, When run with --diff HEAD, Then the routine holding the line is the target":
    fresh("gitedit")
    let dir = work / "gitedit"
    proc git(args: varargs[string]): string =
      var all = @["-C", dir, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
      for a in args: all.add a
      let (output, code) = execCmdEx("git " & all.mapIt(quoteShell(it)).join(" "))
      doAssert code == 0, output
      output
    discard git("init", "-q")
    discard put("gitedit/a.nim", "proc a() =\n  discard 1\n  discard 2\n\nproc b() =\n  discard 3\n")
    discard git("add", "-A")
    discard git("commit", "-q", "-m", "a")
    discard put("gitedit/a.nim", "proc a() =\n  discard 1\n  discard 22\n\nproc b() =\n  discard 3\n")
    let r = runCli(@["near", "--diff", "HEAD", "--repo", dir, "--in", dir])
    check r.code == 0
    check r.stdout.count("== 対象: ") == 1
    check r.stdout.contains(" proc a ==")

  # SPEC: NEAR-11
  test "Given an uncommitted edit that only deletes lines, When run with --diff HEAD, Then no routine is a target and the exit code is 0":
    fresh("gitdel")
    let dir = work / "gitdel"
    proc git(args: varargs[string]): string =
      var all = @["-C", dir, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"]
      for a in args: all.add a
      let (output, code) = execCmdEx("git " & all.mapIt(quoteShell(it)).join(" "))
      doAssert code == 0, output
      output
    discard git("init", "-q")
    discard put("gitdel/a.nim", "proc a() =\n  discard 1\n  discard 2\n")
    discard git("add", "-A")
    discard git("commit", "-q", "-m", "a")
    discard put("gitdel/a.nim", "proc a() =\n  discard 1\n")
    let r = runCli(@["near", "--diff", "HEAD", "--repo", dir, "--in", dir])
    check r.code == 0
    check r.stdout.count("== 対象: ") == 0
    check r.stdout.contains("対象のルーチンはない")

  # SPEC: NEAR-12
  test "Given the same input run twice, When run, Then standard output and the JSON are byte for byte the same":
    fresh("det")
    let a = put("det/new.nim", walkerCase)
    let b = put("det/old.nim", walkerIf & "\n" & unrelatedSameShape & "\n" & unrelatedOther)
    let j1 = work / "det/one.json"
    let j2 = work / "det/two.json"
    let r1 = runCli(@["near", a & ":1-9", "--in", b, "--json", j1])
    let r2 = runCli(@["near", a & ":1-9", "--in", b, "--json", j2])
    check r1.stdout == r2.stdout
    check readFile(j1) == readFile(j2)

  # SPEC: NEAR-13
  test "Given a JSON report, When written, Then it holds the version, config, targets with candidates, scores and skipped files":
    fresh("json")
    let a = put("json/new.nim", walkerCase)
    let b = put("json/old.nim", walkerIf)
    let j = work / "json/out.json"
    let r = runCli(@["near", a & ":1-9", "--in", b, "--json", j, "--min-score", "0.2"])
    check r.code == 0
    let doc = parseJson(readFile(j))
    check doc["version"].getInt == 1
    check doc["config"]["top"].getInt == 5
    check doc["targets"].len == 1
    let t = doc["targets"][0]
    check t["name"].getStr == "isNamedIn"
    check t["candidates"][0]["name"].getStr == "usesSym"
    check t["candidates"][0]["score"].getFloat > 0.2
    check doc["skipped"].len == 0

  # SPEC: NEAR-13
  test "Given a target with no similar routine, When run, Then the exit code is 0 and the report says none was found":
    fresh("none")
    let a = put("none/new.nim", walkerCase)
    let b = put("none/old.nim", unrelatedOther)
    let r = runCli(@["near", a & ":1-9", "--in", b, "--min-score", "0.9"])
    check r.code == 0
    check r.stdout.contains("候補なし")

  # SPEC: NEAR-13
  test "Given a candidate file that cannot be lexed, When run, Then it is reported as skipped and the exit code is 1":
    fresh("bad")
    let a = put("bad/new.nim", walkerCase)
    let b = put("bad/old.nim", walkerIf)
    let c = put("bad/broken.nim", "let s = \"never closed\n")
    let r = runCli(@["near", a & ":1-9", "--in", b, c])
    check r.code == 1
    check r.stdout.contains("broken.nim")
    check r.stdout.contains("usesSym")

  # SPEC: NEAR-13
  test "Given wrong usage, When run, Then the exit code is 2 and the reason and usage are on standard error":
    fresh("usage")
    let a = put("usage/new.nim", walkerCase)
    for args in [@["near"],
                 @["near", a & ":1-9"],                                   # no --in
                 @["near", "--in", a],                                    # no target
                 @["near", a & ":9-1", "--in", a],                        # empty range
                 @["near", a & ":x-2", "--in", a],
                 @["near", a, "--in", a],                                 # no range
                 @["near", a & ":1-9", "--in", a, "--top", "0"],
                 @["near", a & ":1-9", "--in", a, "--min-score", "1.5"],
                 @["near", a & ":1-9", "--in", a, "--min-tokens", "0"],
                 @["near", a & ":1-9", "--in", a, "--wat"],
                 @["near", a & ":1-9", "--in", a, "--top"],
                 @["near", work / "usage/missing.nim:1-3", "--in", a],
                 @["near", "--diff", "HEAD", "--in", a],                  # no --repo
                 @["near", "--diff", "--evil", "--repo", work, "--in", a],
                 @["near", "--diff", "nonesuchrev", "--repo", work / "usage", "--in", a],
                 @["near", a & ":1-9", "--in", work / "usage/gone"]]:
      let r = runCli(args)
      check r.code == 2
      check r.stderr.startsWith("similarity: ")
      check r.stderr.contains("near")
      check r.stdout == ""

  # SPEC: NEAR-14
  test "Given a target in Gleam and candidate files in Gleam and JavaScript, When run, Then the target is listed as unsupported and the other files are counted, not read":
    fresh("lang")
    let g = put("lang/a.gleam", "pub fn f(x) {\n  x\n}\n")
    let n = put("lang/b.nim", walkerIf)
    discard put("lang/c.js", "function f() {}\n")
    let r = runCli(@["near", g & ":1-3", "--in", work / "lang"])
    check r.code == 0
    check r.stdout.contains("対応外の言語")
    check r.stdout.contains("gleam")
    check r.stdout.contains("読まなかったファイル: 2")
    check n.len > 0

  # SPEC: NEAR-15
  test "Given a directory named near and the path ./near, When run without the mode word, Then it is an input and not the mode":
    fresh("word/near")
    discard put("word/near/a.nim", "proc a(x: int): int =\n  x + x\n\nproc b(y: int): int =\n  y + y\n")
    let before = getCurrentDir()
    setCurrentDir(work / "word")
    let plain = runCli(@["./near", "--min-tokens", "3"])
    setCurrentDir(before)
    check plain.code == 0
    check plain.stdout.contains("重複の群")

  # SPEC: NEAR-16
  test "Given --help after near or alone, When run, Then the usage is on standard output and the exit code is 0":
    let nearHelp = runCli(@["near", "--help"])
    check nearHelp.code == 0
    check nearHelp.stderr == ""
    check nearHelp.stdout.startsWith("使い方: similarity near ")
    let top = runCli(@["--help"])
    check top.code == 0
    check top.stderr == ""
    check top.stdout.contains("使い方: similarity <dir または file>")
    check top.stdout.contains("similarity near ")
