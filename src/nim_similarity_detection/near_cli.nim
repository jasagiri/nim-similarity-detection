## The `near` command: parse the arguments, find the target routines, search
## the pool, print (ADR-SIM-0002 NEAR-09 .. NEAR-15).

import std/[algorithm, json, math, options, os, osproc, parseutils, sets, streams, strutils]
import analysis, lexer, near, normalize, outcome, scan

const nearUsage* = "使い方: similarity near <file:開始行-終了行>... [--diff <REV> --repo <dir>] --in <dir または file>... " &
              "[--top K] [--min-score S] [--min-tokens N] [--exclude <部分文字列>]... [--json <path>]\n"

type
  TargetSpec = object
    path: string
    first, last: int

  Target = object
    routine: Routine
    unsupported: string       ## the language, when the file is not Nim; then `routine` has only a path and lines
    candidates: seq[Candidate]

  NearArgs = object
    targets: seq[TargetSpec]
    inputs, excludes: seq[string]
    diffRev, repo, jsonPath: string
    options: NearOptions

proc usageError(reason: string): CliOutcome {.raises: [].} =
  CliOutcome(code: 2, stderr: "similarity: near: " & reason & "\n" & nearUsage)

proc parseTarget(text: string): Option[TargetSpec] {.raises: [].} =
  let colon = text.rfind(':')
  if colon <= 0: return none(TargetSpec)
  let range = text[colon + 1 .. ^1]
  let dash = range.find('-')
  if dash <= 0: return none(TargetSpec)
  var first, last = 0
  if parseSaturatedNatural(range[0 ..< dash], first) != dash: return none(TargetSpec)
  if parseSaturatedNatural(range[dash + 1 .. ^1], last) != range.len - dash - 1: return none(TargetSpec)
  if first < 1 or last < first: return none(TargetSpec)
  some(TargetSpec(path: text[0 ..< colon], first: first, last: last))

proc parseArgs(args: seq[string]; parsed: var NearArgs): Option[CliOutcome] {.raises: [].} =
  ## None when the arguments are good; otherwise the usage error to return.
  parsed.options = NearOptions(top: NearDefaultTop, minScore: NearDefaultMinScore, minTokens: NearDefaultMinTokens)
  var i = 0
  var afterIn = false
  proc value(into: var string): bool {.raises: [].} =
    if i + 1 >= args.len: return false
    into = args[i + 1]
    i += 2
    true
  while i < args.len:
    let arg = args[i]
    var text = ""
    if arg.startsWith("--"):
      afterIn = false
    case arg
    of "--in":
      if not value(text): return some(usageError("--in needs a path"))
      parsed.inputs.add text
      afterIn = true
    of "--exclude":
      if not value(text): return some(usageError("--exclude needs a value"))
      parsed.excludes.add text
    of "--json":
      if not value(parsed.jsonPath): return some(usageError("--json needs a path"))
    of "--repo":
      if not value(parsed.repo): return some(usageError("--repo needs a directory"))
    of "--diff":
      if not value(parsed.diffRev): return some(usageError("--diff needs a revision"))
      if parsed.diffRev.startsWith("-"): return some(usageError("--diff needs a revision, not '" & parsed.diffRev & "'"))
    of "--top":
      if not value(text): return some(usageError("--top needs a value"))
      let n = try: parseInt(text) except ValueError: 0
      if n < 1: return some(usageError("--top needs an integer of 1 or more, not '" & text & "'"))
      parsed.options.top = n
    of "--min-tokens":
      if not value(text): return some(usageError("--min-tokens needs a value"))
      let n = try: parseInt(text) except ValueError: 0
      if n < 1: return some(usageError("--min-tokens needs an integer of 1 or more, not '" & text & "'"))
      parsed.options.minTokens = n
    of "--min-score":
      if not value(text): return some(usageError("--min-score needs a value"))
      let f = try: parseFloat(text) except ValueError: -1.0
      if not (f >= 0.0 and f <= 1.0): return some(usageError("--min-score needs a number from 0 to 1, not '" & text & "'"))
      parsed.options.minScore = f
    else:
      if arg.startsWith("--"): return some(usageError("unknown option " & arg))
      if afterIn:
        parsed.inputs.add arg
      else:
        let spec = parseTarget(arg)
        if spec.isNone: return some(usageError("'" & arg & "' is not a target of the form file:start-end"))
        parsed.targets.add spec.get
      inc i
  if parsed.inputs.len == 0: return some(usageError("no --in file or directory given"))
  if parsed.targets.len == 0 and parsed.diffRev.len == 0:
    return some(usageError("no target: give file:start-end or --diff <REV> --repo <dir>"))
  if parsed.diffRev.len > 0 and parsed.repo.len == 0: return some(usageError("--diff needs --repo"))
  if parsed.repo.len > 0 and parsed.diffRev.len == 0: return some(usageError("--repo needs --diff"))
  none(CliOutcome)

