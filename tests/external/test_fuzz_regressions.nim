## The inputs fuzzing found, and the seeds, run with the other tests (ADR-SIM-0001 LEX-13).
##
## Read with the standard library only: the saved inputs are one file each,
## the form any fuzzing engine writes, so replaying them needs no fuzzer.

import std/[unittest, os, algorithm]
import ../fuzz/targets

let corpus = currentSourcePath().parentDir.parentDir / "fuzz" / "corpus"

proc saved(dir: string): seq[string] =
  ## Every input saved under `dir`, in the order of the file names.
  var paths: seq[string]
  for kind, path in walkDir(dir):
    if kind == pcFile: paths.add path
  paths.sort()
  for path in paths: result.add readFile(path)

proc failures(target: proc(input: string): string {.raises: [].}; inputs: openArray[string]): seq[string] =
  ## The reasons `target` gives, one per input it finds wrong.
  for input in inputs:
    let reason = target(input)
    if reason.len > 0: result.add reason

suite "inputs fuzzing found or started from":
  # SPEC: LEX-13
  test "Given every input saved from fuzzing, When lexed, Then none breaks the lexer's promise":
    check saved(corpus / "lexing").len > 0
    check failures(lexing, saved(corpus / "lexing")).len == 0
    check failures(lexing, lexerSeeds).len == 0

  # SPEC: LEX-13
  test "Given every input saved from fuzzing, When analyzed twice over, Then none breaks the pipeline":
    check saved(corpus / "pipeline").len > 0
    check failures(pipeline, saved(corpus / "pipeline")).len == 0
    check failures(pipeline, lexerSeeds).len == 0
