## The command line (ADR-SIM-0001 CLI-*). `runCli` returns what the process
## would print and exit with, so it can be tested without a process.

import std/[algorithm, strutils]
import analysis, normalize, near_cli, outcome, report, scan
export outcome

const usage = "使い方: similarity <dir または file>... [--min-tokens N] [--mode exact|renamed] " &
              "[--exclude <部分文字列>]... [--json <path>]\n"

proc usageError(reason: string): CliOutcome {.raises: [].} =
  CliOutcome(code: 2, stderr: "similarity: " & reason & "\n" & usage)

proc runCli*(args: seq[string]): CliOutcome {.raises: [].} =
  ## `near` as the first argument selects the near-duplicate routine search
  ## (NEAR-15); write `./near` for a directory of that name.
  if args.len == 1 and args[0] == "--help": return CliOutcome(code: 0, stdout: usage & nearUsage)
  if args.len > 0 and args[0] == "near": return runNear(args[1 .. ^1])
  var config = defaultConfig()
  var jsonPath = ""
  var i = 0
  proc value(flag: string; into: var string): bool {.raises: [].} =
    if i + 1 >= args.len: return false
    into = args[i + 1]
    i += 2
    true
  while i < args.len:
    let arg = args[i]
    var text = ""
    case arg
    of "--min-tokens":
      if not value(arg, text): return usageError("--min-tokens needs a value")
      let parsed = try: parseInt(text) except ValueError: 0
      if parsed < 1: return usageError("--min-tokens needs an integer of 1 or more, not '" & text & "'")
      config.minTokens = parsed
    of "--mode":
      if not value(arg, text): return usageError("--mode needs a value")
      case text
      of "exact": config.mode = modeExact
      of "renamed": config.mode = modeRenamed
      else: return usageError("--mode is exact or renamed, not '" & text & "'")
    of "--exclude":
      if not value(arg, text): return usageError("--exclude needs a value")
      config.excludes.add text
    of "--json":
      if not value(arg, jsonPath): return usageError("--json needs a path")
    else:
      if arg.startsWith("--"): return usageError("unknown option " & arg)
      config.inputs.add arg
      inc i
  if config.inputs.len == 0: return usageError("no file or directory given")
  var collected: Collected
  try:
    collected = collect(config.inputs, config.excludes)
  except ScanError as e:
    return usageError(e.msg)
  var analysis = analyze(readSources(collected.paths), config)
  analysis.skipped.add collected.problems
  analysis.skipped.sort(proc(a, b: Skipped): int =
    if a.path != b.path: cmp(a.path, b.path) else: cmp(a.line, b.line))
  result.stdout = renderText(analysis, config)
  if jsonPath.len > 0:
    try:
      writeFile(jsonPath, renderJson(analysis, config))
    except IOError, OSError:
      return usageError("cannot write " & jsonPath & ": " & getCurrentExceptionMsg())
  result.code = if analysis.skipped.len > 0: 1 else: 0