proc git(repo: string; args: seq[string]): tuple[ok: bool, output: string] {.raises: [].} =
  ## Runs git in `repo` without a shell; the output is stdout and stderr together.
  try:
    let p = startProcess("git", args = @["-C", repo, "-c", "core.quotepath=false"] & args,
                         options = {poUsePath, poStdErrToStdout})
    let output = p.outputStream.readAll()
    let code = p.waitForExit()
    p.close()
    (code == 0, output)
  except OSError, IOError, ValueError:
    (false, "cannot run git: " & getCurrentExceptionMsg())

type Hunks = object
  path: string
  ranges: seq[(int, int)]   ## new-side first and last line of each hunk that adds lines

proc parseDiff(diff: string; skipped: var seq[Skipped]): seq[Hunks] {.raises: [].} =
  ## The new-side line ranges `git diff -U0` reports, per file (NEAR-11). A hunk
  ## that only deletes lines has no new-side lines and is left out.
  var current = -1
  for line in diff.splitLines:
    if line.startsWith("+++ "):
      let name = line[4 .. ^1]
      if name == "/dev/null":
        current = -1
      elif name.startsWith("\""):
        skipped.add Skipped(path: name, line: 0, reason: "a path git had to quote is not read")
        current = -1
      elif name.startsWith("b/"):
        result.add Hunks(path: name[2 .. ^1])
        current = result.high
      else:
        current = -1
    elif line.startsWith("@@ ") and current >= 0:
      let plus = line.find(" +")
      if plus < 0: continue
      var first, count = 0
      var pos = plus + 2
      pos += parseSaturatedNatural(line, first, pos)
      count = 1
      if pos < line.len and line[pos] == ',':
        inc pos
        discard parseSaturatedNatural(line, count, pos)
      if count > 0: result[current].ranges.add (first, first + count - 1)

proc loadRoutines(path, text: string; interner: var Interner; into: var seq[Routine];
                  skipped: var seq[Skipped]) {.raises: [].} =
  try:
    into.add routinesOf(text, path, interner)
  except LexError as e:
    skipped.add Skipped(path: path, line: e.line, reason: e.reason)

proc percent3(x: float): string {.raises: [].} = formatFloat(x, ffDecimal, 3)

