## `similarity <dir or file>... [--min-tokens N] [--mode exact|renamed] [--exclude <substring>]... [--json <path>]`
import std/os
import nim_similarity_detection/cli

when isMainModule:
  var args: seq[string] = @[]
  for i in 1 .. paramCount(): args.add paramStr(i)
  let outcome = runCli(args)
  stdout.write outcome.stdout
  stderr.write outcome.stderr
  quit(outcome.code)