proc render(targets: seq[Target]; skipped: seq[Skipped]; args: NearArgs; poolSize, filesRead,
            filesLeft: int): string {.raises: [].} =
  if skipped.len > 0:
    result.add "== 外したファイル: " & $skipped.len & " ==\n"
    for s in skipped:
      result.add "  " & s.path & (if s.line > 0: ":" & $s.line else: "") & ": " & s.reason & "\n"
    result.add "\n"
  if targets.len == 0: result.add "対象のルーチンはない\n\n"
  for t in targets:
    let r = t.routine
    let where = r.path & ":" & $r.startLine & "-" & $r.endLine
    if t.unsupported.len > 0:
      result.add "== 対象: " & where & " (対応外の言語: " & t.unsupported & ") ==\n\n"
      continue
    result.add "== 対象: " & where & " " & r.kind & " " & r.name & " ==\n"
    result.add "  署名: " & r.signature & "\n"
    for i, c in t.candidates:
      result.add "  [" & $(i + 1) & "] " & percent3(c.score.score) & " (字句の連なり " & percent3(c.score.gram) &
                 "、署名 " & percent3(c.score.shape) & ") " & c.routine.path & ":" & $c.routine.startLine & "-" &
                 $c.routine.endLine & " " & c.routine.name & "\n"
      result.add "      署名: " & c.routine.signature & "\n"
    if t.candidates.len == 0:
      result.add "  候補なし: 点が " & percent3(args.options.minScore) & " 以上のルーチンは無い\n"
    result.add "\n"
  result.add "== 要約 ==\n"
  result.add "設定: 上位 " & $args.options.top & "、最低点 " & percent3(args.options.minScore) &
             "、候補の本体の最小 " & $args.options.minTokens & " 字句\n"
  result.add "対象: " & $targets.len & "\n"
  result.add "照合したルーチン: " & $poolSize & "\n"
  result.add "読んだファイル: " & $filesRead & "\n"
  result.add "読まなかったファイル: " & $filesLeft & " (対応外の言語)\n"

proc routineJson(r: Routine): JsonNode {.raises: [].} =
  result = newJObject()
  result["path"] = %r.path
  result["startLine"] = %r.startLine
  result["endLine"] = %r.endLine
  result["kind"] = %r.kind
  result["name"] = %r.name
  result["signature"] = %r.signature

proc renderJson(targets: seq[Target]; skipped: seq[Skipped]; args: NearArgs; poolSize, filesRead,
                filesLeft: int): string {.raises: [].} =
  var cfg = newJObject()
  cfg["top"] = %args.options.top
  cfg["minScore"] = %args.options.minScore
  cfg["minTokens"] = %args.options.minTokens
  cfg["inputs"] = %args.inputs
  cfg["excludes"] = %args.excludes
  cfg["diff"] = %args.diffRev
  cfg["repo"] = %args.repo
  var list = newJArray()
  for t in targets:
    var node = routineJson(t.routine)
    node["unsupported"] = %t.unsupported
    var found = newJArray()
    for c in t.candidates:
      var cn = routineJson(c.routine)
      cn["score"] = %round(c.score.score, 4)
      cn["gram"] = %round(c.score.gram, 4)
      cn["shape"] = %round(c.score.shape, 4)
      found.add cn
    node["candidates"] = found
    list.add node
  var skippedJson = newJArray()
  for s in skipped:
    var node = newJObject()
    node["path"] = %s.path
    node["line"] = %s.line
    node["reason"] = %s.reason
    skippedJson.add node
  var doc = newJObject()
  doc["version"] = %1
  doc["config"] = cfg
  doc["targets"] = list
  doc["skipped"] = skippedJson
  doc["summary"] = %*{"routines": poolSize, "filesRead": filesRead, "filesNotRead": filesLeft}
  pretty(doc) & "\n"

proc absoluteKey(r: Routine): string {.raises: [].} =
  ## Where a routine is, so that a target is recognized in the pool whatever path spelling reached it.
  let absolute = try: absolutePath(r.path) except ValueError, OSError: r.path
  absolute & ":" & $r.startLine & ":" & r.name

proc runNear*(args: seq[string]): CliOutcome {.raises: [].} =
  ## `args` are the arguments after the word `near`.
  if args.len > 0 and args[0] == "--help": return CliOutcome(code: 0, stdout: nearUsage)
  var parsed: NearArgs
  let bad = parseArgs(args, parsed)
  if bad.isSome: return bad.get
  var collected: Collected
  try:
    collected = collect(parsed.inputs, parsed.excludes)
  except ScanError as e:
    return usageError(e.msg)
  var interner = newInterner()
  var skipped = collected.problems
  var pool: seq[Routine]
  var filesRead, filesLeft = 0
  for path in collected.paths:
    if languageOf(path) != some(langNim):
      inc filesLeft
      continue
    inc filesRead
    try:
      loadRoutines(path, readFile(path), interner, pool, skipped)
    except IOError, OSError:
      skipped.add Skipped(path: path, line: 0, reason: getCurrentExceptionMsg())
  var targets: seq[Target]
  proc addTargets(path, text: string; ranges: seq[(int, int)]) {.raises: [].} =
    let lang = languageOf(path)
    if lang != some(langNim):
      targets.add Target(routine: Routine(path: path, startLine: ranges[0][0], endLine: ranges[0][1]),
                         unsupported: if lang.isSome: $lang.get else: "unknown")
      return
    var routines: seq[Routine]
    loadRoutines(path, text, interner, routines, skipped)
    var seen = initHashSet[int]()
    for (first, last) in ranges:
      for r in touching(routines, first, last):
        if not seen.containsOrIncl(r.startLine): targets.add Target(routine: r)
  for spec in parsed.targets:
    if not fileExists(spec.path): return usageError(spec.path & ": no such file")
    try:
      addTargets(normalizedPath(spec.path), readFile(spec.path), @[(spec.first, spec.last)])
    except IOError, OSError:
      skipped.add Skipped(path: spec.path, line: 0, reason: getCurrentExceptionMsg())
  if parsed.diffRev.len > 0:
    if not dirExists(parsed.repo): return usageError(parsed.repo & ": no such directory")
    let listing = git(parsed.repo, @["diff", "--relative", "-U0", "--no-color", "--no-ext-diff", "--no-textconv",
                                     "--src-prefix=a/", "--dst-prefix=b/", parsed.diffRev, "--"])
    if not listing.ok: return usageError("git diff " & parsed.diffRev & " failed: " & listing.output.strip())
    # `A..B` reads the new side from B; any other revision compares with the working tree.
    let dots = parsed.diffRev.rfind("..")
    let newRev = if dots < 0: "" else: parsed.diffRev[dots + 2 .. ^1].strip(chars = {'.'})
    for file in parseDiff(listing.output, skipped):
      let shown = normalizedPath(parsed.repo / file.path)
      if dots >= 0:
        let blob = git(parsed.repo, @["show", (if newRev.len == 0: "HEAD" else: newRev) & ":./" & file.path])
        if blob.ok: addTargets(shown, blob.output, file.ranges)
        else: skipped.add Skipped(path: shown, line: 0, reason: "git show failed: " & blob.output.strip())
      else:
        try:
          addTargets(shown, readFile(shown), file.ranges)
        except IOError, OSError:
          skipped.add Skipped(path: shown, line: 0, reason: getCurrentExceptionMsg())
  targets.sort(proc(a, b: Target): int =
    if a.routine.path != b.routine.path: return cmp(a.routine.path, b.routine.path)
    cmp(a.routine.startLine, b.routine.startLine))
  var targetKeys = initHashSet[string]()
  for t in targets: targetKeys.incl absoluteKey(t.routine)
  var candidatesOf: seq[Routine]
  for r in pool:
    if not targetKeys.contains(absoluteKey(r)): candidatesOf.add r
  for t in targets.mitems:
    if t.unsupported.len == 0: t.candidates = nearest(t.routine, candidatesOf, parsed.options)
  skipped.sort(proc(a, b: Skipped): int =
    if a.path != b.path: cmp(a.path, b.path) else: cmp(a.line, b.line))
  result.stdout = render(targets, skipped, parsed, candidatesOf.len, filesRead, filesLeft)
  if parsed.jsonPath.len > 0:
    try:
      writeFile(parsed.jsonPath, renderJson(targets, skipped, parsed, candidatesOf.len, filesRead, filesLeft))
    except IOError, OSError:
      return usageError("cannot write " & parsed.jsonPath & ": " & getCurrentExceptionMsg())
  result.code = if skipped.len > 0: 1 else: 0
